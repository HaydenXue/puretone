//! Native Windows Taskbar Thumbnail Preview Toolbar (Prev / Play-Pause / Next — Issue #83).
//! Uses Win32 `ITaskbarList3::ThumbBarAddButtons` + `SetWindowSubclass` with crisp
//! runtime-rasterized 32x32 ARGB vector glyphs (zero external `.ico` assets).
//! Compiles to zero-cost no-ops on macOS & Linux.

use tauri::AppHandle;

#[cfg(target_os = "windows")]
mod imp {
    use std::ffi::c_void;
    use std::sync::atomic::{AtomicBool, Ordering};

    use tauri::{AppHandle, Emitter, Manager};
    use windows::core::PCWSTR;
    use windows::Win32::Foundation::{HANDLE, HWND, LPARAM, LRESULT, WPARAM};
    use windows::Win32::Graphics::Gdi::{
        CreateBitmap, CreateDIBSection, DeleteObject, GetDC, ReleaseDC, BITMAPINFO,
        BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS, HBITMAP, HGDIOBJ,
    };
    use windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED,
    };
    use windows::Win32::UI::Shell::{
        DefSubclassProc, ITaskbarList3, RemoveWindowSubclass, SetWindowSubclass, TaskbarList,
        THBF_ENABLED, THBN_CLICKED, THB_FLAGS, THB_ICON, THB_TOOLTIP, THUMBBUTTON,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        CreateIconIndirect, DestroyIcon, RegisterWindowMessageW, HICON, ICONINFO, WM_COMMAND,
        WM_NCDESTROY,
    };

    use crate::audio::MediaCommandEvent;

    const SUBCLASS_ID: usize = 0x4D45_4C55; // "MELU"
    const BTN_ID_PREV: u32 = 4101;
    const BTN_ID_PLAY_PAUSE: u32 = 4102;
    const BTN_ID_NEXT: u32 = 4103;

    static LAST_PLAYING: AtomicBool = AtomicBool::new(false);
    static TOOLBAR_INSTALLED: AtomicBool = AtomicBool::new(false);

    struct TaskbarSubclassData {
        app: AppHandle,
        taskbar_created_msg: u32,
        icon_prev: HICON,
        icon_play: HICON,
        icon_pause: HICON,
        icon_next: HICON,
        buttons_added: AtomicBool,
    }

    impl Drop for TaskbarSubclassData {
        fn drop(&mut self) {
            unsafe {
                if !self.icon_prev.is_invalid() {
                    let _ = DestroyIcon(self.icon_prev);
                }
                if !self.icon_play.is_invalid() {
                    let _ = DestroyIcon(self.icon_play);
                }
                if !self.icon_pause.is_invalid() {
                    let _ = DestroyIcon(self.icon_pause);
                }
                if !self.icon_next.is_invalid() {
                    let _ = DestroyIcon(self.icon_next);
                }
            }
        }
    }

    fn encode_tooltip(text: &str) -> [u16; 260] {
        let mut buf = [0u16; 260];
        for (i, ch) in text.encode_utf16().take(259).enumerate() {
            buf[i] = ch;
        }
        buf
    }

    fn point_in_triangle(
        px: f32,
        py: f32,
        ax: f32,
        ay: f32,
        bx: f32,
        by: f32,
        cx: f32,
        cy: f32,
    ) -> bool {
        let d1 = (px - bx) * (ay - by) - (ax - bx) * (py - by);
        let d2 = (px - cx) * (by - cy) - (bx - cx) * (py - cy);
        let d3 = (px - ax) * (cy - ay) - (cx - ax) * (py - ay);
        let has_neg = (d1 < 0.0) || (d2 < 0.0) || (d3 < 0.0);
        let has_pos = (d1 > 0.0) || (d2 > 0.0) || (d3 > 0.0);
        !(has_neg && has_pos)
    }

    /// Rasterizes a crisp 32x32 4x4-supersampled white glyph into a Win32 `HICON` with alpha channel.
    fn create_glyph_icon<F>(inside: F) -> HICON
    where
        F: Fn(f32, f32) -> bool,
    {
        const SIZE: usize = 32;
        let mut bgra = vec![0u8; SIZE * SIZE * 4];
        for y in 0..SIZE {
            for x in 0..SIZE {
                let mut hits = 0u32;
                for sy in 0..4 {
                    for sx in 0..4 {
                        let u = (x as f32 + (sx as f32 + 0.5) * 0.25) / SIZE as f32;
                        let v = (y as f32 + (sy as f32 + 0.5) * 0.25) / SIZE as f32;
                        if inside(u, v) {
                            hits += 1;
                        }
                    }
                }
                if hits > 0 {
                    let alpha = ((hits * 255 + 8) / 16).min(255) as u8;
                    let idx = (y * SIZE + x) * 4;
                    // Premultiplied crisp white (248) so it reads cleanly on dark & light Win10/11 taskbars
                    let premul = ((248u32 * alpha as u32) / 255) as u8;
                    bgra[idx] = premul;
                    bgra[idx + 1] = premul;
                    bgra[idx + 2] = premul;
                    bgra[idx + 3] = alpha;
                }
            }
        }

        unsafe {
            let mut bmi = BITMAPINFO::default();
            bmi.bmiHeader = BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: SIZE as i32,
                biHeight: -(SIZE as i32), // top-down DIB
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            };
            let hdc = GetDC(HWND::default());
            let mut bits: *mut c_void = std::ptr::null_mut();
            let hbm_color: HBITMAP = match CreateDIBSection(
                hdc,
                &bmi,
                DIB_RGB_COLORS,
                &mut bits,
                HANDLE::default(),
                0,
            ) {
                Ok(bmp) => bmp,
                Err(_) => {
                    ReleaseDC(HWND::default(), hdc);
                    return HICON::default();
                }
            };
            ReleaseDC(HWND::default(), hdc);
            if hbm_color.is_invalid() || bits.is_null() {
                if !hbm_color.is_invalid() {
                    let _ = DeleteObject(HGDIOBJ(hbm_color.0));
                }
                return HICON::default();
            }
            std::ptr::copy_nonoverlapping(bgra.as_ptr(), bits as *mut u8, bgra.len());

            let mask_bytes = vec![0u8; (SIZE / 8) * SIZE];
            let hbm_mask = CreateBitmap(SIZE as i32, SIZE as i32, 1, 1, Some(mask_bytes.as_ptr() as *const c_void));
            let icon_info = ICONINFO {
                fIcon: true.into(),
                xHotspot: 0,
                yHotspot: 0,
                hbmMask: hbm_mask,
                hbmColor: hbm_color,
            };
            let hicon = CreateIconIndirect(&icon_info).unwrap_or_default();
            let _ = DeleteObject(HGDIOBJ(hbm_color.0));
            if !hbm_mask.is_invalid() {
                let _ = DeleteObject(HGDIOBJ(hbm_mask.0));
            }
            hicon
        }
    }

    fn build_icons() -> (HICON, HICON, HICON, HICON) {
        let icon_prev = create_glyph_icon(|u, v| {
            let bar = (0.20..=0.31).contains(&u) && (0.22..=0.78).contains(&v);
            let tri = point_in_triangle(u, v, 0.34, 0.50, 0.78, 0.22, 0.78, 0.78);
            bar || tri
        });
        let icon_play = create_glyph_icon(|u, v| {
            point_in_triangle(u, v, 0.28, 0.18, 0.80, 0.50, 0.28, 0.82)
        });
        let icon_pause = create_glyph_icon(|u, v| {
            let left = (0.25..=0.41).contains(&u) && (0.20..=0.80).contains(&v);
            let right = (0.59..=0.75).contains(&u) && (0.20..=0.80).contains(&v);
            left || right
        });
        let icon_next = create_glyph_icon(|u, v| {
            let tri = point_in_triangle(u, v, 0.22, 0.22, 0.66, 0.50, 0.22, 0.78);
            let bar = (0.69..=0.80).contains(&u) && (0.22..=0.78).contains(&v);
            tri || bar
        });
        (icon_prev, icon_play, icon_pause, icon_next)
    }

    fn build_buttons(data: &TaskbarSubclassData, is_playing: bool) -> [THUMBBUTTON; 3] {
        let mask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
        let play_icon = if is_playing { data.icon_pause } else { data.icon_play };
        let play_tip = if is_playing { "暂停" } else { "播放" };
        [
            THUMBBUTTON {
                dwMask: mask,
                iId: BTN_ID_PREV,
                iBitmap: 0,
                hIcon: data.icon_prev,
                szTip: encode_tooltip("上一曲"),
                dwFlags: THBF_ENABLED,
            },
            THUMBBUTTON {
                dwMask: mask,
                iId: BTN_ID_PLAY_PAUSE,
                iBitmap: 0,
                hIcon: play_icon,
                szTip: encode_tooltip(play_tip),
                dwFlags: THBF_ENABLED,
            },
            THUMBBUTTON {
                dwMask: mask,
                iId: BTN_ID_NEXT,
                iBitmap: 0,
                hIcon: data.icon_next,
                szTip: encode_tooltip("下一曲"),
                dwFlags: THBF_ENABLED,
            },
        ]
    }

    unsafe fn with_taskbar_list<F: FnOnce(&ITaskbarList3)>(f: F) {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        if let Ok(tb) = CoCreateInstance::<_, ITaskbarList3>(&TaskbarList, None, CLSCTX_INPROC_SERVER) {
            if tb.HrInit().is_ok() {
                f(&tb);
            }
        }
    }

    unsafe fn attach_or_update_buttons(hwnd: HWND, data: &TaskbarSubclassData, force_add: bool) {
        let playing = LAST_PLAYING.load(Ordering::Relaxed);
        let buttons = build_buttons(data, playing);
        with_taskbar_list(|tb| {
            if force_add || !data.buttons_added.load(Ordering::Relaxed) {
                if tb.ThumbBarAddButtons(hwnd, &buttons).is_ok() {
                    data.buttons_added.store(true, Ordering::Relaxed);
                } else {
                    let _ = tb.ThumbBarUpdateButtons(hwnd, &buttons);
                    data.buttons_added.store(true, Ordering::Relaxed);
                }
            } else {
                let _ = tb.ThumbBarUpdateButtons(hwnd, &buttons);
            }
        });
    }

    unsafe extern "system" fn taskbar_subclass_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
        uid_subclass: usize,
        dw_ref_data: usize,
    ) -> LRESULT {
        if dw_ref_data != 0 {
            let data = &*(dw_ref_data as *const TaskbarSubclassData);
            if msg == data.taskbar_created_msg && data.taskbar_created_msg != 0 {
                attach_or_update_buttons(hwnd, data, true);
            } else if msg == WM_COMMAND {
                let hi = ((wparam.0 >> 16) & 0xFFFF) as u32;
                let lo = (wparam.0 & 0xFFFF) as u32;
                if hi == THBN_CLICKED {
                    let cmd = match lo {
                        BTN_ID_PREV => Some("previous"),
                        BTN_ID_PLAY_PAUSE => Some("toggle"),
                        BTN_ID_NEXT => Some("next"),
                        _ => None,
                    };
                    if let Some(command) = cmd {
                        let _ = data.app.emit(
                            "echo-player://media-command",
                            MediaCommandEvent {
                                command: command.to_string(),
                                position_ms: None,
                            },
                        );
                        return LRESULT(0);
                    }
                }
            } else if msg == WM_NCDESTROY {
                let _ = RemoveWindowSubclass(hwnd, Some(taskbar_subclass_proc), uid_subclass);
                let boxed = Box::from_raw(dw_ref_data as *mut TaskbarSubclassData);
                drop(boxed);
                TOOLBAR_INSTALLED.store(false, Ordering::Relaxed);
                return DefSubclassProc(hwnd, msg, wparam, lparam);
            }
        }
        DefSubclassProc(hwnd, msg, wparam, lparam)
    }

    /// Installs the Windows Taskbar Thumbnail Preview Toolbar on the `main` window.
    pub fn install_taskbar_toolbar(app: &AppHandle) {
        if TOOLBAR_INSTALLED.swap(true, Ordering::AcqRel) {
            return;
        }
        let app_clone = app.clone();
        let _ = app.run_on_main_thread(move || {
            let Some(win) = app_clone.get_webview_window("main") else {
                TOOLBAR_INSTALLED.store(false, Ordering::Relaxed);
                return;
            };
            let Ok(raw_hwnd) = win.hwnd() else {
                TOOLBAR_INSTALLED.store(false, Ordering::Relaxed);
                return;
            };
            let hwnd = HWND(raw_hwnd.0);
            let msg_name: Vec<u16> = "TaskbarButtonCreated\0".encode_utf16().collect();
            let taskbar_created_msg = unsafe { RegisterWindowMessageW(PCWSTR(msg_name.as_ptr())) };
            let (icon_prev, icon_play, icon_pause, icon_next) = build_icons();
            let state = Box::new(TaskbarSubclassData {
                app: app_clone.clone(),
                taskbar_created_msg,
                icon_prev,
                icon_play,
                icon_pause,
                icon_next,
                buttons_added: AtomicBool::new(false),
            });
            let raw_ptr = Box::into_raw(state);
            unsafe {
                if SetWindowSubclass(hwnd, Some(taskbar_subclass_proc), SUBCLASS_ID, raw_ptr as usize).as_bool() {
                    attach_or_update_buttons(hwnd, &*raw_ptr, false);
                } else {
                    drop(Box::from_raw(raw_ptr));
                    TOOLBAR_INSTALLED.store(false, Ordering::Relaxed);
                }
            }
        });
    }

    /// Synchronizes the taskbar thumbnail Play/Pause button glyph & tooltip whenever playback state changes.
    pub fn update_taskbar_playing(app: &AppHandle, is_playing: bool) {
        let prev = LAST_PLAYING.swap(is_playing, Ordering::AcqRel);
        if prev == is_playing || !TOOLBAR_INSTALLED.load(Ordering::Relaxed) {
            return;
        }
        let app_clone = app.clone();
        let _ = app.run_on_main_thread(move || {
            let Some(win) = app_clone.get_webview_window("main") else {
                return;
            };
            let Ok(raw_hwnd) = win.hwnd() else {
                return;
            };
            let hwnd = HWND(raw_hwnd.0);
            let (icon_prev, icon_play, icon_pause, icon_next) = build_icons();
            let mask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
            let play_icon = if is_playing { icon_pause } else { icon_play };
            let play_tip = if is_playing { "暂停" } else { "播放" };
            let buttons = [
                THUMBBUTTON {
                    dwMask: mask,
                    iId: BTN_ID_PREV,
                    iBitmap: 0,
                    hIcon: icon_prev,
                    szTip: encode_tooltip("上一曲"),
                    dwFlags: THBF_ENABLED,
                },
                THUMBBUTTON {
                    dwMask: mask,
                    iId: BTN_ID_PLAY_PAUSE,
                    iBitmap: 0,
                    hIcon: play_icon,
                    szTip: encode_tooltip(play_tip),
                    dwFlags: THBF_ENABLED,
                },
                THUMBBUTTON {
                    dwMask: mask,
                    iId: BTN_ID_NEXT,
                    iBitmap: 0,
                    hIcon: icon_next,
                    szTip: encode_tooltip("下一曲"),
                    dwFlags: THBF_ENABLED,
                },
            ];
            unsafe {
                with_taskbar_list(|tb| {
                    let _ = tb.ThumbBarUpdateButtons(hwnd, &buttons);
                });
                if !icon_prev.is_invalid() {
                    let _ = DestroyIcon(icon_prev);
                }
                if !icon_play.is_invalid() {
                    let _ = DestroyIcon(icon_play);
                }
                if !icon_pause.is_invalid() {
                    let _ = DestroyIcon(icon_pause);
                }
                if !icon_next.is_invalid() {
                    let _ = DestroyIcon(icon_next);
                }
            }
        });
    }
}

#[cfg(not(target_os = "windows"))]
mod imp {
    use tauri::AppHandle;

    pub fn install_taskbar_toolbar(_app: &AppHandle) {}
    pub fn update_taskbar_playing(_app: &AppHandle, _is_playing: bool) {}
}

pub fn install_taskbar_toolbar(app: &AppHandle) {
    imp::install_taskbar_toolbar(app);
}

pub fn update_taskbar_playing(app: &AppHandle, is_playing: bool) {
    imp::update_taskbar_playing(app, is_playing);
}
