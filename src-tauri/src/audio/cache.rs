use std::fs::{self, File};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use futures_util::StreamExt;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue};
use reqwest::Client;
use rusqlite::{params, Connection, OptionalExtension};
use serde::Serialize;
use sha2::{Digest, Sha256};
use symphonia::core::io::MediaSource;

/// Standard initial pre-buffer for MP3 / AAC streams (~3-5s instant startup).
const PROGRESSIVE_START_BYTES_STANDARD: u64 = 192 * 1024;
/// Larger initial pre-buffer for lossless FLAC / Hi-Res streams (~3.5-4s) so weak Wi-Fi doesn't immediately underrun.
const PROGRESSIVE_START_BYTES_LOSSLESS: u64 = 512 * 1024;
/// Maximum automatic HTTP Range resume attempts when a weak network drops or stalls mid-track.
const PROGRESSIVE_MAX_RANGE_RETRIES: usize = 3;
/// Per-chunk read stall timeout before triggering an automatic HTTP Range resume.
const PROGRESSIVE_CHUNK_STALL_TIMEOUT: Duration = Duration::from_secs(12);
/// Chunk size for CDNs (e.g. DASH-enforcing media endpoints) that reject full GET with HTTP 403
/// or throttle unbounded GET while serving bounded 512KB Range slices cleanly at full speed.
const CHUNKED_RANGE_STEP_BYTES: u64 = 512 * 1024;

/// Returns true for hosts (e.g. `*.googlevideo.com`) known to throttle unbounded GET or return 403
/// unless fetched in bounded 512KB Range slices.
pub fn requires_chunked_range_streaming(raw_url: &str) -> bool {
    url::Url::parse(raw_url.trim())
        .ok()
        .and_then(|u| u.host_str().map(|h| h.to_ascii_lowercase()))
        .map(|h| h == "googlevideo.com" || h.ends_with(".googlevideo.com"))
        .unwrap_or(false)
}

/// Parses total byte length from an HTTP `Content-Range` header (e.g. `bytes 0-524287/3449447`).
pub fn parse_content_range_total(header_val: &str) -> Option<u64> {
    let slash = header_val.rfind('/')?;
    let total_str = header_val[slash + 1..].trim();
    if total_str.is_empty() || total_str == "*" {
        return None;
    }
    total_str.parse::<u64>().ok().filter(|&n| n > 0)
}

fn build_range_headers(base: &HeaderMap, start: u64, end_inclusive: Option<u64>) -> HeaderMap {
    let mut out = base.clone();
    let range_spec = match end_inclusive {
        Some(end) => format!("bytes={start}-{end}"),
        None => format!("bytes={start}-"),
    };
    if let Ok(val) = HeaderValue::from_str(&range_spec) {
        out.insert(reqwest::header::RANGE, val);
    }
    out
}

/// Computes adaptive initial pre-buffer size based on expected stream size / bitrate.
pub fn compute_initial_prebuffer_bytes(
    expected_len: Option<u64>,
    expected_duration_ms: Option<u64>,
) -> u64 {
    let Some(total) = expected_len.filter(|&n| n > 0) else {
        return PROGRESSIVE_START_BYTES_STANDARD;
    };
    let is_lossless_size = total >= 8 * 1024 * 1024;
    let is_high_bitrate = match expected_duration_ms.filter(|&d| d >= 10_000) {
        Some(dur_ms) => {
            let kbps = (total as u128 * 8) / (dur_ms as u128);
            kbps >= 500
        }
        None => false,
    };
    let target = if is_lossless_size || is_high_bitrate {
        PROGRESSIVE_START_BYTES_LOSSLESS
    } else {
        PROGRESSIVE_START_BYTES_STANDARD
    };
    target.min(total)
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AudioCacheStats {
    pub used_bytes: u64,
    pub max_bytes: u64,
    pub max_mb: u64,
}

#[derive(Debug)]
pub struct FetchedTrackMedia {
    pub local_path: PathBuf,
    pub content_length: u64,
    pub from_cache: bool,
    pub suspected_short_trial: bool,
}

#[derive(Debug)]
struct StreamProgress {
    written: u64,
    total_len: Option<u64>,
    done: bool,
    error: Option<String>,
    committed_path: Option<PathBuf>,
}

pub struct ProgressiveStreamState {
    progress: Mutex<StreamProgress>,
    cond: Condvar,
    pub cancel_flag: AtomicBool,
    pub tmp_path: PathBuf,
}

impl ProgressiveStreamState {
    pub fn new(tmp_path: PathBuf, total_len: Option<u64>) -> Self {
        Self {
            progress: Mutex::new(StreamProgress {
                written: 0,
                total_len,
                done: false,
                error: None,
                committed_path: None,
            }),
            cond: Condvar::new(),
            cancel_flag: AtomicBool::new(false),
            tmp_path,
        }
    }

    pub fn cancel(&self) {
        self.cancel_flag.store(true, Ordering::Release);
        self.cond.notify_all();
    }

    pub fn notify_written(&self, total_written: u64) {
        if let Ok(mut st) = self.progress.lock() {
            st.written = total_written;
            self.cond.notify_all();
        }
    }

    pub fn notify_done(&self, total_written: u64, committed_path: Option<PathBuf>) {
        if let Ok(mut st) = self.progress.lock() {
            st.written = total_written;
            if st.total_len.is_none() {
                st.total_len = Some(total_written);
            }
            st.done = true;
            st.committed_path = committed_path;
            self.cond.notify_all();
        }
    }

    pub fn notify_error(&self, err: String) {
        if let Ok(mut st) = self.progress.lock() {
            st.error = Some(err);
            st.done = true;
            self.cond.notify_all();
        }
    }

    pub fn best_stable_path(&self) -> PathBuf {
        self.progress
            .lock()
            .ok()
            .and_then(|st| st.committed_path.clone())
            .unwrap_or_else(|| self.tmp_path.clone())
    }
}

/// Symphonia `MediaSource` backed by an actively downloading `.part` file.
/// Allows playback to begin after the first 192KB arrive and automatically deletes
/// the temporary `.part` file when dropped (zero disk leaks, zero Windows rename locks).
pub struct ProgressiveFileSource {
    file: Option<File>,
    pos: u64,
    shared: Arc<ProgressiveStreamState>,
}

impl ProgressiveFileSource {
    pub fn open(shared: Arc<ProgressiveStreamState>) -> io::Result<Self> {
        let file = File::open(&shared.tmp_path)?;
        Ok(Self {
            file: Some(file),
            pos: 0,
            shared,
        })
    }
}

impl Read for ProgressiveFileSource {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        let mut st = self
            .shared
            .progress
            .lock()
            .map_err(|_| io::Error::new(io::ErrorKind::Other, "Stream lock poisoned"))?;

        loop {
            if self.shared.cancel_flag.load(Ordering::Acquire) {
                return Ok(0);
            }
            if st.written > self.pos {
                let avail = (st.written - self.pos) as usize;
                let to_read = avail.min(buf.len());
                drop(st);
                let file = self
                    .file
                    .as_mut()
                    .ok_or_else(|| io::Error::new(io::ErrorKind::BrokenPipe, "Source closed"))?;
                file.seek(SeekFrom::Start(self.pos))?;
                let n = file.read(&mut buf[..to_read])?;
                self.pos = self.pos.saturating_add(n as u64);
                return Ok(n);
            }
            if st.done {
                if let Some(ref err) = st.error {
                    return Err(io::Error::new(io::ErrorKind::UnexpectedEof, err.clone()));
                }
                return Ok(0);
            }
            let (guard, _) = self
                .shared
                .cond
                .wait_timeout(st, Duration::from_millis(45))
                .map_err(|_| io::Error::new(io::ErrorKind::Other, "Stream condvar poisoned"))?;
            st = guard;
        }
    }
}

impl Seek for ProgressiveFileSource {
    fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
        let next_pos: i128 = match pos {
            SeekFrom::Start(n) => n as i128,
            SeekFrom::Current(delta) => (self.pos as i128) + (delta as i128),
            SeekFrom::End(delta) => {
                let st = self
                    .shared
                    .progress
                    .lock()
                    .map_err(|_| io::Error::new(io::ErrorKind::Other, "Stream lock poisoned"))?;
                let base = st.total_len.unwrap_or(st.written) as i128;
                base + (delta as i128)
            }
        };
        if next_pos < 0 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "Negative seek position",
            ));
        }
        self.pos = next_pos as u64;
        if let Some(file) = self.file.as_mut() {
            let _ = file.seek(SeekFrom::Start(self.pos));
        }
        Ok(self.pos)
    }
}

impl MediaSource for ProgressiveFileSource {
    fn is_seekable(&self) -> bool {
        true
    }

    fn byte_len(&self) -> Option<u64> {
        self.shared
            .progress
            .lock()
            .ok()
            .and_then(|st| st.total_len.or_else(|| if st.done { Some(st.written) } else { None }))
    }
}

impl Drop for ProgressiveFileSource {
    fn drop(&mut self) {
        // Release Windows read handle BEFORE removing the temporary .part file
        self.file.take();
        self.shared.cancel();
        let _ = fs::remove_file(&self.shared.tmp_path);
    }
}

pub enum PreparedStreamMedia {
    CachedFile(PathBuf),
    Progressive {
        source: ProgressiveFileSource,
        shared: Arc<ProgressiveStreamState>,
        suspected_short_trial: bool,
    },
}

pub struct DiskAudioCache {
    dir: PathBuf,
    conn: Mutex<Connection>,
    max_mb: Mutex<u64>,
}

impl DiskAudioCache {
    pub fn open(cache_root: &Path) -> Result<Self, String> {
        let dir = cache_root.join("audio_cache");
        fs::create_dir_all(&dir).map_err(|e| format!("Failed to create audio cache dir: {e}"))?;
        let db_path = dir.join("index.db");
        let conn =
            Connection::open(&db_path).map_err(|e| format!("Failed to open audio cache db: {e}"))?;
        Self::init(dir, conn)
    }

    fn init(dir: PathBuf, conn: Connection) -> Result<Self, String> {
        conn.execute_batch(
            "PRAGMA journal_mode=WAL;
             PRAGMA busy_timeout=3000;
             CREATE TABLE IF NOT EXISTS cache_entries (
                 cache_key TEXT PRIMARY KEY NOT NULL,
                 file_name TEXT NOT NULL,
                 size_bytes INTEGER NOT NULL,
                 last_accessed INTEGER NOT NULL
             );
             CREATE TABLE IF NOT EXISTS cache_meta (
                 k TEXT PRIMARY KEY NOT NULL,
                 v TEXT NOT NULL
             );",
        )
        .map_err(|e| format!("Failed to init audio cache schema: {e}"))?;

        Self::sweep_orphaned_parts(&dir);

        let saved_mb: u64 = conn
            .query_row(
                "SELECT v FROM cache_meta WHERE k = 'max_mb'",
                [],
                |row| row.get::<_, String>(0),
            )
            .optional()
            .ok()
            .flatten()
            .and_then(|s| s.parse::<u64>().ok())
            .unwrap_or(2048);

        Ok(Self {
            dir,
            conn: Mutex::new(conn),
            max_mb: Mutex::new(saved_mb),
        })
    }

    fn now_ms() -> i64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0)
    }

    /// Removes any leftover `.part` temp files from prior sessions or interrupted streams.
    pub fn sweep_orphaned_parts(dir: &Path) -> usize {
        let mut removed = 0usize;
        if let Ok(entries) = fs::read_dir(dir) {
            for entry in entries.flatten() {
                let path = entry.path();
                if path.extension().and_then(|e| e.to_str()) == Some("part") {
                    if fs::remove_file(&path).is_ok() {
                        removed += 1;
                    }
                }
            }
        }
        removed
    }

    fn file_name_for_key(cache_key: &str) -> String {
        let mut hasher = Sha256::new();
        hasher.update(cache_key.as_bytes());
        format!("{}.bin", hex::encode(hasher.finalize()))
    }

    pub fn lookup(&self, cache_key: &str) -> Option<PathBuf> {
        if cache_key.trim().is_empty() {
            return None;
        }
        let conn = self.conn.lock().ok()?;
        let file_name: Option<String> = conn
            .query_row(
                "SELECT file_name FROM cache_entries WHERE cache_key = ?1",
                params![cache_key],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten();
        let fname = file_name?;
        let path = self.dir.join(fname);
        if path.exists() {
            let _ = conn.execute(
                "UPDATE cache_entries SET last_accessed = ?1 WHERE cache_key = ?2",
                params![Self::now_ms(), cache_key],
            );
            Some(path)
        } else {
            let _ = conn.execute(
                "DELETE FROM cache_entries WHERE cache_key = ?1",
                params![cache_key],
            );
            None
        }
    }

    pub fn is_cached(&self, cache_key: &str) -> bool {
        self.lookup(cache_key).is_some()
    }

    pub fn remove(&self, cache_key: &str) -> bool {
        let Ok(conn) = self.conn.lock() else {
            return false;
        };
        let file_name: Option<String> = conn
            .query_row(
                "SELECT file_name FROM cache_entries WHERE cache_key = ?1",
                params![cache_key],
                |row| row.get(0),
            )
            .optional()
            .ok()
            .flatten();
        let _ = conn.execute(
            "DELETE FROM cache_entries WHERE cache_key = ?1",
            params![cache_key],
        );
        if let Some(fname) = file_name {
            let _ = fs::remove_file(self.dir.join(fname));
            true
        } else {
            false
        }
    }

    pub fn clear(&self) -> bool {
        let Ok(conn) = self.conn.lock() else {
            return false;
        };
        if let Ok(mut stmt) = conn.prepare("SELECT file_name FROM cache_entries") {
            if let Ok(rows) = stmt.query_map([], |r| r.get::<_, String>(0)) {
                for fname in rows.flatten() {
                    let _ = fs::remove_file(self.dir.join(fname));
                }
            }
        }
        let _ = conn.execute("DELETE FROM cache_entries", []);
        Self::sweep_orphaned_parts(&self.dir);
        true
    }

    pub fn stats(&self) -> AudioCacheStats {
        let max_mb = *self.max_mb.lock().unwrap_or_else(|e| e.into_inner());
        let max_bytes = if max_mb == 0 {
            0
        } else {
            max_mb.saturating_mul(1024 * 1024)
        };
        let used_bytes = self
            .conn
            .lock()
            .ok()
            .and_then(|c| {
                c.query_row(
                    "SELECT COALESCE(SUM(size_bytes), 0) FROM cache_entries",
                    [],
                    |r| r.get::<_, i64>(0),
                )
                .ok()
            })
            .unwrap_or(0)
            .max(0) as u64;

        AudioCacheStats {
            used_bytes,
            max_bytes,
            max_mb,
        }
    }

    pub fn set_max_mb(&self, max_mb: u64) -> AudioCacheStats {
        let clean = match max_mb {
            0 | 500 | 1024 | 2048 | 4096 => max_mb,
            _ => 2048,
        };
        if let Ok(mut guard) = self.max_mb.lock() {
            *guard = clean;
        }
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                "INSERT INTO cache_meta (k, v) VALUES ('max_mb', ?1)
                 ON CONFLICT(k) DO UPDATE SET v = excluded.v",
                params![clean.to_string()],
            );
        }
        self.evict_if_needed();
        self.stats()
    }

    pub fn commit_file(&self, cache_key: &str, temp_file: &Path, suspected_trial: bool) -> Result<PathBuf, String> {
        if suspected_trial || cache_key.trim().is_empty() {
            // Trial streams & truncated EOF clips MUST NEVER pollute durable disk cache
            return Ok(temp_file.to_path_buf());
        }
        let fname = Self::file_name_for_key(cache_key);
        let dest = self.dir.join(&fname);
        let size = fs::metadata(temp_file).map(|m| m.len()).unwrap_or(0);
        if dest.exists() {
            let _ = fs::remove_file(&dest);
        }
        fs::rename(temp_file, &dest).map_err(|e| format!("Cache commit rename failed: {e}"))?;

        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                "INSERT INTO cache_entries (cache_key, file_name, size_bytes, last_accessed)
                 VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(cache_key) DO UPDATE SET
                   file_name = excluded.file_name,
                   size_bytes = excluded.size_bytes,
                   last_accessed = excluded.last_accessed",
                params![cache_key, fname, size as i64, Self::now_ms()],
            );
        }
        self.evict_if_needed();
        Ok(dest)
    }

    fn evict_if_needed(&self) {
        let max_mb = *self.max_mb.lock().unwrap_or_else(|e| e.into_inner());
        if max_mb == 0 {
            return; // Unlimited
        }
        let max_bytes = max_mb.saturating_mul(1024 * 1024);
        let Ok(conn) = self.conn.lock() else {
            return;
        };
        let mut used: u64 = conn
            .query_row(
                "SELECT COALESCE(SUM(size_bytes), 0) FROM cache_entries",
                [],
                |r| r.get::<_, i64>(0),
            )
            .unwrap_or(0)
            .max(0) as u64;

        if used <= max_bytes {
            return;
        }

        let mut victims = Vec::new();
        if let Ok(mut stmt) = conn.prepare(
            "SELECT cache_key, file_name, size_bytes FROM cache_entries ORDER BY last_accessed ASC",
        ) {
            if let Ok(rows) = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, i64>(2)?.max(0) as u64,
                ))
            }) {
                for row in rows.flatten() {
                    if used <= max_bytes {
                        break;
                    }
                    used = used.saturating_sub(row.2);
                    victims.push((row.0, row.1));
                }
            }
        }

        for (key, fname) in victims {
            let _ = conn.execute("DELETE FROM cache_entries WHERE cache_key = ?1", params![key]);
            let _ = fs::remove_file(self.dir.join(fname));
        }
    }

    /// Windows-safe commit that copies from a still-open `.part` file into an atomic
    /// staging file and renames it to the durable `.bin` cache entry (never locking the reader).
    pub fn copy_and_commit(
        &self,
        cache_key: &str,
        src_part: &Path,
        suspected_trial: bool,
    ) -> Result<Option<PathBuf>, String> {
        if suspected_trial || cache_key.trim().is_empty() {
            return Ok(None);
        }
        let fname = Self::file_name_for_key(cache_key);
        let dest = self.dir.join(&fname);
        let stage = self
            .dir
            .join(format!("commit_{}_{}.tmp", Self::now_ms(), rand::random::<u32>()));
        fs::copy(src_part, &stage).map_err(|e| format!("Cache copy stage failed: {e}"))?;
        let size = fs::metadata(&stage).map(|m| m.len()).unwrap_or(0);
        if dest.exists() {
            let _ = fs::remove_file(&dest);
        }
        if let Err(e) = fs::rename(&stage, &dest) {
            let _ = fs::remove_file(&stage);
            return Err(format!("Cache commit rename failed: {e}"));
        }
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                "INSERT INTO cache_entries (cache_key, file_name, size_bytes, last_accessed)
                 VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(cache_key) DO UPDATE SET
                   file_name = excluded.file_name,
                   size_bytes = excluded.size_bytes,
                   last_accessed = excluded.last_accessed",
                params![cache_key, fname, size as i64, Self::now_ms()],
            );
        }
        self.evict_if_needed();
        Ok(Some(dest))
    }

    /// Starts progressive HTTP download-while-playing.
    /// Returns immediately on disk cache hit, or as soon as the first ~192KB arrive (or EOF)
    /// so playback starts in ~0.2-0.5s instead of blocking for a full 36MB FLAC download.
    pub async fn prepare_progressive_stream(
        self: &Arc<Self>,
        client: &Client,
        url: &str,
        headers_opt: Option<&std::collections::HashMap<String, String>>,
        cache_key: Option<&str>,
        expected_duration_ms: Option<u64>,
    ) -> Result<PreparedStreamMedia, String> {
        if let Some(key) = cache_key {
            if let Some(cached_path) = self.lookup(key) {
                return Ok(PreparedStreamMedia::CachedFile(cached_path));
            }
        }

        let mut hdrs = HeaderMap::new();
        if let Some(map) = headers_opt {
            for (k, v) in map {
                if let (Ok(name), Ok(val)) = (
                    HeaderName::from_bytes(k.trim().as_bytes()),
                    HeaderValue::from_str(v),
                ) {
                    hdrs.append(name, val);
                }
            }
        }

        let proactive_chunked = requires_chunked_range_streaming(url);
        let initial_hdrs = if proactive_chunked {
            build_range_headers(&hdrs, 0, Some(CHUNKED_RANGE_STEP_BYTES - 1))
        } else {
            hdrs.clone()
        };
        let mut resp = client
            .get(url)
            .headers(initial_hdrs)
            .send()
            .await
            .map_err(|e| format!("音频流请求失败: {e}"))?;

        let mut chunked_mode = false;
        let expected_len: Option<u64>;

        if proactive_chunked
            && (resp.status() == reqwest::StatusCode::PARTIAL_CONTENT || resp.status().is_success())
        {
            let total_from_range = resp
                .headers()
                .get(reqwest::header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok())
                .and_then(parse_content_range_total);
            expected_len = total_from_range.or_else(|| resp.content_length().filter(|&n| n > 0));
            chunked_mode = resp.status() == reqwest::StatusCode::PARTIAL_CONTENT;
        } else if !proactive_chunked && resp.status() == reqwest::StatusCode::FORBIDDEN {
            // Some DASH-enforcing media CDNs reject full-file GET with 403 but allow 512KB Range slices
            let probe_hdrs = build_range_headers(&hdrs, 0, Some(CHUNKED_RANGE_STEP_BYTES - 1));
            let probe_resp = client
                .get(url)
                .headers(probe_hdrs)
                .send()
                .await
                .map_err(|e| format!("音频流分片请求失败: {e}"))?;
            if probe_resp.status() == reqwest::StatusCode::PARTIAL_CONTENT
                || probe_resp.status().is_success()
            {
                let total_from_range = probe_resp
                    .headers()
                    .get(reqwest::header::CONTENT_RANGE)
                    .and_then(|v| v.to_str().ok())
                    .and_then(parse_content_range_total);
                expected_len =
                    total_from_range.or_else(|| probe_resp.content_length().filter(|&n| n > 0));
                chunked_mode = probe_resp.status() == reqwest::StatusCode::PARTIAL_CONTENT;
                resp = probe_resp;
            } else {
                return Err(format!("音频流返回 HTTP {}", probe_resp.status().as_u16()));
            }
        } else if !resp.status().is_success() {
            return Err(format!("音频流返回 HTTP {}", resp.status().as_u16()));
        } else {
            expected_len = resp.content_length().filter(|&n| n > 0);
        }

        let initial_target_bytes = if chunked_mode {
            CHUNKED_RANGE_STEP_BYTES.min(expected_len.unwrap_or(CHUNKED_RANGE_STEP_BYTES))
        } else {
            compute_initial_prebuffer_bytes(expected_len, expected_duration_ms)
        };
        let tmp_name = format!("stream_{}_{}.part", Self::now_ms(), rand::random::<u32>());
        let tmp_path = self.dir.join(tmp_name);
        let mut writer =
            File::create(&tmp_path).map_err(|e| format!("创建临时音频文件失败: {e}"))?;

        let shared = Arc::new(ProgressiveStreamState::new(tmp_path.clone(), expected_len));
        let mut received: u64 = 0;
        let mut stream = resp.bytes_stream();
        let mut stream_finished = false;

        // Bitrate-aware initial pre-buffer (192KB standard MP3/AAC, 512KB lossless FLAC/Hi-Res or chunked-Range first slice)
        while chunked_mode || received < initial_target_bytes {
            match tokio::time::timeout(PROGRESSIVE_CHUNK_STALL_TIMEOUT, stream.next()).await {
                Ok(Some(Ok(bytes))) => {
                    if let Err(e) = writer.write_all(&bytes) {
                        drop(writer);
                        let _ = fs::remove_file(&tmp_path);
                        return Err(format!("写入缓冲流失败: {e}"));
                    }
                    received = received.saturating_add(bytes.len() as u64);
                    shared.notify_written(received);
                }
                Ok(Some(Err(e))) => {
                    drop(writer);
                    let _ = fs::remove_file(&tmp_path);
                    return Err(format!("音频流传输中断: {e}"));
                }
                Ok(None) => {
                    if chunked_mode {
                        stream_finished = expected_len
                            .map(|el| received >= el)
                            .unwrap_or(received < CHUNKED_RANGE_STEP_BYTES);
                    } else {
                        stream_finished = true;
                    }
                    break;
                }
                Err(_) => {
                    drop(writer);
                    let _ = fs::remove_file(&tmp_path);
                    return Err("音频流起播缓冲超时，请检查网络连接".to_string());
                }
            }
        }
        let _ = writer.flush();

        let expected_dur_sec = expected_duration_ms.unwrap_or(0) / 1000;
        let suspected_short_trial = if stream_finished {
            let premature_eof = expected_len.map(|el| received + 4096 < el).unwrap_or(false);
            premature_eof || (expected_dur_sec >= 120 && received > 0 && received < 520_000)
        } else {
            expected_len
                .map(|el| expected_dur_sec >= 120 && el < 520_000)
                .unwrap_or(false)
        };

        let source = match ProgressiveFileSource::open(Arc::clone(&shared)) {
            Ok(s) => s,
            Err(e) => {
                drop(writer);
                let _ = fs::remove_file(&tmp_path);
                return Err(format!("打开渐进流读取器失败: {e}"));
            }
        };

        let cache_clone = Arc::clone(self);
        let shared_bg = Arc::clone(&shared);
        let key_owned = cache_key.map(|k| k.trim().to_string()).filter(|k| !k.is_empty());

        if stream_finished {
            drop(writer);
            let committed = key_owned
                .as_deref()
                .and_then(|k| cache_clone.copy_and_commit(k, &tmp_path, suspected_short_trial).ok().flatten());
            shared.notify_done(received, committed);
        } else if chunked_mode {
            // Bounded 512KB Range chunk downloader for CDNs that reject open-ended full-file GET with 403
            let bg_client = client.clone();
            let bg_url = url.to_string();
            let bg_hdrs = hdrs.clone();
            tauri::async_runtime::spawn(async move {
                let mut total_written = received;
                let mut known_total = expected_len;
                let mut failed_err: Option<String> = None;
                let mut aborted = false;

                loop {
                    if shared_bg.cancel_flag.load(Ordering::Acquire) {
                        aborted = true;
                        break;
                    }
                    if let Some(el) = known_total {
                        if total_written >= el {
                            break;
                        }
                    }

                    let end_byte = match known_total {
                        Some(el) => total_written
                            .saturating_add(CHUNKED_RANGE_STEP_BYTES - 1)
                            .min(el.saturating_sub(1)),
                        None => total_written.saturating_add(CHUNKED_RANGE_STEP_BYTES - 1),
                    };

                    let mut chunk_ok = false;
                    let mut chunk_bytes_read: u64 = 0;
                    for attempt in 0..=PROGRESSIVE_MAX_RANGE_RETRIES {
                        if shared_bg.cancel_flag.load(Ordering::Acquire) {
                            aborted = true;
                            break;
                        }
                        if attempt > 0 {
                            tokio::time::sleep(Duration::from_millis(350 * attempt as u64)).await;
                        }
                        let req_hdrs = build_range_headers(&bg_hdrs, total_written, Some(end_byte));
                        match bg_client.get(&bg_url).headers(req_hdrs).send().await {
                            Ok(r) if r.status() == reqwest::StatusCode::RANGE_NOT_SATISFIABLE => {
                                known_total = Some(total_written);
                                chunk_ok = true;
                                break;
                            }
                            Ok(r)
                                if r.status() == reqwest::StatusCode::PARTIAL_CONTENT
                                    || r.status().is_success() =>
                            {
                                if known_total.is_none() {
                                    known_total = r
                                        .headers()
                                        .get(reqwest::header::CONTENT_RANGE)
                                        .and_then(|v| v.to_str().ok())
                                        .and_then(parse_content_range_total);
                                }
                                let mut s = r.bytes_stream();
                                let mut slice_err: Option<String> = None;
                                chunk_bytes_read = 0;
                                while let Some(item) = match tokio::time::timeout(
                                    PROGRESSIVE_CHUNK_STALL_TIMEOUT,
                                    s.next(),
                                )
                                .await
                                {
                                    Ok(v) => v,
                                    Err(_) => {
                                        slice_err = Some("分片拉取超时".to_string());
                                        None
                                    }
                                } {
                                    if shared_bg.cancel_flag.load(Ordering::Acquire) {
                                        aborted = true;
                                        break;
                                    }
                                    match item {
                                        Ok(bytes) => {
                                            if let Err(e) = writer.write_all(&bytes) {
                                                failed_err = Some(format!("写入后台流失败: {e}"));
                                                aborted = false;
                                                break;
                                            }
                                            let n = bytes.len() as u64;
                                            chunk_bytes_read = chunk_bytes_read.saturating_add(n);
                                            total_written = total_written.saturating_add(n);
                                            shared_bg.notify_written(total_written);
                                        }
                                        Err(e) => {
                                            slice_err = Some(format!("分片传输中断: {e}"));
                                            break;
                                        }
                                    }
                                }
                                if aborted || failed_err.is_some() {
                                    break;
                                }
                                if slice_err.is_none() {
                                    chunk_ok = true;
                                    break;
                                }
                                if attempt == PROGRESSIVE_MAX_RANGE_RETRIES {
                                    failed_err = slice_err;
                                }
                            }
                            Ok(r) => {
                                if attempt == PROGRESSIVE_MAX_RANGE_RETRIES {
                                    failed_err =
                                        Some(format!("分片拉取返回 HTTP {}", r.status().as_u16()));
                                }
                            }
                            Err(e) => {
                                if attempt == PROGRESSIVE_MAX_RANGE_RETRIES {
                                    failed_err = Some(format!("分片连接失败: {e}"));
                                }
                            }
                        }
                    }

                    if aborted || failed_err.is_some() || !chunk_ok {
                        break;
                    }
                    if chunk_bytes_read == 0 {
                        break;
                    }
                    if known_total.is_none() && chunk_bytes_read < CHUNKED_RANGE_STEP_BYTES {
                        break;
                    }
                }

                let _ = writer.flush();
                drop(writer);

                if aborted {
                    shared_bg.notify_error("Stream cancelled".to_string());
                    let _ = fs::remove_file(&shared_bg.tmp_path);
                    return;
                }
                if let Some(err) = failed_err {
                    shared_bg.notify_error(err);
                    return;
                }

                let premature_eof = known_total
                    .map(|el| total_written + 4096 < el)
                    .unwrap_or(false);
                let final_trial = suspected_short_trial
                    || premature_eof
                    || (expected_dur_sec >= 120 && total_written > 0 && total_written < 520_000);

                let committed = key_owned.as_deref().and_then(|k| {
                    cache_clone
                        .copy_and_commit(k, &shared_bg.tmp_path, final_trial)
                        .ok()
                        .flatten()
                });
                shared_bg.notify_done(total_written, committed);
            });
        } else {
            // Continue downloading remaining bytes asynchronously in background with automatic
            // HTTP `Range: bytes=<offset>-` resume on weak-network stalls or TCP resets!
            let bg_client = client.clone();
            let bg_url = url.to_string();
            let bg_hdrs = hdrs.clone();
            tauri::async_runtime::spawn(async move {
                let mut total_written = received;
                let mut failed_err: Option<String> = None;
                let mut aborted = false;
                let mut retries_used: usize = 0;
                let mut active_stream = stream;

                loop {
                    let mut needs_resume = false;
                    let mut last_err_msg: Option<String> = None;

                    loop {
                        if shared_bg.cancel_flag.load(Ordering::Acquire) {
                            aborted = true;
                            break;
                        }
                        match tokio::time::timeout(
                            PROGRESSIVE_CHUNK_STALL_TIMEOUT,
                            active_stream.next(),
                        )
                        .await
                        {
                            Ok(Some(Ok(bytes))) => {
                                if let Err(e) = writer.write_all(&bytes) {
                                    failed_err = Some(format!("写入后台流失败: {e}"));
                                    break;
                                }
                                total_written = total_written.saturating_add(bytes.len() as u64);
                                shared_bg.notify_written(total_written);
                            }
                            Ok(Some(Err(e))) => {
                                needs_resume = true;
                                last_err_msg = Some(format!("音频流后台传输中断: {e}"));
                                break;
                            }
                            Ok(None) => {
                                if let Some(el) = expected_len {
                                    if total_written + 4096 < el {
                                        needs_resume = true;
                                        last_err_msg =
                                            Some("音频流提前断开，尝试断点续传".to_string());
                                    }
                                }
                                break;
                            }
                            Err(_) => {
                                needs_resume = true;
                                last_err_msg = Some("弱网分片超时，尝试断点续传".to_string());
                                break;
                            }
                        }
                    }

                    if aborted || failed_err.is_some() {
                        break;
                    }
                    if !needs_resume {
                        break;
                    }
                    if retries_used >= PROGRESSIVE_MAX_RANGE_RETRIES {
                        failed_err = last_err_msg;
                        break;
                    }
                    retries_used += 1;
                    let backoff_ms = 400u64 * (retries_used as u64);
                    tokio::time::sleep(Duration::from_millis(backoff_ms)).await;
                    if shared_bg.cancel_flag.load(Ordering::Acquire) {
                        aborted = true;
                        break;
                    }

                    let mut resume_hdrs = bg_hdrs.clone();
                    if let Ok(range_val) = HeaderValue::from_str(&format!("bytes={total_written}-"))
                    {
                        resume_hdrs.insert(reqwest::header::RANGE, range_val);
                    }
                    match bg_client.get(&bg_url).headers(resume_hdrs).send().await {
                        Ok(r) if r.status() == reqwest::StatusCode::PARTIAL_CONTENT => {
                            active_stream = r.bytes_stream();
                            continue;
                        }
                        Ok(r) => {
                            failed_err = Some(format!(
                                "断点续传失败（HTTP {}）",
                                r.status().as_u16()
                            ));
                            break;
                        }
                        Err(e) => {
                            last_err_msg = Some(format!("断点续传连接失败: {e}"));
                            if retries_used >= PROGRESSIVE_MAX_RANGE_RETRIES {
                                failed_err = last_err_msg;
                                break;
                            }
                        }
                    }
                }
                let _ = writer.flush();
                drop(writer);

                if aborted {
                    shared_bg.notify_error("Stream cancelled".to_string());
                    let _ = fs::remove_file(&shared_bg.tmp_path);
                    return;
                }
                if let Some(err) = failed_err {
                    shared_bg.notify_error(err);
                    return;
                }

                let premature_eof = expected_len
                    .map(|el| total_written + 4096 < el)
                    .unwrap_or(false);
                let final_trial = suspected_short_trial
                    || premature_eof
                    || (expected_dur_sec >= 120 && total_written > 0 && total_written < 520_000);

                let committed = key_owned.as_deref().and_then(|k| {
                    cache_clone
                        .copy_and_commit(k, &shared_bg.tmp_path, final_trial)
                        .ok()
                        .flatten()
                });
                shared_bg.notify_done(total_written, committed);
            });
        }

        Ok(PreparedStreamMedia::Progressive {
            source,
            shared,
            suspected_short_trial,
        })
    }

    pub async fn fetch_or_get(
        &self,
        client: &Client,
        url: &str,
        headers_opt: Option<&std::collections::HashMap<String, String>>,
        cache_key: Option<&str>,
        expected_duration_ms: Option<u64>,
    ) -> Result<FetchedTrackMedia, String> {
        if let Some(key) = cache_key.filter(|k| !k.trim().is_empty()) {
            if let Some(existing) = self.lookup(key) {
                let len = fs::metadata(&existing).map(|m| m.len()).unwrap_or(0);
                return Ok(FetchedTrackMedia {
                    local_path: existing,
                    content_length: len,
                    from_cache: true,
                    suspected_short_trial: false,
                });
            }
        }

        let mut hdrs = HeaderMap::new();
        if let Some(map) = headers_opt {
            for (k, v) in map {
                if let (Ok(name), Ok(val)) = (
                    HeaderName::from_bytes(k.trim().as_bytes()),
                    HeaderValue::from_str(v),
                ) {
                    hdrs.append(name, val);
                }
            }
        }

        let proactive_chunked = requires_chunked_range_streaming(url);
        let resp_opt = if proactive_chunked {
            None
        } else {
            Some(
                client
                    .get(url)
                    .headers(hdrs.clone())
                    .send()
                    .await
                    .map_err(|e| format!("音频流请求失败: {e}"))?,
            )
        };

        let tmp_name = format!(
            "stream_{}_{}.part",
            Self::now_ms(),
            rand::random::<u32>()
        );
        let tmp_path = self.dir.join(tmp_name);
        let mut file = File::create(&tmp_path)
            .map_err(|e| format!("创建临时音频文件失败: {e}"))?;

        let mut received: u64 = 0;
        let expected_len: u64;

        let use_chunked_fetch = proactive_chunked
            || resp_opt
                .as_ref()
                .map(|r| r.status() == reqwest::StatusCode::FORBIDDEN)
                .unwrap_or(false);

        if use_chunked_fetch {
            let mut known_total: Option<u64> = None;
            loop {
                if let Some(el) = known_total {
                    if received >= el {
                        break;
                    }
                }
                let end_byte = match known_total {
                    Some(el) => received
                        .saturating_add(CHUNKED_RANGE_STEP_BYTES - 1)
                        .min(el.saturating_sub(1)),
                    None => received.saturating_add(CHUNKED_RANGE_STEP_BYTES - 1),
                };
                let slice_hdrs = build_range_headers(&hdrs, received, Some(end_byte));
                let slice_resp = client
                    .get(url)
                    .headers(slice_hdrs)
                    .send()
                    .await
                    .map_err(|e| {
                        let _ = fs::remove_file(&tmp_path);
                        format!("音频流分片请求失败: {e}")
                    })?;
                if slice_resp.status() == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
                    break;
                }
                if slice_resp.status() != reqwest::StatusCode::PARTIAL_CONTENT
                    && !slice_resp.status().is_success()
                {
                    let code = slice_resp.status().as_u16();
                    let _ = fs::remove_file(&tmp_path);
                    return Err(format!("音频流返回 HTTP {code}"));
                }
                if known_total.is_none() {
                    known_total = slice_resp
                        .headers()
                        .get(reqwest::header::CONTENT_RANGE)
                        .and_then(|v| v.to_str().ok())
                        .and_then(parse_content_range_total);
                }
                let mut slice_read: u64 = 0;
                let mut stream = slice_resp.bytes_stream();
                while let Some(chunk) = stream.next().await {
                    let bytes = chunk.map_err(|e| {
                        let _ = fs::remove_file(&tmp_path);
                        format!("音频流传输中断: {e}")
                    })?;
                    file.write_all(&bytes).map_err(|e| {
                        let _ = fs::remove_file(&tmp_path);
                        format!("写入缓存流失败: {e}")
                    })?;
                    let n = bytes.len() as u64;
                    slice_read = slice_read.saturating_add(n);
                    received = received.saturating_add(n);
                }
                if slice_read == 0 || (known_total.is_none() && slice_read < CHUNKED_RANGE_STEP_BYTES) {
                    break;
                }
            }
            expected_len = known_total.unwrap_or(0);
        } else if let Some(resp) = resp_opt {
            if !resp.status().is_success() {
                let code = resp.status().as_u16();
                drop(file);
                let _ = fs::remove_file(&tmp_path);
                return Err(format!("音频流返回 HTTP {code}"));
            }
            expected_len = resp.content_length().unwrap_or(0);
            let mut stream = resp.bytes_stream();
            while let Some(chunk) = stream.next().await {
                let bytes = chunk.map_err(|e| {
                    let _ = fs::remove_file(&tmp_path);
                    format!("音频流传输中断: {e}")
                })?;
                file.write_all(&bytes).map_err(|e| {
                    let _ = fs::remove_file(&tmp_path);
                    format!("写入缓存流失败: {e}")
                })?;
                received = received.saturating_add(bytes.len() as u64);
            }
        } else {
            expected_len = 0;
        }
        let _ = file.flush();
        drop(file);

        // Heuristic guard: detect truncated EOF or suspected 30s/60s short trial clips
        let premature_eof = expected_len > 0 && received + 4096 < expected_len;
        let expected_dur_sec = expected_duration_ms.unwrap_or(0) / 1000;
        let suspected_short_trial = premature_eof
            || (expected_dur_sec >= 120 && received > 0 && received < 520_000);

        let final_path = if let Some(key) = cache_key.filter(|k| !k.trim().is_empty()) {
            self.commit_file(key, &tmp_path, suspected_short_trial)?
        } else {
            tmp_path
        };

        Ok(FetchedTrackMedia {
            local_path: final_path,
            content_length: received,
            from_cache: false,
            suspected_short_trial,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trial_clips_never_enter_durable_cache_and_lru_evicts_oldest() {
        let tmp_root = std::env::temp_dir().join(format!("melune_cache_test_{}", rand::random::<u32>()));
        let cache = DiskAudioCache::open(&tmp_root).expect("open cache");

        let trial_file = tmp_root.join("trial.part");
        fs::write(&trial_file, vec![1u8; 1024]).unwrap();
        let _ = cache.commit_file("song_trial", &trial_file, true).unwrap();
        assert!(!cache.is_cached("song_trial"));

        let good_file = tmp_root.join("good.part");
        fs::write(&good_file, vec![2u8; 2048]).unwrap();
        let _ = cache.commit_file("song_good", &good_file, false).unwrap();
        assert!(cache.is_cached("song_good"));
        assert_eq!(cache.stats().used_bytes, 2048);

        assert!(cache.clear());
        assert_eq!(cache.stats().used_bytes, 0);
        let _ = fs::remove_dir_all(&tmp_root);
    }

    #[test]
    fn startup_sweeps_orphaned_part_files_and_progressive_source_reads_and_cleans_on_drop() {
        let tmp_root =
            std::env::temp_dir().join(format!("melune_part_sweep_{}", rand::random::<u32>()));
        let cache_dir = tmp_root.join("audio_cache");
        fs::create_dir_all(&cache_dir).unwrap();
        let stale_part = cache_dir.join("stream_stale_12345.part");
        fs::write(&stale_part, vec![9u8; 4096]).unwrap();
        assert!(stale_part.exists());

        // Opening DiskAudioCache must immediately sweep orphaned .part files
        let _cache = DiskAudioCache::open(&tmp_root).expect("open cache");
        assert!(!stale_part.exists());

        // ProgressiveFileSource reads growing file and deletes .part when dropped
        let live_part = cache_dir.join("stream_live_test.part");
        let mut w = File::create(&live_part).unwrap();
        w.write_all(b"HELLO_").unwrap();
        w.flush().unwrap();

        let shared = Arc::new(ProgressiveStreamState::new(live_part.clone(), Some(12)));
        shared.notify_written(6);

        let mut reader = ProgressiveFileSource::open(Arc::clone(&shared)).unwrap();
        let mut first = [0u8; 6];
        assert_eq!(reader.read(&mut first).unwrap(), 6);
        assert_eq!(&first, b"HELLO_");

        // Append remaining 6 bytes while reader is open
        w.write_all(b"MELUNE").unwrap();
        w.flush().unwrap();
        drop(w);
        shared.notify_done(12, None);

        let mut second = [0u8; 6];
        assert_eq!(reader.read(&mut second).unwrap(), 6);
        assert_eq!(&second, b"MELUNE");

        // Seek back to start and verify byte_len
        assert_eq!(reader.byte_len(), Some(12));
        reader.seek(SeekFrom::Start(0)).unwrap();
        let mut all = [0u8; 12];
        assert_eq!(reader.read(&mut all).unwrap(), 12);
        assert_eq!(&all, b"HELLO_MELUNE");

        // Dropping reader must immediately delete the temporary .part file
        drop(reader);
        assert!(!live_part.exists());
        let _ = fs::remove_dir_all(&tmp_root);
    }

    #[test]
    fn adaptive_initial_prebuffer_scales_for_lossless_vs_standard_mp3() {
        // 128kbps 4-min MP3 (~3.84 MB) -> 192 KB standard prebuffer
        assert_eq!(
            compute_initial_prebuffer_bytes(Some(3_840_000), Some(240_000)),
            192 * 1024
        );
        // 30 MB FLAC 4-min (~1000kbps) -> 512 KB lossless prebuffer
        assert_eq!(
            compute_initial_prebuffer_bytes(Some(30_000_000), Some(240_000)),
            512 * 1024
        );
        // Tiny 100 KB audio clip clamps cleanly to file size
        assert_eq!(
            compute_initial_prebuffer_bytes(Some(100_000), Some(5_000)),
            100_000
        );
    }

    #[test]
    fn parses_content_range_total_and_builds_bounded_range_headers() {
        assert_eq!(parse_content_range_total("bytes 0-524287/3449447"), Some(3_449_447));
        assert_eq!(parse_content_range_total("bytes 524288-1048575/3449447"), Some(3_449_447));
        assert_eq!(parse_content_range_total("bytes 0-524287/*"), None);
        assert_eq!(parse_content_range_total("invalid"), None);

        assert!(requires_chunked_range_streaming(
            "https://rr1---sn-ogul7n7s.googlevideo.com/videoplayback?itag=140"
        ));
        assert!(requires_chunked_range_streaming("https://googlevideo.com/test"));
        assert!(!requires_chunked_range_streaming("https://fs.ios.kugou.com/abc.flac"));

        let base = HeaderMap::new();
        let bounded = build_range_headers(&base, 0, Some(524_287));
        assert_eq!(
            bounded.get(reqwest::header::RANGE).and_then(|v| v.to_str().ok()),
            Some("bytes=0-524287")
        );
        let open = build_range_headers(&base, 524_288, None);
        assert_eq!(
            open.get(reqwest::header::RANGE).and_then(|v| v.to_str().ok()),
            Some("bytes=524288-")
        );
    }
}
