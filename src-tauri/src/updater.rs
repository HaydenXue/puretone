use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use futures_util::{future::join_all, StreamExt};
use reqwest::Client;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tauri::{AppHandle, Emitter, State};
use tokio_util::sync::CancellationToken;

use crate::http::HttpState;
use crate::local_media::sanitize_file_name;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopUpdateCandidate {
    pub url: String,
    pub label: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopUpdateDownloadOptions {
    pub version: String,
    pub file_name: String,
    pub expected_sha256: Option<String>,
    pub candidates: Vec<DesktopUpdateCandidate>,
    #[serde(default)]
    pub skip_labels: Option<Vec<String>>,
}

/// Parses Windows `ProxyServer` registry value (e.g. `127.0.0.1:7897` or
/// `http=127.0.0.1:7897;https=127.0.0.1:7897`) into an HTTP proxy URL usable by reqwest.
pub fn parse_windows_proxy_server(raw: &str) -> Option<String> {
    let clean = raw.trim();
    if clean.is_empty() {
        return None;
    }
    if !clean.contains('=') {
        let normalized = if clean.starts_with("http://") || clean.starts_with("https://") {
            clean.to_string()
        } else if clean.starts_with("socks") {
            return None;
        } else {
            format!("http://{clean}")
        };
        return url::Url::parse(&normalized).ok().map(|u| u.to_string());
    }
    let mut https_proxy: Option<String> = None;
    let mut http_proxy: Option<String> = None;
    for seg in clean.split(';') {
        let mut parts = seg.trim().splitn(2, '=');
        let scheme = parts.next().unwrap_or("").trim().to_lowercase();
        let addr = parts.next().unwrap_or("").trim();
        if addr.is_empty() {
            continue;
        }
        let candidate = if addr.starts_with("http://") || addr.starts_with("https://") {
            addr.to_string()
        } else {
            format!("http://{addr}")
        };
        if let Ok(parsed) = url::Url::parse(&candidate) {
            let normalized = parsed.to_string();
            if scheme == "https" {
                https_proxy = Some(normalized);
            } else if scheme == "http" {
                http_proxy = Some(normalized);
            }
        }
    }
    https_proxy.or(http_proxy)
}

/// Detects active HTTP/HTTPS system proxy dynamically (env vars + Windows Registry + macOS scutil)
/// so enabling Clash / v2rayN / Surge after app startup is respected immediately.
pub fn detect_system_http_proxy() -> Option<String> {
    for key in ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"] {
        if let Ok(val) = std::env::var(key) {
            if let Some(parsed) = parse_windows_proxy_server(&val) {
                return Some(parsed);
            }
        }
    }

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        let out = std::process::Command::new("reg")
            .args([
                "query",
                r"HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings",
            ])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&out.stdout);
        let mut enabled = false;
        let mut server = String::new();
        for line in text.lines() {
            let trimmed = line.trim();
            if trimmed.starts_with("ProxyEnable") {
                if let Some(val) = trimmed.split_whitespace().last() {
                    enabled = val.eq_ignore_ascii_case("0x1") || val == "1";
                }
            } else if trimmed.starts_with("ProxyServer") {
                if let Some(pos) = trimmed.find("REG_SZ") {
                    server = trimmed[pos + 6..].trim().to_string();
                }
            }
        }
        if enabled && !server.is_empty() {
            return parse_windows_proxy_server(&server);
        }
    }

    #[cfg(target_os = "macos")]
    {
        let out = std::process::Command::new("scutil")
            .args(["--proxy"])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&out.stdout);
        let mut https_on = false;
        let mut https_host = String::new();
        let mut https_port = String::new();
        let mut http_on = false;
        let mut http_host = String::new();
        let mut http_port = String::new();
        for line in text.lines() {
            let mut parts = line.splitn(2, ':');
            let k = parts.next().unwrap_or("").trim();
            let v = parts.next().unwrap_or("").trim();
            match k {
                "HTTPSEnable" => https_on = v == "1",
                "HTTPSProxy" => https_host = v.to_string(),
                "HTTPSPort" => https_port = v.to_string(),
                "HTTPEnable" => http_on = v == "1",
                "HTTPProxy" => http_host = v.to_string(),
                "HTTPPort" => http_port = v.to_string(),
                _ => {}
            }
        }
        if https_on && !https_host.is_empty() && !https_port.is_empty() {
            return parse_windows_proxy_server(&format!("{https_host}:{https_port}"));
        }
        if http_on && !http_host.is_empty() && !http_port.is_empty() {
            return parse_windows_proxy_server(&format!("{http_host}:{http_port}"));
        }
    }

    None
}

fn is_github_direct_url(raw_url: &str) -> bool {
    let lower = raw_url.trim().to_lowercase();
    lower.starts_with("https://github.com/")
        || lower.starts_with("https://objects.githubusercontent.com/")
        || lower.starts_with("https://release-assets.githubusercontent.com/")
}

fn build_updater_client(proxy_url: Option<&str>, connect_secs: u64, read_secs: u64) -> Option<Client> {
    let mut b = Client::builder()
        .connect_timeout(Duration::from_secs(connect_secs))
        .read_timeout(Duration::from_secs(read_secs))
        .pool_idle_timeout(Duration::from_secs(20));
    if let Some(p) = proxy_url {
        let proxy = reqwest::Proxy::all(p).ok()?;
        b = b.proxy(proxy);
    } else {
        b = b.no_proxy();
    }
    b.build().ok()
}

pub const PROBE_RANGE_TARGET_BYTES: usize = 192 * 1024;
pub const PROBE_RANGE_HEADER: &str = "bytes=0-196607";
pub const STALL_SPEED_THRESHOLD_BPS: u64 = 25 * 1024;
pub const STALL_CONSECUTIVE_WINDOWS: u32 = 3;

#[derive(Debug, Clone)]
pub struct RacedUpdateRoute {
    url: String,
    label: String,
    use_proxy: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RouteProbeMetric {
    pub throughput_bps: u64,
    pub latency_ms: u64,
    pub bytes_read: usize,
}

pub fn compute_probe_throughput_bps(bytes_read: usize, elapsed_ms: u64) -> u64 {
    if bytes_read == 0 {
        return 0;
    }
    let ms = elapsed_ms.max(1) as u128;
    (((bytes_read as u128) * 1000) / ms).max(1) as u64
}

/// Ranks healthy routes primarily by real measured throughput (highest bytes/sec first),
/// tie-breaking by lowest latency, and appends failed/unprobed routes in fallback order.
pub fn rank_routes_by_probe_metrics(
    initial_routes: &[RacedUpdateRoute],
    probe_results: Vec<(usize, Option<RouteProbeMetric>)>,
) -> Vec<RacedUpdateRoute> {
    let mut ranked_healthy: Vec<(RouteProbeMetric, RacedUpdateRoute)> = Vec::new();
    let mut ranked_fallback: Vec<RacedUpdateRoute> = Vec::new();
    for (idx, metric_opt) in probe_results {
        if let Some(route) = initial_routes.get(idx).cloned() {
            if let Some(metric) = metric_opt.filter(|m| m.throughput_bps > 0) {
                ranked_healthy.push((metric, route));
            } else {
                ranked_fallback.push(route);
            }
        }
    }
    ranked_healthy.sort_by(|(a, _), (b, _)| {
        b.throughput_bps
            .cmp(&a.throughput_bps)
            .then_with(|| a.latency_ms.cmp(&b.latency_ms))
    });
    let mut ordered_routes: Vec<RacedUpdateRoute> =
        ranked_healthy.into_iter().map(|(_, r)| r).collect();
    ordered_routes.extend(ranked_fallback);
    ordered_routes
}

pub fn build_raced_route_plan(
    candidates: &[DesktopUpdateCandidate],
    has_system_proxy: bool,
    skip_labels: &[String],
) -> Vec<RacedUpdateRoute> {
    let skip_set: std::collections::HashSet<String> = skip_labels
        .iter()
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty())
        .collect();

    let mut all_routes: Vec<RacedUpdateRoute> = Vec::new();
    // When a system proxy is active, prioritize testing GitHub Direct through the proxy first
    if has_system_proxy {
        for cand in candidates {
            let clean = cand.url.trim();
            if clean.starts_with("https://") && is_github_direct_url(clean) {
                all_routes.push(RacedUpdateRoute {
                    url: clean.to_string(),
                    label: "GitHub 直连 · 系统代理".to_string(),
                    use_proxy: true,
                });
            }
        }
    }
    for cand in candidates {
        let clean = cand.url.trim();
        if !clean.starts_with("https://") {
            continue;
        }
        all_routes.push(RacedUpdateRoute {
            url: clean.to_string(),
            label: cand.label.trim().to_string(),
            use_proxy: false,
        });
    }

    if skip_set.is_empty() {
        return all_routes;
    }
    let mut preferred = Vec::new();
    let mut skipped = Vec::new();
    for r in all_routes {
        if skip_set.contains(&r.label.to_lowercase()) {
            skipped.push(r);
        } else {
            preferred.push(r);
        }
    }
    if preferred.is_empty() {
        skipped
    } else {
        preferred
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HostRuntimeArchInfo {
    pub os: String,
    /// Compiled binary architecture ("arm64" | "x64")
    pub arch: String,
    /// Native hardware CPU architecture ("arm64" | "x64") — detects Apple Silicon even when running x64 under Rosetta 2
    pub native_arch: String,
    pub is_rosetta: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopInstallModeInfo {
    /// "installed" (NSIS), "portable" (ZIP/unpacked folder), or "dmg" (macOS .app bundle)
    pub mode: String,
    pub exe_path: String,
    pub install_dir: String,
    pub can_self_install: bool,
    pub os: String,
    pub arch: String,
    pub native_arch: String,
    pub is_rosetta: bool,
}

pub fn normalize_rust_arch(raw_arch: &str) -> String {
    match raw_arch.trim().to_lowercase().as_str() {
        "aarch64" | "arm64" => "arm64".to_string(),
        "x86_64" | "x64" | "amd64" => "x64".to_string(),
        other => other.to_string(),
    }
}

pub fn detect_host_runtime_arch() -> HostRuntimeArchInfo {
    static CACHED: OnceLock<HostRuntimeArchInfo> = OnceLock::new();
    CACHED
        .get_or_init(|| {
            let os = std::env::consts::OS.to_string();
            let arch = normalize_rust_arch(std::env::consts::ARCH);
            #[cfg(all(target_os = "macos", target_arch = "x86_64"))]
            let (native_arch, is_rosetta) = {
                let translated = std::process::Command::new("sysctl")
                    .args(["-in", "sysctl.proc_translated"])
                    .output()
                    .ok()
                    .and_then(|out| String::from_utf8(out.stdout).ok())
                    .map(|s| s.trim() == "1")
                    .unwrap_or(false);
                if translated {
                    ("arm64".to_string(), true)
                } else {
                    ("x64".to_string(), false)
                }
            };
            #[cfg(not(all(target_os = "macos", target_arch = "x86_64")))]
            let (native_arch, is_rosetta) = (arch.clone(), false);

            HostRuntimeArchInfo {
                os,
                arch,
                native_arch,
                is_rosetta,
            }
        })
        .clone()
}

pub fn default_update_file_name_for_os(os: &str, version: &str, native_arch: &str) -> String {
    let safe_ver = sanitize_file_name(version.trim());
    if os.eq_ignore_ascii_case("macos") {
        let arch_tag = if native_arch.eq_ignore_ascii_case("x64") {
            "x64"
        } else {
            "arm64"
        };
        format!("MELUNE-v{safe_ver}-macOS-{arch_tag}.dmg")
    } else {
        format!("MELUNE-v{safe_ver}-x64-setup.exe")
    }
}

fn extract_clean_lower_ext(path_or_url: &str) -> String {
    let clean = path_or_url
        .trim()
        .split(['?', '#'])
        .next()
        .unwrap_or("")
        .to_lowercase();
    Path::new(&clean)
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_string())
        .unwrap_or_default()
}

pub fn validate_update_artifact_for_os(
    os: &str,
    file_name: &str,
    candidate_urls: &[&str],
) -> Result<(), String> {
    let mut exts = Vec::new();
    let fn_ext = extract_clean_lower_ext(file_name);
    if !fn_ext.is_empty() {
        exts.push(fn_ext);
    }
    for u in candidate_urls {
        let e = extract_clean_lower_ext(u);
        if !e.is_empty() {
            exts.push(e);
        }
    }

    if os.eq_ignore_ascii_case("macos") {
        if exts
            .iter()
            .any(|e| matches!(e.as_str(), "exe" | "msi" | "apk" | "ipa" | "appimage"))
        {
            return Err(
                "已拦截跨平台误下载：macOS 仅支持 .dmg / .pkg / .zip 安装包，不能下载 Windows 或移动安装包"
                    .to_string(),
            );
        }
    } else if os.eq_ignore_ascii_case("windows") {
        if exts
            .iter()
            .any(|e| matches!(e.as_str(), "dmg" | "pkg" | "apk" | "ipa" | "appimage"))
        {
            return Err(
                "已拦截跨平台误下载：Windows 仅支持 .exe / .msi / .zip 安装包，不能下载 macOS 或移动安装包"
                    .to_string(),
            );
        }
    }
    Ok(())
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopUpdateProgressEvent {
    pub stage: String, // "downloading" | "verifying" | "ready" | "error" | "cancelled"
    pub version: String,
    pub downloaded_bytes: u64,
    pub total_bytes: u64,
    pub percent: f32,
    pub speed_bytes_per_sec: u64,
    pub active_mirror_label: String,
    pub file_path: Option<String>,
    pub sha256: Option<String>,
    pub verified: bool,
    pub message: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopUpdateDownloadResult {
    pub ok: bool,
    pub file_path: Option<String>,
    pub sha256: Option<String>,
    pub verified: bool,
    pub mirror_label: Option<String>,
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopUpdateInstallResult {
    pub launched: bool,
    pub mode: String,
    pub message: String,
}

pub struct UpdaterState {
    active_cancel: Mutex<Option<CancellationToken>>,
    last_downloaded_path: Mutex<Option<PathBuf>>,
}

impl UpdaterState {
    pub fn new() -> Self {
        Self {
            active_cancel: Mutex::new(None),
            last_downloaded_path: Mutex::new(None),
        }
    }

    pub fn cancel_active(&self) {
        if let Ok(mut g) = self.active_cancel.lock() {
            if let Some(tok) = g.take() {
                tok.cancel();
            }
        }
    }

    fn set_active_token(&self, token: CancellationToken) {
        if let Ok(mut g) = self.active_cancel.lock() {
            if let Some(prev) = g.replace(token) {
                prev.cancel();
            }
        }
    }

    fn clear_active_token(&self) {
        if let Ok(mut g) = self.active_cancel.lock() {
            g.take();
        }
    }
}

pub fn detect_install_mode_from_path(exe_path: &Path) -> DesktopInstallModeInfo {
    let dir = exe_path
        .parent()
        .map(Path::to_path_buf)
        .unwrap_or_else(|| PathBuf::from("."));
    let has_uninstaller = dir.join("uninstall.exe").exists() || dir.join("Uninstall.exe").exists();
    let full_norm = exe_path.to_string_lossy().replace('\\', "/").to_lowercase();
    let dir_norm = dir.to_string_lossy().replace('\\', "/").to_lowercase();
    let check_path = if dir_norm.is_empty() || dir_norm == "." {
        full_norm.as_str()
    } else {
        dir_norm.as_str()
    };
    let in_programs = check_path.contains("/programs/")
        || check_path.contains("/program files")
        || check_path.contains("/applications/");
    let is_macos_bundle = check_path.contains(".app/contents/macos");
    let is_installed = has_uninstaller || in_programs || is_macos_bundle;
    let host = detect_host_runtime_arch();
    DesktopInstallModeInfo {
        mode: if is_macos_bundle {
            "dmg".to_string()
        } else if is_installed {
            "installed".to_string()
        } else {
            "portable".to_string()
        },
        exe_path: exe_path.to_string_lossy().to_string(),
        install_dir: dir.to_string_lossy().to_string(),
        can_self_install: cfg!(any(target_os = "windows", target_os = "macos")),
        os: host.os,
        arch: host.arch,
        native_arch: host.native_arch,
        is_rosetta: host.is_rosetta,
    }
}

pub fn verify_file_sha256(path: &Path, expected_hex: &str) -> Result<(String, bool), String> {
    let mut file = File::open(path).map_err(|e| format!("无法打开安装包进行校验: {e}"))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    loop {
        let n = std::io::Read::read(&mut file, &mut buf)
            .map_err(|e| format!("读取安装包校验失败: {e}"))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    let actual = hex::encode(hasher.finalize());
    let clean_expected = expected_hex.trim().to_lowercase();
    if clean_expected.is_empty() {
        return Ok((actual, false));
    }
    Ok((actual.clone(), actual == clean_expected))
}

#[tauri::command]
pub fn echo_sys_get_install_mode() -> DesktopInstallModeInfo {
    let exe = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("MELUNE.exe"));
    detect_install_mode_from_path(&exe)
}

#[tauri::command]
pub fn echo_sys_cancel_desktop_update(updater: State<'_, UpdaterState>) -> bool {
    updater.cancel_active();
    true
}

#[tauri::command]
pub async fn echo_sys_download_desktop_update(
    app: AppHandle,
    http: State<'_, HttpState>,
    updater: State<'_, UpdaterState>,
    options: DesktopUpdateDownloadOptions,
) -> Result<DesktopUpdateDownloadResult, String> {
    if options.candidates.is_empty() {
        return Ok(DesktopUpdateDownloadResult {
            ok: false,
            file_path: None,
            sha256: None,
            verified: false,
            mirror_label: None,
            error: Some("没有可用的更新下载节点".to_string()),
        });
    }

    let host = detect_host_runtime_arch();
    let cand_urls: Vec<&str> = options.candidates.iter().map(|c| c.url.as_str()).collect();
    if let Err(err_msg) = validate_update_artifact_for_os(&host.os, &options.file_name, &cand_urls) {
        let _ = app.emit(
            "echo-system://desktop-update-progress",
            DesktopUpdateProgressEvent {
                stage: "error".to_string(),
                version: options.version,
                downloaded_bytes: 0,
                total_bytes: 0,
                percent: 0.0,
                speed_bytes_per_sec: 0,
                active_mirror_label: String::new(),
                file_path: None,
                sha256: None,
                verified: false,
                message: Some(err_msg.clone()),
            },
        );
        return Ok(DesktopUpdateDownloadResult {
            ok: false,
            file_path: None,
            sha256: None,
            verified: false,
            mirror_label: None,
            error: Some(err_msg),
        });
    }

    let token = CancellationToken::new();
    updater.set_active_token(token.clone());

    let update_dir = std::env::temp_dir().join("melune-updates");
    let _ = fs::create_dir_all(&update_dir);
    let safe_name = sanitize_file_name(options.file_name.trim());
    let final_name = if safe_name.is_empty() {
        default_update_file_name_for_os(&host.os, &options.version, &host.native_arch)
    } else {
        safe_name
    };
    let final_path = update_dir.join(&final_name);
    let part_path = update_dir.join(format!("{final_name}.part"));

    // Fast path: if already downloaded and strictly SHA-256 verified, reuse immediately!
    let expected_sha = options
        .expected_sha256
        .clone()
        .unwrap_or_default()
        .trim()
        .to_lowercase();
    if final_path.exists() && expected_sha.len() == 64 {
        if let Ok((actual, true)) = verify_file_sha256(&final_path, &expected_sha) {
            updater.clear_active_token();
            if let Ok(mut g) = updater.last_downloaded_path.lock() {
                *g = Some(final_path.clone());
            }
            let path_str = final_path.to_string_lossy().to_string();
            let _ = app.emit(
                "echo-system://desktop-update-progress",
                DesktopUpdateProgressEvent {
                    stage: "ready".to_string(),
                    version: options.version.clone(),
                    downloaded_bytes: fs::metadata(&final_path).map(|m| m.len()).unwrap_or(0),
                    total_bytes: fs::metadata(&final_path).map(|m| m.len()).unwrap_or(0),
                    percent: 100.0,
                    speed_bytes_per_sec: 0,
                    active_mirror_label: "本地已校验缓存".to_string(),
                    file_path: Some(path_str.clone()),
                    sha256: Some(actual.clone()),
                    verified: true,
                    message: Some("已完成 SHA-256 完整性校验，可立即安装".to_string()),
                },
            );
            return Ok(DesktopUpdateDownloadResult {
                ok: true,
                file_path: Some(path_str),
                sha256: Some(actual),
                verified: true,
                mirror_label: Some("本地已校验缓存".to_string()),
                error: None,
            });
        }
    }

    let detected_proxy = detect_system_http_proxy();
    let direct_client = build_updater_client(None, 7, 10)
        .unwrap_or_else(|| http.client_for_downloads());
    let proxy_client = detected_proxy
        .as_deref()
        .and_then(|p| build_updater_client(Some(p), 7, 10));

    let skip_labels = options.skip_labels.clone().unwrap_or_default();
    let initial_routes =
        build_raced_route_plan(&options.candidates, proxy_client.is_some(), &skip_labels);

    let _ = app.emit(
        "echo-system://desktop-update-progress",
        DesktopUpdateProgressEvent {
            stage: "downloading".to_string(),
            version: options.version.clone(),
            downloaded_bytes: 0,
            total_bytes: 0,
            percent: 1.0,
            speed_bytes_per_sec: 0,
            active_mirror_label: if proxy_client.is_some() {
                "正在并发测速（已检测到系统代理）".to_string()
            } else {
                "正在并发测速优选最快线路".to_string()
            },
            file_path: None,
            sha256: None,
            verified: false,
            message: Some("正在测速选择最快下载线路...".to_string()),
        },
    );

    // 3.8s parallel 192 KB real throughput probe race: ranks healthy routes primarily by highest bytes/sec
    let probe_futs = initial_routes.iter().enumerate().map(|(idx, route)| {
        let client = if route.use_proxy {
            proxy_client.clone().unwrap_or_else(|| direct_client.clone())
        } else {
            direct_client.clone()
        };
        let url = route.url.clone();
        async move {
            let t0 = Instant::now();
            let deadline = t0 + Duration::from_millis(3800);
            let req = client
                .get(&url)
                .header("Range", PROBE_RANGE_HEADER)
                .header("Accept-Encoding", "identity")
                .header("User-Agent", "MELUNE-Desktop-Updater/2.9");
            let metric_opt = match tokio::time::timeout(Duration::from_millis(3000), req.send()).await {
                Ok(Ok(resp)) if resp.status().is_success() || resp.status().as_u16() == 206 => {
                    let ct = resp
                        .headers()
                        .get("content-type")
                        .and_then(|v| v.to_str().ok())
                        .unwrap_or("")
                        .to_lowercase();
                    if ct.contains("text/html") {
                        None
                    } else {
                        let mut stream = resp.bytes_stream();
                        let mut total_read: usize = 0;
                        while total_read < PROBE_RANGE_TARGET_BYTES {
                            let rem = deadline.saturating_duration_since(Instant::now());
                            if rem.is_zero() {
                                break;
                            }
                            match tokio::time::timeout(rem, stream.next()).await {
                                Ok(Some(Ok(chunk))) => {
                                    let take = chunk
                                        .len()
                                        .min(PROBE_RANGE_TARGET_BYTES - total_read);
                                    total_read += take;
                                    if total_read >= PROBE_RANGE_TARGET_BYTES {
                                        break;
                                    }
                                }
                                Ok(None) => break,
                                _ => break,
                            }
                        }
                        if total_read >= 16 {
                            let elapsed_ms = t0.elapsed().as_millis().max(1) as u64;
                            let throughput_bps =
                                compute_probe_throughput_bps(total_read, elapsed_ms);
                            Some(RouteProbeMetric {
                                throughput_bps,
                                latency_ms: elapsed_ms,
                                bytes_read: total_read,
                            })
                        } else {
                            None
                        }
                    }
                }
                _ => None,
            };
            (idx, metric_opt)
        }
    });

    let probe_results = tokio::select! {
        _ = token.cancelled() => {
            updater.clear_active_token();
            return Ok(DesktopUpdateDownloadResult {
                ok: false,
                file_path: None,
                sha256: None,
                verified: false,
                mirror_label: None,
                error: Some("已取消下载".to_string()),
            });
        }
        res = join_all(probe_futs) => res,
    };

    let ordered_routes = rank_routes_by_probe_metrics(&initial_routes, probe_results);

    let mut last_error = String::from("所有更新线路均暂不可用，请检查网络或点击浏览器下载");

    for (route_idx, route) in ordered_routes.iter().enumerate() {
        let has_alt_routes = route_idx + 1 < ordered_routes.len();
        if token.is_cancelled() {
            let _ = fs::remove_file(&part_path);
            updater.clear_active_token();
            let _ = app.emit(
                "echo-system://desktop-update-progress",
                DesktopUpdateProgressEvent {
                    stage: "cancelled".to_string(),
                    version: options.version.clone(),
                    downloaded_bytes: 0,
                    total_bytes: 0,
                    percent: 0.0,
                    speed_bytes_per_sec: 0,
                    active_mirror_label: route.label.clone(),
                    file_path: None,
                    sha256: None,
                    verified: false,
                    message: Some("已取消下载".to_string()),
                },
            );
            return Ok(DesktopUpdateDownloadResult {
                ok: false,
                file_path: None,
                sha256: None,
                verified: false,
                mirror_label: None,
                error: Some("已取消下载".to_string()),
            });
        }

        let active_client = if route.use_proxy {
            proxy_client.as_ref().unwrap_or(&direct_client)
        } else {
            &direct_client
        };

        let _ = app.emit(
            "echo-system://desktop-update-progress",
            DesktopUpdateProgressEvent {
                stage: "downloading".to_string(),
                version: options.version.clone(),
                downloaded_bytes: 0,
                total_bytes: 0,
                percent: 2.0,
                speed_bytes_per_sec: 0,
                active_mirror_label: route.label.clone(),
                file_path: None,
                sha256: None,
                verified: false,
                message: Some(format!("正在连接 {}...", route.label)),
            },
        );

        let send_fut = tokio::time::timeout(
            Duration::from_secs(10),
            active_client
                .get(&route.url)
                .header("User-Agent", "MELUNE-Desktop-Updater/2.8")
                .send(),
        );

        let resp = tokio::select! {
            _ = token.cancelled() => {
                let _ = fs::remove_file(&part_path);
                updater.clear_active_token();
                return Ok(DesktopUpdateDownloadResult {
                    ok: false,
                    file_path: None,
                    sha256: None,
                    verified: false,
                    mirror_label: None,
                    error: Some("已取消下载".to_string()),
                });
            }
            r = send_fut => match r {
                Ok(Ok(resp)) if resp.status().is_success() => {
                    let ct = resp
                        .headers()
                        .get("content-type")
                        .and_then(|v| v.to_str().ok())
                        .unwrap_or("")
                        .to_lowercase();
                    if ct.contains("text/html") {
                        last_error = format!("{} 返回网页拦截，已自动切换下一线路", route.label);
                        continue;
                    }
                    resp
                }
                Ok(Ok(resp)) => {
                    last_error = format!("{} 返回 HTTP {}", route.label, resp.status());
                    continue;
                }
                Ok(Err(e)) => {
                    last_error = format!("{} 连接失败: {e}", route.label);
                    continue;
                }
                Err(_) => {
                    last_error = format!("{} 连接超时，已自动切换下一线路", route.label);
                    continue;
                }
            }
        };

        let total_bytes = resp.content_length().unwrap_or(0);
        let _ = fs::remove_file(&part_path);
        let mut out_file = match File::create(&part_path) {
            Ok(f) => f,
            Err(e) => {
                last_error = format!("无法创建临时更新文件: {e}");
                break;
            }
        };

        let mut hasher = Sha256::new();
        let mut downloaded: u64 = 0;
        let mut stream = resp.bytes_stream();
        let started_at = Instant::now();
        let mut last_emit = Instant::now();
        let mut window_start = Instant::now();
        let mut window_bytes: u64 = 0;
        let mut live_speed_bps: u64 = 0;
        let mut low_speed_streak_windows: u32 = 0;
        let mut failed_stream = false;

        loop {
            let chunk_res = tokio::select! {
                _ = token.cancelled() => {
                    drop(out_file);
                    let _ = fs::remove_file(&part_path);
                    updater.clear_active_token();
                    let _ = app.emit(
                        "echo-system://desktop-update-progress",
                        DesktopUpdateProgressEvent {
                            stage: "cancelled".to_string(),
                            version: options.version.clone(),
                            downloaded_bytes: downloaded,
                            total_bytes,
                            percent: 0.0,
                            speed_bytes_per_sec: 0,
                            active_mirror_label: route.label.clone(),
                            file_path: None,
                            sha256: None,
                            verified: false,
                            message: Some("已取消下载".to_string()),
                        },
                    );
                    return Ok(DesktopUpdateDownloadResult {
                        ok: false,
                        file_path: None,
                        sha256: None,
                        verified: false,
                        mirror_label: None,
                        error: Some("已取消下载".to_string()),
                    });
                }
                next = tokio::time::timeout(Duration::from_secs(8), stream.next()) => next,
            };

            let chunk_opt = match chunk_res {
                Ok(opt) => opt,
                Err(_) => {
                    last_error = format!("{} 连续 8 秒无数据，正在切换更快线路...", route.label);
                    failed_stream = true;
                    break;
                }
            };

            match chunk_opt {
                Some(Ok(bytes)) => {
                    if let Err(e) = out_file.write_all(&bytes) {
                        last_error = format!("写入更新包失败: {e}");
                        failed_stream = true;
                        break;
                    }
                    hasher.update(&bytes);
                    let len = bytes.len() as u64;
                    downloaded = downloaded.saturating_add(len);
                    window_bytes = window_bytes.saturating_add(len);

                    // Rolling 2-second low-speed watchdog: abort if < 25 KB/s for 6 consecutive seconds (3 windows)
                    // after 3s warmup, only when alternate routes remain.
                    let win_elapsed = window_start.elapsed().as_secs_f64();
                    if win_elapsed >= 2.0 {
                        let win_speed = (window_bytes as f64 / win_elapsed) as u64;
                        live_speed_bps = win_speed;
                        window_start = Instant::now();
                        window_bytes = 0;
                        if started_at.elapsed() >= Duration::from_secs(3) && has_alt_routes {
                            if win_speed < STALL_SPEED_THRESHOLD_BPS {
                                low_speed_streak_windows += 1;
                                if low_speed_streak_windows >= STALL_CONSECUTIVE_WINDOWS {
                                    let switch_msg = format!(
                                        "{} 速度过慢，正在切换更快线路…",
                                        route.label
                                    );
                                    last_error = switch_msg.clone();
                                    let percent = if total_bytes > 0 {
                                        ((downloaded as f64 / total_bytes as f64) * 100.0)
                                            .clamp(0.0, 99.5)
                                            as f32
                                    } else {
                                        2.0
                                    };
                                    let _ = app.emit(
                                        "echo-system://desktop-update-progress",
                                        DesktopUpdateProgressEvent {
                                            stage: "downloading".to_string(),
                                            version: options.version.clone(),
                                            downloaded_bytes: downloaded,
                                            total_bytes,
                                            percent,
                                            speed_bytes_per_sec: win_speed,
                                            active_mirror_label: route.label.clone(),
                                            file_path: None,
                                            sha256: None,
                                            verified: false,
                                            message: Some(switch_msg),
                                        },
                                    );
                                    failed_stream = true;
                                    break;
                                }
                            } else {
                                low_speed_streak_windows = 0;
                            }
                        }
                    }

                    if last_emit.elapsed() >= Duration::from_millis(120) {
                        last_emit = Instant::now();
                        let elapsed = started_at.elapsed().as_secs_f64().max(0.05);
                        let speed = if live_speed_bps > 0 {
                            live_speed_bps
                        } else {
                            (downloaded as f64 / elapsed) as u64
                        };
                        let percent = if total_bytes > 0 {
                            ((downloaded as f64 / total_bytes as f64) * 100.0).clamp(0.0, 99.5)
                                as f32
                        } else {
                            0.0
                        };
                        let _ = app.emit(
                            "echo-system://desktop-update-progress",
                            DesktopUpdateProgressEvent {
                                stage: "downloading".to_string(),
                                version: options.version.clone(),
                                downloaded_bytes: downloaded,
                                total_bytes,
                                percent,
                                speed_bytes_per_sec: speed,
                                active_mirror_label: route.label.clone(),
                                file_path: None,
                                sha256: None,
                                verified: false,
                                message: None,
                            },
                        );
                    }
                }
                Some(Err(e)) => {
                    last_error = format!("{} 下载中断: {e}", route.label);
                    failed_stream = true;
                    break;
                }
                None => break,
            }
        }

        let _ = out_file.flush();
        drop(out_file);

        if failed_stream || downloaded < 512 * 1024 {
            let _ = fs::remove_file(&part_path);
            if !failed_stream {
                last_error = format!("{} 返回的安装包体积极异常 ({downloaded} bytes)", route.label);
            }
            continue;
        }

        // Strict SHA-256 verification
        let _ = app.emit(
            "echo-system://desktop-update-progress",
            DesktopUpdateProgressEvent {
                stage: "verifying".to_string(),
                version: options.version.clone(),
                downloaded_bytes: downloaded,
                total_bytes: total_bytes.max(downloaded),
                percent: 99.8,
                speed_bytes_per_sec: 0,
                active_mirror_label: route.label.clone(),
                file_path: None,
                sha256: None,
                verified: false,
                message: Some("正在校验安装包完整性...".to_string()),
            },
        );

        let actual_sha = hex::encode(hasher.finalize());
        let verified = if expected_sha.len() == 64 {
            if actual_sha != expected_sha {
                let _ = fs::remove_file(&part_path);
                last_error = format!(
                    "{} 完整性校验未通过，正在切换下一线路...",
                    route.label
                );
                continue;
            }
            true
        } else {
            false
        };

        let _ = fs::remove_file(&final_path);
        if let Err(e) = fs::rename(&part_path, &final_path) {
            let _ = fs::copy(&part_path, &final_path).map_err(|ce| format!("{e} / {ce}"));
            let _ = fs::remove_file(&part_path);
        }

        updater.clear_active_token();
        if let Ok(mut g) = updater.last_downloaded_path.lock() {
            *g = Some(final_path.clone());
        }
        let final_str = final_path.to_string_lossy().to_string();
        let _ = app.emit(
            "echo-system://desktop-update-progress",
            DesktopUpdateProgressEvent {
                stage: "ready".to_string(),
                version: options.version.clone(),
                downloaded_bytes: downloaded,
                total_bytes: total_bytes.max(downloaded),
                percent: 100.0,
                speed_bytes_per_sec: 0,
                active_mirror_label: route.label.clone(),
                file_path: Some(final_str.clone()),
                sha256: Some(actual_sha.clone()),
                verified,
                message: Some(if verified {
                    if cfg!(target_os = "macos") {
                        "校验通过，点击「打开并挂载镜像」完成升级".to_string()
                    } else {
                        "校验通过，点击「立即安装并重启」完成升级".to_string()
                    }
                } else {
                    "更新包已下载完毕，可立即安装".to_string()
                }),
            },
        );

        return Ok(DesktopUpdateDownloadResult {
            ok: true,
            file_path: Some(final_str),
            sha256: Some(actual_sha),
            verified,
            mirror_label: Some(route.label.clone()),
            error: None,
        });
    }

    updater.clear_active_token();
    let _ = app.emit(
        "echo-system://desktop-update-progress",
        DesktopUpdateProgressEvent {
            stage: "error".to_string(),
            version: options.version,
            downloaded_bytes: 0,
            total_bytes: 0,
            percent: 0.0,
            speed_bytes_per_sec: 0,
            active_mirror_label: String::new(),
            file_path: None,
            sha256: None,
            verified: false,
            message: Some(last_error.clone()),
        },
    );

    Ok(DesktopUpdateDownloadResult {
        ok: false,
        file_path: None,
        sha256: None,
        verified: false,
        mirror_label: None,
        error: Some(last_error),
    })
}

#[tauri::command]
pub fn echo_sys_install_desktop_update(
    app: AppHandle,
    updater: State<'_, UpdaterState>,
    file_path: Option<String>,
    silent: Option<bool>,
) -> Result<DesktopUpdateInstallResult, String> {
    let target = file_path
        .map(|s| PathBuf::from(s.trim()))
        .or_else(|| updater.last_downloaded_path.lock().ok().and_then(|g| g.clone()))
        .ok_or_else(|| "尚未下载更新安装包".to_string())?;

    if !target.exists() {
        return Err("安装包文件不存在或已被清理，请重新下载".to_string());
    }

    let ext = target
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_lowercase())
        .unwrap_or_default();

    let mode_info = echo_sys_get_install_mode();

    #[cfg(target_os = "windows")]
    {
        if ext == "exe" {
            let use_silent = silent.unwrap_or(false);
            let mut cmd = std::process::Command::new(&target);
            if use_silent {
                cmd.arg("/S");
            }
            cmd.spawn()
                .map_err(|e| format!("拉起 Windows 安装程序失败: {e}"))?;

            // Gracefully exit MELUNE shortly after installer launches so files can be replaced cleanly
            let app_exit = app.clone();
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(450));
                crate::exit_app_cleanly(&app_exit);
            });

            return Ok(DesktopUpdateInstallResult {
                launched: true,
                mode: mode_info.mode,
                message: "已启动更新安装程序，弥音正在优雅退出以完成升级...".to_string(),
            });
        }

        // Portable ZIP: reveal downloaded archive in Explorer so user can extract cleanly
        let _ = std::process::Command::new("explorer")
            .args(["/select,", &target.to_string_lossy()])
            .spawn();
        return Ok(DesktopUpdateInstallResult {
            launched: true,
            mode: "portable".to_string(),
            message: "已定位便携版更新压缩包，请解压覆盖当前目录后重启弥音".to_string(),
        });
    }

    #[cfg(target_os = "macos")]
    {
        let _ = (app, silent);
        if ext == "dmg" || ext == "pkg" || ext == "zip" {
            std::process::Command::new("open")
                .arg(&target)
                .spawn()
                .map_err(|e| format!("打开 macOS 安装镜像失败: {e}"))?;
            return Ok(DesktopUpdateInstallResult {
                launched: true,
                mode: "dmg".to_string(),
                message: "已自动挂载 macOS 安装镜像，请将 MELUNE 拖入「应用程序」替换即可完成更新".to_string(),
            });
        }
        let _ = std::process::Command::new("open")
            .args(["-R", &target.to_string_lossy()])
            .spawn();
        return Ok(DesktopUpdateInstallResult {
            launched: true,
            mode: mode_info.mode,
            message: format!("已在访达中定位更新包: {}", target.to_string_lossy()),
        });
    }

    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    {
        let _ = (app, silent);
        Ok(DesktopUpdateInstallResult {
            launched: false,
            mode: mode_info.mode,
            message: format!("更新包已就绪: {}", target.to_string_lossy()),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sha256_verification_accepts_exact_match_and_rejects_tampering() {
        let dir = std::env::temp_dir().join("melune_updater_test");
        let _ = fs::create_dir_all(&dir);
        let file = dir.join("payload.bin");
        fs::write(&file, b"melune-v2.8.0-test-installer").unwrap();

        let expected = hex::encode(Sha256::digest(b"melune-v2.8.0-test-installer"));
        let (actual, ok) = verify_file_sha256(&file, &expected).unwrap();
        assert!(ok);
        assert_eq!(actual, expected);

        let (_, tampered_ok) =
            verify_file_sha256(&file, &"0".repeat(64)).unwrap();
        assert!(!tampered_ok);

        let _ = fs::remove_file(&file);
    }

    #[test]
    fn detect_install_mode_distinguishes_installed_vs_portable() {
        let installed = detect_install_mode_from_path(Path::new(
            r"C:\Users\demo\AppData\Local\Programs\MELUNE\MELUNE.exe",
        ));
        assert_eq!(installed.mode, "installed");

        let portable = detect_install_mode_from_path(Path::new(
            r"D:\PortableApps\MELUNE-Portable\MELUNE.exe",
        ));
        assert_eq!(portable.mode, "portable");

        let mac_dmg = detect_install_mode_from_path(Path::new(
            "/Applications/MELUNE.app/Contents/MacOS/melune-desktop",
        ));
        assert_eq!(mac_dmg.mode, "dmg");
    }

    #[test]
    fn cross_platform_update_artifact_guard_blocks_wrong_os_packages() {
        assert_eq!(normalize_rust_arch("aarch64"), "arm64");
        assert_eq!(normalize_rust_arch("x86_64"), "x64");

        assert_eq!(
            default_update_file_name_for_os("macos", "2.8.5-beta.2", "arm64"),
            "MELUNE-v2.8.5-beta.2-macOS-arm64.dmg"
        );
        assert_eq!(
            default_update_file_name_for_os("macos", "2.8.5-beta.2", "x64"),
            "MELUNE-v2.8.5-beta.2-macOS-x64.dmg"
        );
        assert_eq!(
            default_update_file_name_for_os("windows", "2.8.5-beta.2", "x64"),
            "MELUNE-v2.8.5-beta.2-x64-setup.exe"
        );

        assert!(validate_update_artifact_for_os(
            "macos",
            "MELUNE-v2.8.5-beta.2-x64-setup.exe",
            &["https://github.com/HaydenXue/puretone/releases/download/desktop-v2.8.5/MELUNE-v2.8.5-x64-setup.exe"]
        )
        .is_err());
        assert!(validate_update_artifact_for_os(
            "macos",
            "MELUNE-v2.8.5-beta.2-macOS-arm64.dmg",
            &["https://github.com/HaydenXue/puretone/releases/download/macos-v2.8.5-beta.2/MELUNE-v2.8.5-beta.2-macOS-arm64.dmg"]
        )
        .is_ok());
        assert!(validate_update_artifact_for_os(
            "windows",
            "MELUNE-v2.8.5-beta.2-macOS-arm64.dmg",
            &["https://github.com/HaydenXue/puretone/releases/download/macos-v2.8.5-beta.2/MELUNE-v2.8.5-beta.2-macOS-arm64.dmg"]
        )
        .is_err());
        assert!(validate_update_artifact_for_os(
            "windows",
            "MELUNE-v2.8.5-beta.2-x64-setup.exe",
            &["https://github.com/HaydenXue/puretone/releases/download/desktop-v2.8.5-beta.2/MELUNE-v2.8.5-beta.2-x64-setup.exe"]
        )
        .is_ok());
    }

    #[test]
    fn windows_proxy_server_parser_handles_clash_v2ray_and_multi_scheme() {
        assert_eq!(
            parse_windows_proxy_server("127.0.0.1:7897").as_deref(),
            Some("http://127.0.0.1:7897/")
        );
        assert_eq!(
            parse_windows_proxy_server("http=127.0.0.1:10809;https=127.0.0.1:10809").as_deref(),
            Some("http://127.0.0.1:10809/")
        );
        assert_eq!(
            parse_windows_proxy_server("http=127.0.0.1:7890;socks=127.0.0.1:7891").as_deref(),
            Some("http://127.0.0.1:7890/")
        );
        assert_eq!(parse_windows_proxy_server("socks=127.0.0.1:10808"), None);
        assert_eq!(parse_windows_proxy_server(""), None);
    }

    #[test]
    fn raced_route_plan_prioritizes_proxy_github_and_honors_skip_labels() {
        let cands = vec![
            DesktopUpdateCandidate {
                url: "https://gh-proxy.com/https://github.com/HaydenXue/puretone/releases/download/desktop-v2.8.6/setup.exe".into(),
                label: "国内加速 · gh-proxy".into(),
            },
            DesktopUpdateCandidate {
                url: "https://github.com/HaydenXue/puretone/releases/download/desktop-v2.8.6/setup.exe".into(),
                label: "GitHub 直连".into(),
            },
        ];
        let with_proxy = build_raced_route_plan(&cands, true, &[]);
        assert_eq!(with_proxy[0].label, "GitHub 直连 · 系统代理");
        assert!(with_proxy[0].use_proxy);

        let after_skip = build_raced_route_plan(&cands, true, &["GitHub 直连 · 系统代理".into()]);
        assert!(after_skip.iter().all(|r| r.label != "GitHub 直连 · 系统代理"));
        assert_eq!(after_skip[0].label, "国内加速 · gh-proxy");
    }

    #[test]
    fn throughput_ranking_prefers_higher_bandwidth_and_tiebreaks_by_latency() {
        assert_eq!(PROBE_RANGE_HEADER, "bytes=0-196607");
        assert_eq!(PROBE_RANGE_TARGET_BYTES, 192 * 1024);
        assert_eq!(STALL_SPEED_THRESHOLD_BPS, 25 * 1024);
        assert_eq!(compute_probe_throughput_bps(196_608, 200), 983_040);
        assert_eq!(compute_probe_throughput_bps(0, 100), 0);

        let routes = vec![
            RacedUpdateRoute {
                url: "https://low-ttfb-slow-bw.example/app.exe".into(),
                label: "SlowBW".into(),
                use_proxy: false,
            },
            RacedUpdateRoute {
                url: "https://high-bw-slower-lat.example/app.exe".into(),
                label: "HighBW-SlowLat".into(),
                use_proxy: false,
            },
            RacedUpdateRoute {
                url: "https://high-bw-fast-lat.example/app.exe".into(),
                label: "HighBW-FastLat".into(),
                use_proxy: false,
            },
            RacedUpdateRoute {
                url: "https://dead-mirror.example/app.exe".into(),
                label: "DeadMirror".into(),
                use_proxy: false,
            },
        ];

        let metrics = vec![
            (
                0,
                Some(RouteProbeMetric {
                    throughput_bps: 180_000,
                    latency_ms: 60,
                    bytes_read: 16_384,
                }),
            ),
            (
                1,
                Some(RouteProbeMetric {
                    throughput_bps: 1_200_000,
                    latency_ms: 190,
                    bytes_read: PROBE_RANGE_TARGET_BYTES,
                }),
            ),
            (
                2,
                Some(RouteProbeMetric {
                    throughput_bps: 1_200_000,
                    latency_ms: 110,
                    bytes_read: PROBE_RANGE_TARGET_BYTES,
                }),
            ),
            (3, None),
        ];

        let ranked = rank_routes_by_probe_metrics(&routes, metrics);
        let labels: Vec<&str> = ranked.iter().map(|r| r.label.as_str()).collect();
        assert_eq!(
            labels,
            vec!["HighBW-FastLat", "HighBW-SlowLat", "SlowBW", "DeadMirror"]
        );
    }
}
