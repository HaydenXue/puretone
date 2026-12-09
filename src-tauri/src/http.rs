use std::collections::HashMap;
use std::time::Duration;

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use dashmap::DashMap;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue, SET_COOKIE};
use reqwest::{Client, Method, redirect::Policy};
use serde::{Deserialize, Serialize};
use tauri::State;
use tokio_util::sync::CancellationToken;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeHttpRequestOptions {
    pub request_id: Option<String>,
    pub method: String,
    pub url: String,
    pub headers: Option<HashMap<String, String>>,
    pub body: Option<String>,
    pub body_encoding: Option<String>,
    pub response_type: Option<String>,
    pub connect_timeout_ms: Option<u64>,
    pub read_timeout_ms: Option<u64>,
    pub call_timeout_ms: Option<u64>,
    pub follow_redirects: Option<bool>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeHttpResponse {
    pub status: u16,
    pub url: String,
    pub headers: HashMap<String, String>,
    pub set_cookies: Vec<String>,
    pub body: String,
    pub body_encoding: String,
}

pub struct HttpState {
    client_follow: Client,
    client_no_redirect: Client,
    in_flight: DashMap<String, CancellationToken>,
    image_cache: DashMap<String, String>,
}

impl HttpState {
    pub fn new() -> Result<Self, String> {
        let client_follow = Client::builder()
            .connect_timeout(Duration::from_secs(12))
            .pool_idle_timeout(Duration::from_secs(30))
            .pool_max_idle_per_host(6)
            .build()
            .map_err(|e| format!("Failed to build HTTP client: {e}"))?;

        let client_no_redirect = Client::builder()
            .redirect(Policy::none())
            .connect_timeout(Duration::from_secs(12))
            .pool_idle_timeout(Duration::from_secs(30))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| format!("Failed to build no-redirect HTTP client: {e}"))?;

        Ok(Self {
            client_follow,
            client_no_redirect,
            in_flight: DashMap::new(),
            image_cache: DashMap::new(),
        })
    }

    pub async fn proxy_image_data_url(&self, raw_url: &str) -> Result<String, String> {
        let clean = raw_url.trim();
        if !clean.starts_with("http://") && !clean.starts_with("https://") {
            return Err("Invalid image URL".to_string());
        }
        if let Some(cached) = self.image_cache.get(clean) {
            return Ok(cached.value().clone());
        }

        let resp = self
            .client_follow
            .get(clean)
            .header(
                "User-Agent",
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
            )
            .timeout(Duration::from_secs(10))
            .send()
            .await
            .map_err(|e| format!("Image fetch failed: {e}"))?;

        if !resp.status().is_success() {
            return Err(format!("Image HTTP {}", resp.status()));
        }

        let mime = resp
            .headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok())
            .map(|s| s.split(';').next().unwrap_or("image/jpeg").trim().to_lowercase())
            .filter(|m| m.starts_with("image/"))
            .unwrap_or_else(|| "image/jpeg".to_string());

        let bytes = resp
            .bytes()
            .await
            .map_err(|e| format!("Image read failed: {e}"))?;
        if bytes.is_empty() || bytes.len() > 4 * 1024 * 1024 {
            return Err("Invalid image byte length".to_string());
        }

        let data_url = format!("data:{mime};base64,{}", BASE64.encode(&bytes));
        if self.image_cache.len() >= 180 {
            self.image_cache.clear();
        }
        self.image_cache.insert(clean.to_string(), data_url.clone());
        Ok(data_url)
    }

    pub fn client_for_downloads(&self) -> Client {
        self.client_follow.clone()
    }

    pub fn cancel(&self, request_id: &str) {
        if let Some((_, token)) = self.in_flight.remove(request_id) {
            token.cancel();
        }
    }

    pub async fn execute(&self, options: NativeHttpRequestOptions) -> Result<NativeHttpResponse, String> {
        let method = Method::from_bytes(options.method.trim().to_uppercase().as_bytes())
            .map_err(|e| format!("Invalid HTTP method: {e}"))?;

        let follow = options.follow_redirects.unwrap_or(true);
        let client = if follow {
            &self.client_follow
        } else {
            &self.client_no_redirect
        };

        let call_timeout_ms = options
            .call_timeout_ms
            .or(options.read_timeout_ms)
            .unwrap_or(18_000)
            .clamp(3_000, 60_000);

        let mut req_headers = HeaderMap::new();
        if let Some(map) = &options.headers {
            for (k, v) in map {
                if let (Ok(name), Ok(val)) = (
                    HeaderName::from_bytes(k.trim().as_bytes()),
                    HeaderValue::from_str(v),
                ) {
                    req_headers.append(name, val);
                }
            }
        }

        let mut builder = client
            .request(method.clone(), &options.url)
            .headers(req_headers)
            .timeout(Duration::from_millis(call_timeout_ms));

        if let Some(body) = &options.body {
            if method != Method::GET && method != Method::HEAD {
                if options.body_encoding.as_deref() == Some("base64") {
                    let bytes = BASE64
                        .decode(body)
                        .map_err(|e| format!("Invalid base64 request body: {e}"))?;
                    builder = builder.body(bytes);
                } else {
                    builder = builder.body(body.clone());
                }
            }
        }

        let token = CancellationToken::new();
        let req_id = options.request_id.clone().unwrap_or_default();
        if !req_id.is_empty() {
            self.in_flight.insert(req_id.clone(), token.clone());
        }

        let result = tokio::select! {
            _ = token.cancelled() => Err("请求已取消".to_string()),
            res = async {
                let resp = builder.send().await.map_err(|e| format!("网络请求失败: {e}"))?;
                let status = resp.status().as_u16();
                let final_url = resp.url().to_string();

                let mut headers = HashMap::new();
                let mut set_cookies = Vec::new();
                for (name, value) in resp.headers() {
                    if let Ok(val_str) = value.to_str() {
                        if name == SET_COOKIE {
                            set_cookies.push(val_str.to_string());
                        }
                        headers.insert(name.as_str().to_lowercase(), val_str.to_string());
                    }
                }

                if options.response_type.as_deref() == Some("base64") {
                    let bytes = resp.bytes().await.map_err(|e| format!("读取响应流失败: {e}"))?;
                    Ok(NativeHttpResponse {
                        status,
                        url: final_url,
                        headers,
                        set_cookies,
                        body: BASE64.encode(&bytes),
                        body_encoding: "base64".to_string(),
                    })
                } else {
                    let text = resp.text().await.map_err(|e| format!("读取响应文本失败: {e}"))?;
                    Ok(NativeHttpResponse {
                        status,
                        url: final_url,
                        headers,
                        set_cookies,
                        body: text,
                        body_encoding: "utf8".to_string(),
                    })
                }
            } => res,
        };

        if !req_id.is_empty() {
            self.in_flight.remove(&req_id);
        }

        result
    }
}

#[tauri::command]
pub async fn echo_http_request(
    state: State<'_, HttpState>,
    options: NativeHttpRequestOptions,
) -> Result<NativeHttpResponse, String> {
    state.execute(options).await
}

#[tauri::command]
pub fn echo_http_cancel(state: State<'_, HttpState>, request_id: String) {
    state.cancel(&request_id);
}

#[tauri::command]
pub async fn echo_sys_proxy_image(
    state: State<'_, HttpState>,
    url: String,
) -> Result<String, String> {
    state.proxy_image_data_url(&url).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn http_state_cancels_in_flight_token() {
        let state = HttpState::new().expect("http state");
        let token = CancellationToken::new();
        state.in_flight.insert("req_1".to_string(), token.clone());
        assert!(!token.is_cancelled());
        state.cancel("req_1");
        assert!(token.is_cancelled());
        assert!(state.in_flight.is_empty());
    }
}
