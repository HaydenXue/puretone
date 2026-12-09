mod audio;
mod connect;
mod http;
mod local_media;
mod storage;
mod updater;

use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use serde::Serialize;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{
    AppHandle, Emitter, LogicalPosition, LogicalSize, Manager, Size, State, WebviewUrl,
    WebviewWindowBuilder, WindowEvent,
};
use tauri_plugin_deep_link::DeepLinkExt;
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_opener::OpenerExt;

use audio::{AudioEngineState, MediaCommandEvent};
use connect::ConnectState;
use http::HttpState;
use local_media::{sanitize_file_name, DownloadState};
use storage::StorageState;
use updater::UpdaterState;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AppLaunchFlags {
    pub open_now_playing: bool,
    pub pending_deep_link: Option<String>,
    pub pending_open_plugin_id: Option<String>,
    pub version_name: String,
    pub version_code: u32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopWindowState {
    pub maximized: bool,
    pub fullscreen: bool,
    pub mini_mode: bool,
    pub platform: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLyricsWindowState {
    pub visible: bool,
    pub locked: bool,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveImageResult {
    pub saved: bool,
    pub path: Option<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OpenedResult {
    pub opened: bool,
}

#[derive(Debug, Clone)]
struct SavedWindowGeometry {
    width: f64,
    height: f64,
    x: f64,
    y: f64,
    was_maximized: bool,
}

pub struct DesktopAppState {
    pub close_to_tray: AtomicBool,
    pub tray_hint_emitted: AtomicBool,
    pub mini_mode: AtomicBool,
    pub lyrics_locked: AtomicBool,
    pub audio_cache_dir: PathBuf,
    saved_geometry: Mutex<Option<SavedWindowGeometry>>,
    pub pending_deep_link: Mutex<Option<String>>,
}

impl DesktopAppState {
    pub fn new(audio_cache_dir: PathBuf) -> Self {
        Self {
            close_to_tray: AtomicBool::new(true),
            tray_hint_emitted: AtomicBool::new(false),
            mini_mode: AtomicBool::new(false),
            lyrics_locked: AtomicBool::new(false),
            audio_cache_dir,
            saved_geometry: Mutex::new(None),
            pending_deep_link: Mutex::new(None),
        }
    }
}

pub(crate) fn exit_app_cleanly(app: &AppHandle) {
    if let Some(audio) = app.try_state::<Arc<AudioEngineState>>() {
        audio.stop();
    }
    if let Some(lw) = app.get_webview_window("desktop-lyrics") {
        let _ = lw.destroy();
    }
    if let Some(main_win) = app.get_webview_window("main") {
        let _ = main_win.hide();
    }
    // 1.2s failsafe watchdog so the app can NEVER hang as a zombie process on Windows WebView2 shutdown
    std::thread::spawn(|| {
        std::thread::sleep(std::time::Duration::from_millis(1200));
        std::process::exit(0);
    });
    app.exit(0);
}

fn emit_minimized_to_tray_hint_once(app: &AppHandle) {
    if let Some(ds) = app.try_state::<DesktopAppState>() {
        if !ds.tray_hint_emitted.swap(true, Ordering::AcqRel) {
            let _ = app.emit(
                "echo-sys://minimized-to-tray-hint",
                serde_json::json!({ "closeToTray": true }),
            );
        }
    }
}

fn current_platform_name() -> &'static str {
    if cfg!(target_os = "windows") {
        "windows"
    } else if cfg!(target_os = "macos") {
        "macos"
    } else {
        "linux"
    }
}

fn read_window_state(app: &AppHandle) -> DesktopWindowState {
    let mini_mode = app
        .try_state::<DesktopAppState>()
        .map(|ds| ds.mini_mode.load(Ordering::Relaxed))
        .unwrap_or(false);
    if let Some(win) = app.get_webview_window("main") {
        DesktopWindowState {
            maximized: win.is_maximized().unwrap_or(false),
            fullscreen: win.is_fullscreen().unwrap_or(false),
            mini_mode,
            platform: current_platform_name().to_string(),
        }
    } else {
        DesktopWindowState {
            maximized: false,
            fullscreen: false,
            mini_mode,
            platform: current_platform_name().to_string(),
        }
    }
}

fn read_desktop_lyrics_state(app: &AppHandle) -> DesktopLyricsWindowState {
    let visible = app
        .get_webview_window("desktop-lyrics")
        .and_then(|w| w.is_visible().ok())
        .unwrap_or(false);
    let locked = app
        .try_state::<DesktopAppState>()
        .map(|ds| ds.lyrics_locked.load(Ordering::Relaxed))
        .unwrap_or(false);
    DesktopLyricsWindowState { visible, locked }
}

fn compute_default_lyrics_position(app: &AppHandle, overlay_width: f64, overlay_height: f64) -> (f64, f64) {
    let mut pos_x = 260.0_f64;
    let mut pos_y = 680.0_f64;
    if let Some(main_win) = app.get_webview_window("main") {
        if let Ok(Some(monitor)) = main_win.current_monitor() {
            let scale = monitor.scale_factor().max(1.0);
            let mon_w = monitor.size().width as f64 / scale;
            let mon_h = monitor.size().height as f64 / scale;
            let mon_x = monitor.position().x as f64 / scale;
            let mon_y = monitor.position().y as f64 / scale;
            pos_x = mon_x + ((mon_w - overlay_width) * 0.5).max(16.0);
            pos_y = mon_y + (mon_h - overlay_height - 76.0).max(40.0);
        }
    }
    (pos_x, pos_y)
}

fn ensure_or_toggle_desktop_lyrics(app: &AppHandle, visible: bool) -> DesktopLyricsWindowState {
    if !visible {
        if let Some(win) = app.get_webview_window("desktop-lyrics") {
            let _ = win.hide();
        }
        let st = read_desktop_lyrics_state(app);
        let _ = app.emit("echo-sys://desktop-lyrics-state", st.clone());
        return st;
    }

    if let Some(win) = app.get_webview_window("desktop-lyrics") {
        let _ = win.show();
        let st = read_desktop_lyrics_state(app);
        let _ = app.emit("echo-sys://desktop-lyrics-state", st.clone());
        return st;
    }

    let overlay_width = 760.0_f64;
    let overlay_height = 124.0_f64;
    let (pos_x, pos_y) = compute_default_lyrics_position(app, overlay_width, overlay_height);

    let builder = WebviewWindowBuilder::new(
        app,
        "desktop-lyrics",
        WebviewUrl::App("index.html?window=desktop-lyrics".into()),
    )
    .title("MELUNE Lyrics")
    .inner_size(overlay_width, overlay_height)
    .min_inner_size(420.0, 92.0)
    .position(pos_x, pos_y)
    .decorations(false)
    .transparent(true)
    .shadow(false)
    .always_on_top(true)
    .skip_taskbar(true)
    .resizable(true)
    .focused(false);

    if let Ok(win) = builder.build() {
        let locked = app
            .try_state::<DesktopAppState>()
            .map(|ds| ds.lyrics_locked.load(Ordering::Relaxed))
            .unwrap_or(false);
        let _ = win.set_ignore_cursor_events(locked);
        let close_app = app.clone();
        win.on_window_event(move |ev| {
            if let WindowEvent::CloseRequested { api, .. } = ev {
                api.prevent_close();
                if let Some(w) = close_app.get_webview_window("desktop-lyrics") {
                    let _ = w.hide();
                }
                let st = read_desktop_lyrics_state(&close_app);
                let _ = close_app.emit("echo-sys://desktop-lyrics-state", st);
            }
        });
    }

    let st = read_desktop_lyrics_state(app);
    let _ = app.emit("echo-sys://desktop-lyrics-state", st.clone());
    st
}

fn reset_desktop_lyrics_position_internal(app: &AppHandle) -> DesktopLyricsWindowState {
    let overlay_width = 760.0_f64;
    let overlay_height = 124.0_f64;
    let (pos_x, pos_y) = compute_default_lyrics_position(app, overlay_width, overlay_height);
    if let Some(win) = app.get_webview_window("desktop-lyrics") {
        let _ = win.set_size(Size::Logical(LogicalSize::new(overlay_width, overlay_height)));
        let _ = win.set_position(LogicalPosition::new(pos_x, pos_y));
        let _ = win.show();
    }
    let st = read_desktop_lyrics_state(app);
    let _ = app.emit("echo-sys://desktop-lyrics-state", st.clone());
    st
}

fn set_desktop_lyrics_locked_internal(app: &AppHandle, locked: bool) -> DesktopLyricsWindowState {
    if let Some(ds) = app.try_state::<DesktopAppState>() {
        ds.lyrics_locked.store(locked, Ordering::Relaxed);
    }
    if let Some(win) = app.get_webview_window("desktop-lyrics") {
        let _ = win.set_ignore_cursor_events(locked);
    }
    let st = read_desktop_lyrics_state(app);
    let _ = app.emit("echo-sys://desktop-lyrics-state", st.clone());
    st
}

fn set_mini_mode_internal(app: &AppHandle, enabled: bool) -> DesktopWindowState {
    let Some(win) = app.get_webview_window("main") else {
        return read_window_state(app);
    };
    let Some(ds) = app.try_state::<DesktopAppState>() else {
        return read_window_state(app);
    };

    let currently_mini = ds.mini_mode.load(Ordering::Relaxed);
    if enabled == currently_mini {
        return read_window_state(app);
    }

    if enabled {
        let scale = win.scale_factor().unwrap_or(1.0).max(1.0);
        let was_maximized = win.is_maximized().unwrap_or(false);
        if was_maximized {
            let _ = win.unmaximize();
        }
        let size = win
            .inner_size()
            .map(|s| (s.width as f64 / scale, s.height as f64 / scale))
            .unwrap_or((1320.0, 840.0));
        let pos = win
            .outer_position()
            .map(|p| (p.x as f64 / scale, p.y as f64 / scale))
            .unwrap_or((120.0, 80.0));

        if let Ok(mut g) = ds.saved_geometry.lock() {
            *g = Some(SavedWindowGeometry {
                width: size.0.max(980.0),
                height: size.1.max(640.0),
                x: pos.0,
                y: pos.1,
                was_maximized,
            });
        }

        let _ = win.set_fullscreen(false);
        let _ = win.set_min_size(Some(Size::Logical(LogicalSize::new(308.0, 108.0))));
        let _ = win.set_size(Size::Logical(LogicalSize::new(364.0, 122.0)));
        let _ = win.set_always_on_top(true);
        ds.mini_mode.store(true, Ordering::Relaxed);
    } else {
        let _ = win.set_always_on_top(false);
        let _ = win.set_min_size(Some(Size::Logical(LogicalSize::new(980.0, 640.0))));
        let saved = ds.saved_geometry.lock().ok().and_then(|mut g| g.take());
        if let Some(geo) = saved {
            let _ = win.set_size(Size::Logical(LogicalSize::new(geo.width, geo.height)));
            let _ = win.set_position(LogicalPosition::new(geo.x, geo.y));
            if geo.was_maximized {
                let _ = win.maximize();
            }
        } else {
            let _ = win.set_size(Size::Logical(LogicalSize::new(1320.0, 840.0)));
            let _ = win.center();
        }
        ds.mini_mode.store(false, Ordering::Relaxed);
    }

    let st = read_window_state(app);
    let _ = app.emit("echo-sys://window-state", st.clone());
    st
}

#[tauri::command]
fn echo_sys_launch_flags(
    app: AppHandle,
    desktop: State<'_, DesktopAppState>,
) -> AppLaunchFlags {
    let deep = desktop
        .pending_deep_link
        .lock()
        .ok()
        .and_then(|mut g| g.take());
    AppLaunchFlags {
        open_now_playing: false,
        pending_deep_link: deep,
        pending_open_plugin_id: None,
        version_name: app.package_info().version.to_string(),
        version_code: 40,
    }
}

#[tauri::command]
async fn echo_sys_save_image(base64_image: String, file_name: Option<String>) -> SaveImageResult {
    tauri::async_runtime::spawn_blocking(move || {
        let payload = base64_image
            .split_once(",")
            .map(|(_, b)| b)
            .unwrap_or(&base64_image);
        let Ok(bytes) = BASE64.decode(payload.trim()) else {
            return SaveImageResult {
                saved: false,
                path: None,
            };
        };
        let dir = dirs::picture_dir()
            .or_else(dirs::download_dir)
            .unwrap_or_else(std::env::temp_dir)
            .join("MELUNE");
        if fs::create_dir_all(&dir).is_err() {
            return SaveImageResult {
                saved: false,
                path: None,
            };
        }
        let name = file_name
            .map(|f| sanitize_file_name(&f))
            .unwrap_or_else(|| format!("MELUNE_Poster_{}.png", rand::random::<u32>()));
        let final_name = if name.ends_with(".png") || name.ends_with(".jpg") || name.ends_with(".webp") {
            name
        } else {
            format!("{name}.png")
        };
        let dest = dir.join(final_name);
        if fs::write(&dest, &bytes).is_ok() {
            SaveImageResult {
                saved: true,
                path: Some(dest.to_string_lossy().to_string()),
            }
        } else {
            SaveImageResult {
                saved: false,
                path: None,
            }
        }
    })
    .await
    .unwrap_or(SaveImageResult {
        saved: false,
        path: None,
    })
}

#[tauri::command]
async fn echo_sys_save_text_file(
    app: AppHandle,
    default_name: String,
    content: String,
) -> Result<SaveImageResult, String> {
    let clean_raw = sanitize_file_name(default_name.trim());
    let clean_name = if clean_raw.is_empty() {
        "melune-backup.json".to_string()
    } else if clean_raw.ends_with(".json") {
        clean_raw
    } else {
        format!("{clean_raw}.json")
    };

    let (tx, rx) = tokio::sync::oneshot::channel();
    app.dialog()
        .file()
        .set_file_name(&clean_name)
        .add_filter("JSON Backup", &["json"])
        .save_file(move |picked| {
            let _ = tx.send(picked);
        });

    let picked = rx.await.map_err(|_| "Save dialog closed".to_string())?;
    let Some(file_path) = picked else {
        return Ok(SaveImageResult {
            saved: false,
            path: None,
        });
    };

    let dest = PathBuf::from(normalize_local_fs_path(&file_path.to_string()));
    let dest_str = dest.to_string_lossy().to_string();
    tokio::task::spawn_blocking(move || {
        if let Some(parent) = dest.parent() {
            let _ = fs::create_dir_all(parent);
        }
        fs::write(&dest, content.as_bytes()).map_err(|e| format!("Write backup file failed: {e}"))
    })
    .await
    .map_err(|e| format!("Save task failed: {e}"))??;

    Ok(SaveImageResult {
        saved: true,
        path: Some(dest_str),
    })
}

#[tauri::command]
fn echo_sys_open_external(app: AppHandle, url: String) -> OpenedResult {
    let opened = app.opener().open_url(url, None::<&str>).is_ok();
    OpenedResult { opened }
}

#[cfg(target_os = "windows")]
fn apply_windows_rounded_corners(win: &tauri::WebviewWindow, rounded: bool) {
    const DWMWA_WINDOW_CORNER_PREFERENCE: u32 = 33;
    const DWMWCP_DONOTROUND: u32 = 1;
    const DWMWCP_ROUND: u32 = 2;

    #[link(name = "dwmapi")]
    extern "system" {
        fn DwmSetWindowAttribute(
            hwnd: isize,
            dw_attribute: u32,
            pv_attribute: *const std::ffi::c_void,
            cb_attribute: u32,
        ) -> i32;
    }

    if let Ok(hwnd) = win.hwnd() {
        let pref: u32 = if rounded { DWMWCP_ROUND } else { DWMWCP_DONOTROUND };
        unsafe {
            let _ = DwmSetWindowAttribute(
                hwnd.0 as isize,
                DWMWA_WINDOW_CORNER_PREFERENCE,
                (&pref as *const u32).cast(),
                std::mem::size_of::<u32>() as u32,
            );
        }
    }
}

fn normalize_local_fs_path(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(stripped) = trimmed.strip_prefix("file:///") {
        // Windows file:///C:/... -> C:\...
        if stripped.len() >= 2 && stripped.as_bytes()[1] == b':' {
            return stripped.replace('/', "\\");
        }
        return format!("/{stripped}");
    }
    if let Some(stripped) = trimmed.strip_prefix("file://") {
        if stripped.len() >= 2 && stripped.as_bytes()[1] == b':' {
            return stripped.replace('/', "\\");
        }
        return stripped.to_string();
    }
    trimmed.to_string()
}

#[tauri::command]
fn echo_sys_open_folder(path: Option<String>) -> OpenedResult {
    let clean = normalize_local_fs_path(&path.unwrap_or_default());
    let target = if clean.is_empty() {
        let dir = dirs::audio_dir()
            .or_else(dirs::download_dir)
            .unwrap_or_else(std::env::temp_dir)
            .join("MELUNE");
        let _ = fs::create_dir_all(&dir);
        dir
    } else {
        PathBuf::from(clean)
    };

    #[cfg(target_os = "windows")]
    let opened = {
        let mut cmd = std::process::Command::new("explorer.exe");
        if target.is_file() {
            cmd.arg(format!("/select,{}", target.to_string_lossy()));
        } else {
            let dir = if target.exists() {
                target
            } else {
                target
                    .parent()
                    .map(|p| p.to_path_buf())
                    .unwrap_or(target)
            };
            cmd.arg(dir);
        }
        cmd.spawn().is_ok()
    };

    #[cfg(target_os = "macos")]
    let opened = {
        let mut cmd = std::process::Command::new("open");
        if target.is_file() {
            cmd.arg("-R").arg(&target);
        } else {
            cmd.arg(&target);
        }
        cmd.spawn().is_ok()
    };

    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    let opened = std::process::Command::new("xdg-open")
        .arg(if target.is_file() {
            target.parent().unwrap_or(&target)
        } else {
            &target
        })
        .spawn()
        .is_ok();

    OpenedResult { opened }
}

#[tauri::command]
fn echo_sys_reveal_in_folder(path: String) -> OpenedResult {
    let clean = normalize_local_fs_path(&path);
    if clean.is_empty() {
        return echo_sys_open_folder(None);
    }
    echo_sys_open_folder(Some(clean))
}

#[tauri::command]
async fn echo_sys_open_audio_cache_dir(desktop: State<'_, DesktopAppState>) -> Result<OpenedResult, String> {
    let dir = desktop.audio_cache_dir.clone();
    let _ = fs::create_dir_all(&dir);
    let path_str = dir.to_string_lossy().to_string();
    Ok(echo_sys_open_folder(Some(path_str)))
}

#[tauri::command]
fn echo_sys_window_state(app: AppHandle) -> DesktopWindowState {
    read_window_state(&app)
}

#[tauri::command]
async fn echo_sys_window_action(
    app: AppHandle,
    desktop: State<'_, DesktopAppState>,
    action: String,
) -> Result<DesktopWindowState, String> {
    if let Some(win) = app.get_webview_window("main") {
        match action.as_str() {
            "minimize" => {
                let _ = win.minimize();
            }
            "toggleMaximize" => {
                if desktop.mini_mode.load(Ordering::Relaxed) {
                    return Ok(set_mini_mode_internal(&app, false));
                }
                if win.is_maximized().unwrap_or(false) {
                    let _ = win.unmaximize();
                } else {
                    let _ = win.maximize();
                }
            }
            "toggleFullscreen" => {
                if desktop.mini_mode.load(Ordering::Relaxed) {
                    let _ = set_mini_mode_internal(&app, false);
                }
                let next = !win.is_fullscreen().unwrap_or(false);
                let _ = win.set_fullscreen(next);
            }
            "hideToTray" => {
                let _ = win.hide();
                emit_minimized_to_tray_hint_once(&app);
            }
            "close" => {
                if desktop.close_to_tray.load(Ordering::Relaxed) {
                    let _ = win.hide();
                    emit_minimized_to_tray_hint_once(&app);
                } else {
                    exit_app_cleanly(&app);
                }
            }
            _ => {}
        }
    }
    let st = read_window_state(&app);
    let _ = app.emit("echo-sys://window-state", st.clone());
    Ok(st)
}

#[tauri::command]
async fn echo_sys_set_mini_mode(app: AppHandle, enabled: bool) -> Result<DesktopWindowState, String> {
    Ok(set_mini_mode_internal(&app, enabled))
}

/// Async command prevents Windows WebView2 main-thread deadlock when building secondary windows.
#[tauri::command]
async fn echo_sys_desktop_lyrics_toggle(
    app: AppHandle,
    visible: bool,
) -> Result<DesktopLyricsWindowState, String> {
    Ok(ensure_or_toggle_desktop_lyrics(&app, visible))
}

#[tauri::command]
async fn echo_sys_desktop_lyrics_set_locked(
    app: AppHandle,
    locked: bool,
) -> Result<DesktopLyricsWindowState, String> {
    Ok(set_desktop_lyrics_locked_internal(&app, locked))
}

#[tauri::command]
async fn echo_sys_desktop_lyrics_reset_pos(
    app: AppHandle,
) -> Result<DesktopLyricsWindowState, String> {
    Ok(reset_desktop_lyrics_position_internal(&app))
}

#[tauri::command]
fn echo_sys_desktop_lyrics_state(app: AppHandle) -> DesktopLyricsWindowState {
    read_desktop_lyrics_state(&app)
}

#[tauri::command]
async fn echo_sys_desktop_lyrics_sync(app: AppHandle, payload: serde_json::Value) {
    if let Some(win) = app.get_webview_window("desktop-lyrics") {
        if win.is_visible().unwrap_or(false) {
            let _ = win.emit("echo-desktop-lyrics://sync", payload);
        }
    }
}

#[tauri::command]
fn echo_sys_set_theme(app: AppHandle, dark: bool) {
    #[cfg(target_os = "windows")]
    if let Some(win) = app.get_webview_window("main") {
        let _ = window_vibrancy::apply_mica(&win, Some(dark));
        let maximized = win.is_maximized().unwrap_or(false);
        apply_windows_rounded_corners(&win, !maximized);
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (&app, dark);
    }
}

#[tauri::command]
fn echo_sys_set_close_to_tray(desktop: State<'_, DesktopAppState>, enabled: bool) {
    desktop.close_to_tray.store(enabled, Ordering::Relaxed);
}

#[tauri::command]
async fn echo_sys_exit_app(app: AppHandle) {
    exit_app_cleanly(&app);
}

fn setup_tray(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let show_item = MenuItem::with_id(app, "show", "显示弥音主窗口", true, None::<&str>)?;
    let mini_item = MenuItem::with_id(app, "toggle_mini", "切换迷你悬浮小窗", true, None::<&str>)?;
    let play_item = MenuItem::with_id(app, "toggle_play", "播放 / 暂停", true, None::<&str>)?;
    let prev_item = MenuItem::with_id(app, "prev", "上一曲", true, None::<&str>)?;
    let next_item = MenuItem::with_id(app, "next", "下一曲", true, None::<&str>)?;
    let lyrics_item = MenuItem::with_id(app, "toggle_lyrics", "显示 / 隐藏桌面歌词", true, None::<&str>)?;
    let unlock_lyrics_item =
        MenuItem::with_id(app, "unlock_lyrics", "解锁桌面歌词（可拖动）", true, None::<&str>)?;
    let quit_item = MenuItem::with_id(app, "quit", "退出弥音 · MELUNE", true, None::<&str>)?;

    let menu = Menu::with_items(
        app,
        &[
            &show_item,
            &mini_item,
            &play_item,
            &prev_item,
            &next_item,
            &lyrics_item,
            &unlock_lyrics_item,
            &quit_item,
        ],
    )?;

    let mut builder = TrayIconBuilder::with_id("melune-tray")
        .menu(&menu)
        .tooltip("弥音 · MELUNE")
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "show" => {
                if let Some(win) = app.get_webview_window("main") {
                    let _ = win.show();
                    let _ = win.unminimize();
                    let _ = win.set_focus();
                }
            }
            "toggle_mini" => {
                let next = app
                    .try_state::<DesktopAppState>()
                    .map(|ds| !ds.mini_mode.load(Ordering::Relaxed))
                    .unwrap_or(true);
                if let Some(win) = app.get_webview_window("main") {
                    let _ = win.show();
                    let _ = win.unminimize();
                }
                let _ = set_mini_mode_internal(app, next);
            }
            "toggle_play" => {
                let playing = app
                    .try_state::<Arc<AudioEngineState>>()
                    .map(|a| a.is_playing())
                    .unwrap_or(false);
                let _ = app.emit(
                    "echo-player://media-command",
                    MediaCommandEvent {
                        command: if playing { "pause" } else { "play" }.to_string(),
                        position_ms: None,
                    },
                );
            }
            "prev" => {
                let _ = app.emit(
                    "echo-player://media-command",
                    MediaCommandEvent {
                        command: "previous".to_string(),
                        position_ms: None,
                    },
                );
            }
            "next" => {
                let _ = app.emit(
                    "echo-player://media-command",
                    MediaCommandEvent {
                        command: "next".to_string(),
                        position_ms: None,
                    },
                );
            }
            "toggle_lyrics" => {
                let app_clone = app.clone();
                tauri::async_runtime::spawn(async move {
                    let cur = read_desktop_lyrics_state(&app_clone).visible;
                    let _ = ensure_or_toggle_desktop_lyrics(&app_clone, !cur);
                });
            }
            "unlock_lyrics" => {
                let locked = app
                    .try_state::<DesktopAppState>()
                    .map(|ds| ds.lyrics_locked.load(Ordering::Relaxed))
                    .unwrap_or(false);
                let _ = set_desktop_lyrics_locked_internal(app, !locked);
            }
            "quit" => {
                exit_app_cleanly(app);
            }
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                let app = tray.app_handle();
                if let Some(win) = app.get_webview_window("main") {
                    if win.is_visible().unwrap_or(false) {
                        let _ = win.set_focus();
                    } else {
                        let _ = win.show();
                        let _ = win.unminimize();
                        let _ = win.set_focus();
                    }
                }
            }
        });

    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }

    builder.build(app)?;
    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, args, _cwd| {
            if let Some(win) = app.get_webview_window("main") {
                let _ = win.show();
                let _ = win.unminimize();
                let _ = win.set_focus();
            }
            for arg in args {
                if arg.starts_with("melune://") {
                    let _ = app.emit(
                        "echo-sys://deep-link",
                        serde_json::json!({ "url": arg }),
                    );
                }
            }
        }))
        .plugin(tauri_plugin_deep_link::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_opener::init())
        .setup(|app| {
            let handle = app.handle().clone();

            let data_dir = app
                .path()
                .app_data_dir()
                .unwrap_or_else(|_| std::env::temp_dir().join("melune_data"));
            let cache_dir = app
                .path()
                .app_cache_dir()
                .unwrap_or_else(|_| std::env::temp_dir().join("melune_cache"));

            let http_state = HttpState::new()?;
            let storage_state = Arc::new(StorageState::open(&data_dir)?);
            let download_state = DownloadState::new();
            let desktop_state = DesktopAppState::new(cache_dir.join("audio_cache"));

            #[cfg(target_os = "windows")]
            let hwnd_raw = app
                .get_webview_window("main")
                .and_then(|w| w.hwnd().ok())
                .map(|h| h.0 as usize);
            #[cfg(not(target_os = "windows"))]
            let hwnd_raw: Option<usize> = None;

            let audio_state = Arc::new(AudioEngineState::new(
                handle.clone(),
                &cache_dir,
                &data_dir,
                hwnd_raw,
            )?);
            AudioEngineState::spawn_time_ticker(audio_state.clone());
            let updater_state = UpdaterState::new();
            let connect_state = ConnectState::new(handle.clone());

            app.manage(http_state);
            app.manage(storage_state);
            app.manage(download_state);
            app.manage(desktop_state);
            app.manage(audio_state);
            app.manage(updater_state);
            app.manage(connect_state);

            // Explicitly bind crisp 256px rounded-rectangle squircle icon at runtime so Windows Taskbar & Alt-Tab
            // never fall back to stale shell IconCache entries.
            if let Some(win) = app.get_webview_window("main") {
                let icon = tauri::include_image!("icons/128x128@2x.png");
                let _ = win.set_icon(icon);
            }

            // Apply native Windows 11 DWM rounded corners & subtle OS vibrancy (fails gracefully on Win10)
            #[cfg(target_os = "windows")]
            if let Some(win) = app.get_webview_window("main") {
                let _ = window_vibrancy::apply_mica(&win, None);
                apply_windows_rounded_corners(&win, true);
            }
            #[cfg(target_os = "macos")]
            if let Some(win) = app.get_webview_window("main") {
                let _ = window_vibrancy::apply_vibrancy(
                    &win,
                    window_vibrancy::NSVisualEffectMaterial::HudWindow,
                    None,
                    Some(16.0),
                );
            }

            let _ = setup_tray(&handle);

            // Wire melune:// deep-link events
            let dl_handle = handle.clone();
            app.deep_link().on_open_url(move |event| {
                for url in event.urls() {
                    let s = url.to_string();
                    if let Some(ds) = dl_handle.try_state::<DesktopAppState>() {
                        if let Ok(mut pending) = ds.pending_deep_link.lock() {
                            *pending = Some(s.clone());
                        }
                    }
                    let _ = dl_handle.emit(
                        "echo-sys://deep-link",
                        serde_json::json!({ "url": s }),
                    );
                }
            });

            // Intercept window close to minimize to tray when enabled
            if let Some(win) = app.get_webview_window("main") {
                let win_handle = handle.clone();
                let win_ref = win.clone();
                win.on_window_event(move |event| match event {
                    WindowEvent::CloseRequested { api, .. } => {
                        if let Some(ds) = win_handle.try_state::<DesktopAppState>() {
                            if ds.close_to_tray.load(Ordering::Relaxed) {
                                api.prevent_close();
                                let _ = win_ref.hide();
                                emit_minimized_to_tray_hint_once(&win_handle);
                            } else {
                                api.prevent_close();
                                exit_app_cleanly(&win_handle);
                            }
                        }
                    }
                    WindowEvent::Resized(_) => {
                        #[cfg(target_os = "windows")]
                        {
                            let maximized = win_ref.is_maximized().unwrap_or(false);
                            apply_windows_rounded_corners(&win_ref, !maximized);
                        }
                        let _ = win_handle
                            .emit("echo-sys://window-state", read_window_state(&win_handle));
                    }
                    _ => {}
                });
            }

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            // Zero-CORS HTTP & Headerless Cover Proxy
            http::echo_http_request,
            http::echo_http_cancel,
            http::echo_sys_proxy_image,
            // Encrypted SQLite KV & Snapshot Cache
            storage::echo_sys_kv_get,
            storage::echo_sys_kv_set,
            storage::echo_sys_kv_delete,
            storage::echo_sys_kv_keys,
            storage::echo_sys_snapshot_stats,
            storage::echo_sys_snapshot_clear,
            // Local Media Scanner & Streaming Tag Downloader
            local_media::echo_sys_pick_audio_folder,
            local_media::echo_sys_pick_audio_files,
            local_media::echo_sys_probe_local_audio_paths,
            local_media::echo_sys_import_dropped_audio,
            local_media::echo_sys_scan_local_audio,
            local_media::echo_sys_read_cover_data_url,
            local_media::echo_sys_download_audio,
            local_media::echo_sys_cancel_download,
            // Pure-Rust Native Audio Engine v3 (Persistent Dual-Deck Crossfade/Gapless, Lookahead, LUFS & Partitioned FFT Spatial DSP)
            audio::echo_player_load,
            audio::echo_player_crossfade_load,
            audio::echo_player_sync_upcoming,
            audio::echo_player_clear_next,
            audio::echo_player_play,
            audio::echo_player_pause,
            audio::echo_player_fade_out_pause,
            audio::echo_player_stop,
            audio::echo_player_seek,
            audio::echo_player_set_volume,
            audio::echo_player_set_speed,
            audio::echo_player_set_repeat_one,
            audio::echo_player_set_transition_config,
            audio::echo_player_set_loudness_config,
            audio::echo_player_get_loudness_stats,
            audio::echo_player_get_audio_spec,
            audio::echo_player_set_eq_preset,
            audio::echo_player_set_eq_bands,
            audio::echo_player_set_output_gain,
            audio::echo_player_apply_spatial_effect,
            audio::echo_player_set_spatial_wet_mix,
            audio::echo_player_clear_spatial_effect,
            audio::echo_player_list_local_spatial_effects,
            audio::echo_player_import_local_spatial_effect,
            audio::echo_player_update_metadata,
            audio::echo_player_get_state,
            audio::echo_player_cache_stats,
            audio::echo_player_set_cache_max_mb,
            audio::echo_player_is_cached,
            audio::echo_player_remove_cached,
            audio::echo_player_clear_cache,
            audio::echo_player_list_devices,
            audio::echo_player_set_device,
            // Native In-App Desktop Self-Updater (Multi-Mirror + SHA-256 + NSIS/Portable)
            updater::echo_sys_get_install_mode,
            updater::echo_sys_download_desktop_update,
            updater::echo_sys_cancel_desktop_update,
            updater::echo_sys_install_desktop_update,
            // App-Native Zero-Friction MELUNE Connect (UDP Auto-Discovery + HTTP + HMAC Handshake + Built-in Web Remote)
            connect::echo_connect_get_info,
            connect::echo_connect_set_account_secret,
            connect::echo_connect_set_discovery,
            connect::echo_connect_set_device_name,
            connect::echo_connect_rotate_pin,
            connect::echo_connect_update_snapshot,
            connect::echo_connect_sync_local_library,
            connect::echo_connect_disconnect_client,
            // Desktop Window, MiniPlayer, Floating Lyrics, System & Theme
            echo_sys_launch_flags,
            echo_sys_save_image,
            echo_sys_save_text_file,
            echo_sys_open_external,
            echo_sys_open_folder,
            echo_sys_reveal_in_folder,
            echo_sys_open_audio_cache_dir,
            echo_sys_window_state,
            echo_sys_window_action,
            echo_sys_set_mini_mode,
            echo_sys_desktop_lyrics_toggle,
            echo_sys_desktop_lyrics_set_locked,
            echo_sys_desktop_lyrics_reset_pos,
            echo_sys_desktop_lyrics_state,
            echo_sys_desktop_lyrics_sync,
            echo_sys_set_theme,
            echo_sys_set_close_to_tray,
            echo_sys_exit_app,
        ])
        .run(tauri::generate_context!())
        .expect("error while running MELUNE desktop application");
}
