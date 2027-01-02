#include "taskbar_lyrics_window.h"

#include <windows.h>
#include <windowsx.h>
#include <objidl.h>
#include <shellapi.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstring>

// Windows SDK gdiplustypes.h uses unqualified min/max inside namespace Gdiplus,
// which fails when NOMINMAX is defined unless std::min/std::max are visible.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus

#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable : 4458)
#endif
#include <gdiplus.h>
#if defined(_MSC_VER)
#pragma warning(pop)
#endif

namespace {

constexpr wchar_t kTaskbarLyricsWindowClass[] = L"MELUNE_TASKBAR_LYRICS_WND";
constexpr wchar_t kDefaultTaskbarPlaceholder[] = L"\u5F25\u97F3 \u00B7 MELUNE";

constexpr wchar_t kExplorerAdvancedRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced";
constexpr wchar_t kTaskbarAlignmentRegValue[] = L"TaskbarAl";

constexpr wchar_t kPersonalizeRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr wchar_t kSystemLightThemeRegValue[] = L"SystemUsesLightTheme";

constexpr UINT_PTR kHealthTimerId = 1;
constexpr UINT kHealthTimerIntervalMs = 200;

using GetDpiForWindowFn = UINT(WINAPI*)(HWND);

UINT QueryWindowDpi(HWND hwnd) {
  if (hwnd != nullptr) {
    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    if (user32 != nullptr) {
      auto get_dpi_for_window = reinterpret_cast<GetDpiForWindowFn>(
          GetProcAddress(user32, "GetDpiForWindow"));
      if (get_dpi_for_window != nullptr) {
        const UINT dpi = get_dpi_for_window(hwnd);
        if (dpi > 0) {
          return dpi;
        }
      }
    }
    const UINT flutter_dpi = FlutterDesktopGetDpiForHWND(hwnd);
    if (flutter_dpi > 0) {
      return flutter_dpi;
    }
  }
  const POINT origin = {0, 0};
  HMONITOR monitor = MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
  const UINT mon_dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return mon_dpi > 0 ? mon_dpi : 96u;
}

int ScaleInt(int logical_value, double scale_factor) {
  return static_cast<int>(std::lround(logical_value * scale_factor));
}

std::string NormalizePosition(const std::string& raw) {
  std::string lower;
  lower.reserve(raw.size());
  for (unsigned char ch : raw) {
    lower.push_back(static_cast<char>(std::tolower(ch)));
  }
  if (lower == "center" || lower == "right") {
    return lower;
  }
  return "left";
}

bool QueryTaskbarLightTheme() {
  DWORD light_theme = 0;
  DWORD size = sizeof(light_theme);
  const LSTATUS status = RegGetValueW(
      HKEY_CURRENT_USER, kPersonalizeRegKey, kSystemLightThemeRegValue,
      RRF_RT_REG_DWORD, nullptr, &light_theme, &size);
  if (status == ERROR_SUCCESS) {
    return light_theme != 0;
  }
  return false;
}

bool QueryTaskbarCentered(HWND tray_hwnd) {
  DWORD alignment = 1;
  DWORD size = sizeof(alignment);
  const LSTATUS status = RegGetValueW(
      HKEY_CURRENT_USER, kExplorerAdvancedRegKey, kTaskbarAlignmentRegValue,
      RRF_RT_REG_DWORD, nullptr, &alignment, &size);
  if (status == ERROR_SUCCESS) {
    return alignment != 0;
  }
  // When TaskbarAl is absent: Win11 XAML taskbar defaults to centered (1),
  // whereas classic Win10 taskbar is left-aligned (0).
  if (tray_hwnd != nullptr) {
    HWND xaml_bridge = FindWindowExW(
        tray_hwnd, nullptr, L"Windows.UI.Composition.DesktopWindowContentBridge",
        nullptr);
    return xaml_bridge != nullptr;
  }
  return true;
}

bool IsRectValid(const RECT& r) {
  return r.right > r.left && r.bottom > r.top;
}

bool RectsEqual(const RECT& a, const RECT& b) {
  return a.left == b.left && a.top == b.top && a.right == b.right &&
         a.bottom == b.bottom;
}

bool PointInRect(const RECT& r, int x, int y) {
  return x >= static_cast<int>(r.left) && x < static_cast<int>(r.right) &&
         y >= static_cast<int>(r.top) && y < static_cast<int>(r.bottom);
}

void AddRoundedRectPath(Gdiplus::GraphicsPath* path,
                        const Gdiplus::RectF& rect,
                        Gdiplus::REAL radius) {
  const Gdiplus::REAL max_radius =
      (std::min)(rect.Width, rect.Height) * 0.5f;
  const Gdiplus::REAL r = (std::max)(0.0f, (std::min)(radius, max_radius));
  const Gdiplus::REAL d = r * 2.0f;

  if (d <= 0.01f) {
    path->AddRectangle(rect);
    return;
  }

  path->AddArc(rect.X, rect.Y, d, d, 180.0f, 90.0f);
  path->AddArc(rect.X + rect.Width - d, rect.Y, d, d, 270.0f, 90.0f);
  path->AddArc(rect.X + rect.Width - d, rect.Y + rect.Height - d, d, d, 0.0f,
               90.0f);
  path->AddArc(rect.X, rect.Y + rect.Height - d, d, d, 90.0f, 90.0f);
  path->CloseFigure();
}

Gdiplus::Color BuildHighlightColor(uint32_t accent_argb, bool light_taskbar) {
  double ar = static_cast<double>((accent_argb >> 16) & 0xFFu);
  double ag = static_cast<double>((accent_argb >> 8) & 0xFFu);
  double ab = static_cast<double>(accent_argb & 0xFFu);
  const double lum = 0.299 * ar + 0.587 * ag + 0.114 * ab;

  if (!light_taskbar) {
    // Ensure dark album accents stay luminous and vivid on a dark taskbar.
    if (lum < 145.0) {
      const double lift = (145.0 - lum) / 145.0;
      ar = ar + (255.0 - ar) * lift * 0.72;
      ag = ag + (255.0 - ag) * lift * 0.72;
      ab = ab + (255.0 - ab) * lift * 0.72;
    }
    // Blend 42% vibrant accent with 58% crisp white.
    const uint8_t r = static_cast<uint8_t>(
        (std::clamp)(std::lround(255.0 * 0.58 + ar * 0.42), 0l, 255l));
    const uint8_t g = static_cast<uint8_t>(
        (std::clamp)(std::lround(255.0 * 0.58 + ag * 0.42), 0l, 255l));
    const uint8_t b = static_cast<uint8_t>(
        (std::clamp)(std::lround(255.0 * 0.58 + ab * 0.42), 0l, 255l));
    return Gdiplus::Color(255, r, g, b);
  }

  // On a light taskbar, ensure pastel/white accents remain readable deep ink.
  if (lum > 135.0) {
    const double factor = 135.0 / (std::max)(lum, 1.0);
    ar *= factor * 0.85;
    ag *= factor * 0.85;
    ab *= factor * 0.85;
  }
  const uint8_t r = static_cast<uint8_t>(
      (std::clamp)(std::lround(18.0 * 0.52 + ar * 0.48), 0l, 255l));
  const uint8_t g = static_cast<uint8_t>(
      (std::clamp)(std::lround(22.0 * 0.52 + ag * 0.48), 0l, 255l));
  const uint8_t b = static_cast<uint8_t>(
      (std::clamp)(std::lround(30.0 * 0.52 + ab * 0.48), 0l, 255l));
  return Gdiplus::Color(255, r, g, b);
}

void DrawCrispText(Gdiplus::Graphics* graphics,
                   const std::wstring& text,
                   const Gdiplus::Font& font,
                   const Gdiplus::RectF& rect,
                   const Gdiplus::StringFormat& format,
                   const Gdiplus::Color& color,
                   bool light_taskbar,
                   Gdiplus::REAL scale,
                   bool draw_shadow) {
  if (text.empty()) {
    return;
  }
  const int len = static_cast<int>(text.size());

  if (draw_shadow) {
    const Gdiplus::REAL dy = (std::max)(1.0f, 1.0f * scale);
    const Gdiplus::Color shadow_color =
        light_taskbar ? Gdiplus::Color(68, 255, 255, 255)
                      : Gdiplus::Color(115, 0, 0, 0);
    const Gdiplus::SolidBrush shadow_brush(shadow_color);
    const Gdiplus::RectF shadow_rect(rect.X, rect.Y + dy, rect.Width,
                                     rect.Height);
    graphics->DrawString(text.c_str(), len, &font, shadow_rect, &format,
                         &shadow_brush);
  }

  const Gdiplus::SolidBrush fg_brush(color);
  graphics->DrawString(text.c_str(), len, &font, rect, &format, &fg_brush);
}

void FillRoundedBar(Gdiplus::Graphics* graphics,
                    const Gdiplus::RectF& rect,
                    Gdiplus::REAL radius,
                    const Gdiplus::Brush& brush) {
  Gdiplus::GraphicsPath path;
  AddRoundedRectPath(&path, rect, radius);
  graphics->FillPath(&brush, &path);
}

void DrawTransportButton(Gdiplus::Graphics* graphics,
                         const RECT& rect,
                         int kind,  // 0 = prev, 1 = play, 2 = pause, 3 = next
                         bool hovered,
                         bool pressed,
                         bool light_taskbar,
                         Gdiplus::REAL scale) {
  const Gdiplus::RectF btn_rect(
      static_cast<Gdiplus::REAL>(rect.left),
      static_cast<Gdiplus::REAL>(rect.top),
      static_cast<Gdiplus::REAL>(rect.right - rect.left),
      static_cast<Gdiplus::REAL>(rect.bottom - rect.top));

  if (pressed || hovered) {
    Gdiplus::GraphicsPath bg_path;
    AddRoundedRectPath(&bg_path, btn_rect, 6.0f * scale);
    const Gdiplus::Color bg_color =
        light_taskbar
            ? (pressed ? Gdiplus::Color(52, 15, 23, 42)
                       : Gdiplus::Color(28, 15, 23, 42))
            : (pressed ? Gdiplus::Color(88, 255, 255, 255)
                       : Gdiplus::Color(48, 255, 255, 255));
    const Gdiplus::SolidBrush bg_brush(bg_color);
    graphics->FillPath(&bg_brush, &bg_path);
  }

  const Gdiplus::Color icon_color =
      light_taskbar
          ? (hovered || pressed ? Gdiplus::Color(255, 10, 14, 22)
                                : Gdiplus::Color(215, 28, 34, 44))
          : (hovered || pressed ? Gdiplus::Color(255, 255, 255, 255)
                                : Gdiplus::Color(218, 238, 242, 248));
  const Gdiplus::SolidBrush icon_brush(icon_color);

  const Gdiplus::REAL cx = btn_rect.X + btn_rect.Width * 0.5f;
  const Gdiplus::REAL cy = btn_rect.Y + btn_rect.Height * 0.5f;
  const Gdiplus::REAL u =
      (std::min)(btn_rect.Width, btn_rect.Height) * 0.24f;

  if (kind == 0) {
    // Previous: vertical bar on left + left-pointing triangle.
    const Gdiplus::REAL bar_w = (std::max)(1.5f, u * 0.30f);
    FillRoundedBar(graphics,
                   Gdiplus::RectF(cx - u * 0.92f, cy - u * 0.84f, bar_w,
                                  u * 1.68f),
                   bar_w * 0.4f, icon_brush);
    const Gdiplus::PointF pts[3] = {
        {cx - u * 0.50f, cy},
        {cx + u * 0.90f, cy - u * 0.84f},
        {cx + u * 0.90f, cy + u * 0.84f},
    };
    graphics->FillPolygon(&icon_brush, pts, 3);
  } else if (kind == 1) {
    // Play: optically centered right-pointing triangle.
    const Gdiplus::PointF pts[3] = {
        {cx - u * 0.64f, cy - u * 0.92f},
        {cx - u * 0.64f, cy + u * 0.92f},
        {cx + u * 0.96f, cy},
    };
    graphics->FillPolygon(&icon_brush, pts, 3);
  } else if (kind == 2) {
    // Pause: two crisp rounded vertical bars.
    const Gdiplus::REAL bar_w = (std::max)(1.8f, u * 0.42f);
    const Gdiplus::REAL bar_h = u * 1.72f;
    const Gdiplus::REAL bar_r = bar_w * 0.35f;
    FillRoundedBar(
        graphics,
        Gdiplus::RectF(cx - u * 0.68f, cy - bar_h * 0.5f, bar_w, bar_h), bar_r,
        icon_brush);
    FillRoundedBar(
        graphics,
        Gdiplus::RectF(cx + u * 0.26f, cy - bar_h * 0.5f, bar_w, bar_h), bar_r,
        icon_brush);
  } else {
    // Next: right-pointing triangle + vertical bar on right.
    const Gdiplus::PointF pts[3] = {
        {cx - u * 0.90f, cy - u * 0.84f},
        {cx - u * 0.90f, cy + u * 0.84f},
        {cx + u * 0.50f, cy},
    };
    graphics->FillPolygon(&icon_brush, pts, 3);
    const Gdiplus::REAL bar_w = (std::max)(1.5f, u * 0.30f);
    FillRoundedBar(graphics,
                   Gdiplus::RectF(cx + u * 0.92f - bar_w, cy - u * 0.84f, bar_w,
                                  u * 1.68f),
                   bar_w * 0.4f, icon_brush);
  }
}

}  // namespace

TaskbarLyricsWindow::TaskbarLyricsWindow() = default;

TaskbarLyricsWindow::~TaskbarLyricsWindow() {
  Destroy();
  if (gdiplus_initialized_) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
    gdiplus_initialized_ = false;
  }
}

void TaskbarLyricsWindow::SetActionCallback(ActionCallback callback) {
  on_action_callback_ = std::move(callback);
}

void TaskbarLyricsWindow::SetActivateMainCallback(
    ActivateMainCallback callback) {
  on_activate_main_callback_ = std::move(callback);
}

bool TaskbarLyricsWindow::EnsureGdiplusStarted() {
  if (gdiplus_initialized_) {
    return true;
  }
  Gdiplus::GdiplusStartupInput input;
  const Gdiplus::Status status =
      Gdiplus::GdiplusStartup(&gdiplus_token_, &input, nullptr);
  if (status != Gdiplus::Ok) {
    return false;
  }
  gdiplus_initialized_ = true;
  return true;
}

bool TaskbarLyricsWindow::EnsureCreated() {
  if (hwnd_ != nullptr) {
    return true;
  }
  if (!EnsureGdiplusStarted()) {
    return false;
  }

  HINSTANCE instance = GetModuleHandleW(nullptr);
  if (!class_registered_) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.style = CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS;
    wc.lpfnWndProc = TaskbarLyricsWindow::WndProc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kTaskbarLyricsWindowClass;
    if (RegisterClassExW(&wc) != 0 ||
        GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
      class_registered_ = true;
    } else {
      return false;
    }
  }

  if (taskbar_created_msg_ == 0) {
    taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");
  }

  DWORD ex_style =
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST;
  if (config_.locked) {
    ex_style |= WS_EX_TRANSPARENT;
  }

  hwnd_ = CreateWindowExW(ex_style, kTaskbarLyricsWindowClass,
                          kDefaultTaskbarPlaceholder, WS_POPUP, 0, 0, 340, 44,
                          nullptr, nullptr, instance, this);
  return hwnd_ != nullptr;
}

void TaskbarLyricsWindow::ApplyLockExStyle() {
  if (hwnd_ == nullptr) {
    return;
  }
  LONG_PTR ex_style = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  ex_style |= static_cast<LONG_PTR>(WS_EX_LAYERED | WS_EX_TOOLWINDOW |
                                    WS_EX_NOACTIVATE | WS_EX_TOPMOST);
  if (config_.locked) {
    ex_style |= static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  } else {
    ex_style &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  }
  SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex_style);
  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void TaskbarLyricsWindow::StartHealthTimer() {
  if (hwnd_ != nullptr && !timer_running_) {
    if (SetTimer(hwnd_, kHealthTimerId, kHealthTimerIntervalMs, nullptr) != 0) {
      timer_running_ = true;
    }
  }
}

void TaskbarLyricsWindow::StopHealthTimer() {
  if (hwnd_ != nullptr && timer_running_) {
    KillTimer(hwnd_, kHealthTimerId);
  }
  timer_running_ = false;
}

void TaskbarLyricsWindow::UpdateConfig(const Config& raw_config) {
  Config next = raw_config;
  next.position = NormalizePosition(next.position);
  next.width_dp = (std::clamp)(next.width_dp, 140, 800);
  next.offset_x_dp = (std::clamp)(next.offset_x_dp, -2000, 2000);
  next.font_size_dp = (std::clamp)(next.font_size_dp, 10, 24);
  if (next.accent_argb == 0u) {
    next.accent_argb = 0xFFFFFFFFu;
  }
  if (!std::isfinite(next.progress)) {
    next.progress = -1.0;
  }

  const bool was_visible = config_.visible;
  const bool lock_changed = (config_.locked != next.locked);
  const bool anchor_changed =
      (config_.position != next.position) ||
      (config_.width_dp != next.width_dp) ||
      (config_.offset_x_dp != next.offset_x_dp);
  const bool fullscreen_opt_changed =
      (config_.auto_hide_fullscreen != next.auto_hide_fullscreen);
  const bool prev_karaoke = (config_.progress >= 0.0 && config_.progress < 1.0);
  const bool next_karaoke = (next.progress >= 0.0 && next.progress < 1.0);
  const bool content_changed =
      (config_.line != next.line) || (config_.sub_line != next.sub_line) ||
      (config_.is_playing != next.is_playing) ||
      (config_.accent_argb != next.accent_argb) ||
      (config_.font_size_dp != next.font_size_dp) ||
      (config_.dual_line != next.dual_line) ||
      (prev_karaoke != next_karaoke) ||
      (next_karaoke && std::fabs(config_.progress - next.progress) >= 0.002);

  config_ = std::move(next);
  if (config_.locked) {
    is_hovered_ = false;
    tracking_mouse_ = false;
    hovered_zone_ = HitZone::kNone;
    pressed_zone_ = HitZone::kNone;
  }

  if (!config_.visible) {
    Hide();
    return;
  }

  if (!EnsureCreated()) {
    return;
  }

  if (lock_changed || !was_visible) {
    ApplyLockExStyle();
  }

  StartHealthTimer();

  if (!was_visible || fullscreen_opt_changed) {
    suppressed_by_fullscreen_ = QueryFullscreenSuppressed();
  }

  bool placement_visual_changed = false;
  const bool needs_placement = !was_visible || anchor_changed || !has_placed_rect_;
  if (needs_placement) {
    RefreshTaskbarPlacement(true, &placement_visual_changed);
  }

  if (suppressed_by_fullscreen_ || suppressed_by_taskbar_hidden_) {
    if (IsWindowVisible(hwnd_) != FALSE) {
      ShowWindow(hwnd_, SW_HIDE);
    }
    return;
  }

  if (!was_visible || lock_changed || anchor_changed || content_changed ||
      placement_visual_changed) {
    Render();
  }

  if (!was_visible || IsWindowVisible(hwnd_) == FALSE) {
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    HWND tray_hwnd = FindWindowW(L"Shell_TrayWnd", nullptr);
    EnsureAboveTaskbar(tray_hwnd);
  }
}

void TaskbarLyricsWindow::Hide() {
  config_.visible = false;
  suppressed_by_fullscreen_ = false;
  suppressed_by_taskbar_hidden_ = false;
  is_hovered_ = false;
  tracking_mouse_ = false;
  hovered_zone_ = HitZone::kNone;
  pressed_zone_ = HitZone::kNone;
  StopHealthTimer();
  if (hwnd_ != nullptr) {
    ShowWindow(hwnd_, SW_HIDE);
  }
}

void TaskbarLyricsWindow::Destroy() {
  config_.visible = false;
  suppressed_by_fullscreen_ = false;
  suppressed_by_taskbar_hidden_ = false;
  is_hovered_ = false;
  tracking_mouse_ = false;
  hovered_zone_ = HitZone::kNone;
  pressed_zone_ = HitZone::kNone;
  has_placed_rect_ = false;
  StopHealthTimer();
  if (hwnd_ != nullptr) {
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  if (class_registered_) {
    UnregisterClassW(kTaskbarLyricsWindowClass, GetModuleHandleW(nullptr));
    class_registered_ = false;
  }
}

bool TaskbarLyricsWindow::QueryFullscreenSuppressed() const {
  if (!config_.auto_hide_fullscreen) {
    return false;
  }
  QUERY_USER_NOTIFICATION_STATE state = QUNS_ACCEPTS_NOTIFICATIONS;
  if (FAILED(SHQueryUserNotificationState(&state))) {
    return false;
  }
  return state == QUNS_BUSY || state == QUNS_RUNNING_D3D_FULL_SCREEN ||
         state == QUNS_PRESENTATION_MODE;
}

bool TaskbarLyricsWindow::RefreshTaskbarPlacement(bool force_reposition,
                                                  bool* visual_changed) {
  if (visual_changed != nullptr) {
    *visual_changed = false;
  }
  if (hwnd_ == nullptr) {
    return false;
  }

  HWND tray_hwnd = FindWindowW(L"Shell_TrayWnd", nullptr);
  if (tray_hwnd == nullptr || IsWindow(tray_hwnd) == FALSE ||
      IsWindowVisible(tray_hwnd) == FALSE) {
    suppressed_by_taskbar_hidden_ = true;
    return false;
  }

  RECT tray_rect{};
  if (GetWindowRect(tray_hwnd, &tray_rect) == FALSE ||
      !IsRectValid(tray_rect)) {
    suppressed_by_taskbar_hidden_ = true;
    return false;
  }

  const UINT dpi = QueryWindowDpi(tray_hwnd);
  const double scale = static_cast<double>(dpi) / 96.0;

  const int tray_w = static_cast<int>(tray_rect.right - tray_rect.left);
  const int tray_h = static_cast<int>(tray_rect.bottom - tray_rect.top);
  const bool is_horizontal = (tray_w >= tray_h);

  // Detect auto-hidden taskbar slid off the monitor edge.
  HMONITOR monitor = MonitorFromWindow(tray_hwnd, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (GetMonitorInfoW(monitor, &mi) != FALSE) {
    RECT visible_tray{};
    if (IntersectRect(&visible_tray, &tray_rect, &mi.rcMonitor) == FALSE) {
      suppressed_by_taskbar_hidden_ = true;
      return false;
    }
    const int vis_w = static_cast<int>(visible_tray.right - visible_tray.left);
    const int vis_h = static_cast<int>(visible_tray.bottom - visible_tray.top);
    if ((is_horizontal && vis_h < ScaleInt(20, scale)) ||
        (!is_horizontal && vis_w < ScaleInt(24, scale))) {
      suppressed_by_taskbar_hidden_ = true;
      return false;
    }
  }

  suppressed_by_taskbar_hidden_ = false;

  const bool next_light_taskbar = QueryTaskbarLightTheme();
  const bool theme_changed = (next_light_taskbar != is_light_taskbar_);
  is_light_taskbar_ = next_light_taskbar;

  const bool dpi_changed = (dpi != last_dpi_);
  last_dpi_ = dpi;

  const bool is_centered_taskbar = QueryTaskbarCentered(tray_hwnd);

  // Inspect TrayNotifyWnd and MSTaskSwWClass / MSTaskListWClass child rects.
  RECT notify_rect{};
  bool has_notify = false;
  HWND notify_hwnd = FindWindowExW(tray_hwnd, nullptr, L"TrayNotifyWnd", nullptr);
  if (notify_hwnd != nullptr && GetWindowRect(notify_hwnd, &notify_rect) != FALSE &&
      IsRectValid(notify_rect) && notify_rect.left > tray_rect.left &&
      notify_rect.left < tray_rect.right) {
    has_notify = true;
  }

  RECT task_icons_rect{};
  bool has_task_icons = false;
  HWND rebar_hwnd = FindWindowExW(tray_hwnd, nullptr, L"ReBarWindow32", nullptr);
  HWND task_sw_hwnd =
      rebar_hwnd != nullptr
          ? FindWindowExW(rebar_hwnd, nullptr, L"MSTaskSwWClass", nullptr)
          : FindWindowExW(tray_hwnd, nullptr, L"MSTaskSwWClass", nullptr);
  HWND task_list_hwnd =
      task_sw_hwnd != nullptr
          ? FindWindowExW(task_sw_hwnd, nullptr, L"MSTaskListWClass", nullptr)
          : nullptr;
  HWND icons_probe = (task_list_hwnd != nullptr) ? task_list_hwnd : task_sw_hwnd;
  if (icons_probe != nullptr &&
      GetWindowRect(icons_probe, &task_icons_rect) != FALSE &&
      IsRectValid(task_icons_rect) && task_icons_rect.left >= tray_rect.left &&
      task_icons_rect.right <= tray_rect.right) {
    has_task_icons = true;
  }

  const int requested_w = ScaleInt(config_.width_dp, scale);
  const int offset_x = ScaleInt(config_.offset_x_dp, scale);

  int wnd_w = requested_w;
  int wnd_h = (std::min)(tray_h, (std::max)(ScaleInt(32, scale),
                                            tray_h - ScaleInt(4, scale)));
  int pos_x = static_cast<int>(tray_rect.left);
  int pos_y = static_cast<int>(tray_rect.top) + (tray_h - wnd_h) / 2;

  if (!is_horizontal) {
    // Graceful fallback if user has a vertical Win10 taskbar.
    wnd_w = (std::max)(ScaleInt(56, scale), tray_w - ScaleInt(4, scale));
    wnd_h = ScaleInt(44, scale);
    pos_x = static_cast<int>(tray_rect.left) + (tray_w - wnd_w) / 2;
    pos_y = static_cast<int>(tray_rect.bottom) - wnd_h - ScaleInt(12, scale);
  } else if (config_.position == "right") {
    const int default_right_edge =
        has_notify ? static_cast<int>(notify_rect.left) - ScaleInt(12, scale)
                   : static_cast<int>(tray_rect.right) - ScaleInt(220, scale);
    const int anchor_right = default_right_edge + offset_x;

    int max_w = static_cast<int>(std::floor(tray_w * 0.34));
    if (has_task_icons &&
        task_icons_rect.right > tray_rect.left + ScaleInt(120, scale) &&
        task_icons_rect.right < anchor_right - ScaleInt(100, scale)) {
      const int free_right_space =
          anchor_right - static_cast<int>(task_icons_rect.right) -
          ScaleInt(8, scale);
      if (free_right_space > ScaleInt(100, scale)) {
        max_w = (std::min)(max_w, free_right_space);
      }
    }
    const int max_in_tray =
        anchor_right - static_cast<int>(tray_rect.left) - ScaleInt(8, scale);
    if (max_in_tray > ScaleInt(80, scale)) {
      max_w = (std::min)(max_w, max_in_tray);
    }

    wnd_w = (std::min)(requested_w, (std::max)(ScaleInt(96, scale), max_w));
    pos_x = anchor_right - wnd_w;
    const int min_x = static_cast<int>(tray_rect.left) + ScaleInt(4, scale);
    const int max_x =
        (std::max)(min_x, static_cast<int>(tray_rect.right) - wnd_w -
                              ScaleInt(4, scale));
    pos_x = (std::clamp)(pos_x, min_x, max_x);
  } else if (config_.position == "center") {
    const int max_w = static_cast<int>(std::floor(tray_w * 0.45));
    wnd_w = (std::min)(requested_w, (std::max)(ScaleInt(100, scale), max_w));
    pos_x = static_cast<int>(tray_rect.left) + (tray_w - wnd_w) / 2 + offset_x;
    const int min_x = static_cast<int>(tray_rect.left) + ScaleInt(4, scale);
    const int max_x =
        (std::max)(min_x, static_cast<int>(tray_rect.right) - wnd_w -
                              ScaleInt(4, scale));
    pos_x = (std::clamp)(pos_x, min_x, max_x);
  } else {
    // "left" (DEFAULT): Win11 centered taskbar empty left zone.
    const int start_x =
        static_cast<int>(tray_rect.left) + ScaleInt(12, scale) + offset_x;
    const int left_32_edge =
        static_cast<int>(tray_rect.left) +
        static_cast<int>(std::floor(tray_w * 0.32));

    // Only treat child HWND left edge as centered icon boundary when it starts
    // genuinely inside the taskbar rather than spanning the full width.
    const bool measurable_centered_icons =
        has_task_icons && is_centered_taskbar &&
        task_icons_rect.left > tray_rect.left + ScaleInt(120, scale) &&
        task_icons_rect.left < tray_rect.right - ScaleInt(120, scale);

    int safe_left_edge = left_32_edge;
    if (measurable_centered_icons &&
        static_cast<int>(task_icons_rect.left) < safe_left_edge) {
      safe_left_edge = static_cast<int>(task_icons_rect.left);
    }
    if (has_notify && static_cast<int>(notify_rect.left) < safe_left_edge) {
      safe_left_edge = static_cast<int>(notify_rect.left);
    }

    const int gap = ScaleInt(8, scale);
    const int available_w = safe_left_edge - start_x - gap;
    const int fallback_w = (std::min)(requested_w, ScaleInt(320, scale));

    if (available_w >= ScaleInt(100, scale)) {
      wnd_w = (std::min)(requested_w, available_w);
    } else {
      const int remaining_tray =
          (has_notify ? static_cast<int>(notify_rect.left)
                      : static_cast<int>(tray_rect.right)) -
          start_x - gap;
      wnd_w = (std::min)(
          fallback_w,
          (std::max)(ScaleInt(96, scale),
                     (std::min)(remaining_tray,
                                static_cast<int>(std::floor(tray_w * 0.32)))));
    }

    pos_x = start_x;
    const int min_x = static_cast<int>(tray_rect.left) + ScaleInt(4, scale);
    const int max_x =
        (std::max)(min_x, static_cast<int>(tray_rect.right) - wnd_w -
                              ScaleInt(4, scale));
    pos_x = (std::clamp)(pos_x, min_x, max_x);
  }

  const RECT next_rect = {
      static_cast<LONG>(pos_x),
      static_cast<LONG>(pos_y),
      static_cast<LONG>(pos_x + wnd_w),
      static_cast<LONG>(pos_y + wnd_h),
  };

  const bool size_changed =
      !has_placed_rect_ ||
      ((next_rect.right - next_rect.left) !=
       (last_placed_rect_.right - last_placed_rect_.left)) ||
      ((next_rect.bottom - next_rect.top) !=
       (last_placed_rect_.bottom - last_placed_rect_.top));
  const bool rect_changed = !has_placed_rect_ || !RectsEqual(next_rect, last_placed_rect_);

  if (force_reposition || rect_changed) {
    last_placed_rect_ = next_rect;
    has_placed_rect_ = true;
    UpdateButtonRects(wnd_w, wnd_h, scale);
    SetWindowPos(hwnd_, HWND_TOPMOST, pos_x, pos_y, wnd_w, wnd_h,
                 SWP_NOACTIVATE);
  }

  if (visual_changed != nullptr) {
    *visual_changed = size_changed || theme_changed || dpi_changed;
  }
  return true;
}

void TaskbarLyricsWindow::EnsureAboveTaskbar(HWND tray_hwnd) {
  (void)tray_hwnd;
  if (hwnd_ == nullptr || IsWindowVisible(hwnd_) == FALSE) {
    return;
  }

  // Shell_TrayWnd is itself a topmost window and can be re-raised by Explorer
  // after taskbar interaction. Do not try to infer relative z-order with a
  // short GetWindow scan: repeatedly reasserting HWND_TOPMOST without moving,
  // activating, or resizing is the reliable way to keep this layered lyric
  // window in the topmost band.
  LONG_PTR ex_style = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  if ((ex_style & WS_EX_TOPMOST) == 0) {
    ex_style |= static_cast<LONG_PTR>(WS_EX_LAYERED | WS_EX_TOOLWINDOW |
                                     WS_EX_NOACTIVATE | WS_EX_TOPMOST);
    if (config_.locked) {
      ex_style |= static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
    }
    SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex_style);
  }

  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                   SWP_NOOWNERZORDER);
}

void TaskbarLyricsWindow::OnHealthTimer() {
  if (!config_.visible || hwnd_ == nullptr) {
    StopHealthTimer();
    return;
  }

  const bool next_fs_suppressed = QueryFullscreenSuppressed();
  const bool fs_changed = (next_fs_suppressed != suppressed_by_fullscreen_);
  suppressed_by_fullscreen_ = next_fs_suppressed;

  const bool was_tb_hidden = suppressed_by_taskbar_hidden_;
  bool visual_changed = false;
  RefreshTaskbarPlacement(false, &visual_changed);

  if (suppressed_by_fullscreen_ || suppressed_by_taskbar_hidden_) {
    if (IsWindowVisible(hwnd_) != FALSE) {
      is_hovered_ = false;
      tracking_mouse_ = false;
      hovered_zone_ = HitZone::kNone;
      pressed_zone_ = HitZone::kNone;
      ShowWindow(hwnd_, SW_HIDE);
    }
    return;
  }

  const bool restored =
      fs_changed || was_tb_hidden || (IsWindowVisible(hwnd_) == FALSE);
  if (visual_changed || restored) {
    Render();
  }
  if (restored) {
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  }

  HWND tray_hwnd = FindWindowW(L"Shell_TrayWnd", nullptr);
  EnsureAboveTaskbar(tray_hwnd);
}

void TaskbarLyricsWindow::UpdateButtonRects(int width,
                                            int height,
                                            double scale) {
  const int btn_size = (std::max)(
      18, (std::min)(ScaleInt(24, scale), height - ScaleInt(8, scale)));
  const int gap = (std::max)(2, ScaleInt(3, scale));
  const int right_pad = (std::max)(4, ScaleInt(6, scale));
  const int btn_top = (height - btn_size) / 2;

  btn_next_rect_ = {
      static_cast<LONG>(width - right_pad - btn_size),
      static_cast<LONG>(btn_top),
      static_cast<LONG>(width - right_pad),
      static_cast<LONG>(btn_top + btn_size),
  };
  btn_play_rect_ = {
      static_cast<LONG>(btn_next_rect_.left - gap - btn_size),
      static_cast<LONG>(btn_top),
      static_cast<LONG>(btn_next_rect_.left - gap),
      static_cast<LONG>(btn_top + btn_size),
  };
  btn_prev_rect_ = {
      static_cast<LONG>(btn_play_rect_.left - gap - btn_size),
      static_cast<LONG>(btn_top),
      static_cast<LONG>(btn_play_rect_.left - gap),
      static_cast<LONG>(btn_top + btn_size),
  };
}

TaskbarLyricsWindow::HitZone TaskbarLyricsWindow::HitTest(int client_x,
                                                          int client_y) const {
  if (config_.locked || hwnd_ == nullptr) {
    return HitZone::kNone;
  }
  RECT client{};
  if (GetClientRect(hwnd_, &client) == FALSE ||
      !PointInRect(client, client_x, client_y)) {
    return HitZone::kNone;
  }
  if (is_hovered_) {
    if (PointInRect(btn_prev_rect_, client_x, client_y)) {
      return HitZone::kPrev;
    }
    if (PointInRect(btn_play_rect_, client_x, client_y)) {
      return HitZone::kPlayPause;
    }
    if (PointInRect(btn_next_rect_, client_x, client_y)) {
      return HitZone::kNext;
    }
  }
  return HitZone::kText;
}

void TaskbarLyricsWindow::DispatchAction(HitZone zone) {
  switch (zone) {
    case HitZone::kPrev:
      if (on_action_callback_) {
        on_action_callback_("prev");
      }
      break;
    case HitZone::kPlayPause:
      if (on_action_callback_) {
        on_action_callback_("togglePlay");
      }
      break;
    case HitZone::kNext:
      if (on_action_callback_) {
        on_action_callback_("next");
      }
      break;
    case HitZone::kText:
      if (on_activate_main_callback_) {
        on_activate_main_callback_();
      }
      break;
    case HitZone::kNone:
    default:
      break;
  }
}

void TaskbarLyricsWindow::Render() {
  if (hwnd_ == nullptr || !gdiplus_initialized_) {
    return;
  }

  RECT rc{};
  if (GetWindowRect(hwnd_, &rc) == FALSE) {
    return;
  }
  const int width = static_cast<int>(rc.right - rc.left);
  const int height = static_cast<int>(rc.bottom - rc.top);
  if (width <= 0 || height <= 0) {
    return;
  }

  HDC screen_dc = GetDC(nullptr);
  if (screen_dc == nullptr) {
    return;
  }
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  if (mem_dc == nullptr) {
    ReleaseDC(nullptr, screen_dc);
    return;
  }

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width;
  bmi.bmiHeader.biHeight = -height;  // Top-down DIB matches GDI+ scanlines.
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* dib_bits = nullptr;
  HBITMAP dib_bitmap =
      CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &dib_bits, nullptr, 0);
  if (dib_bitmap == nullptr || dib_bits == nullptr) {
    if (dib_bitmap != nullptr) {
      DeleteObject(dib_bitmap);
    }
    DeleteDC(mem_dc);
    ReleaseDC(nullptr, screen_dc);
    return;
  }

  const size_t pixel_bytes =
      static_cast<size_t>(width) * static_cast<size_t>(height) * 4u;
  std::memset(dib_bits, 0, pixel_bytes);

  const UINT dpi = QueryWindowDpi(hwnd_);
  const double scale_d = static_cast<double>(dpi) / 96.0;
  const Gdiplus::REAL scale = static_cast<Gdiplus::REAL>(scale_d);
  UpdateButtonRects(width, height, scale_d);

  {
    Gdiplus::Bitmap bitmap(width, height, width * 4, PixelFormat32bppPARGB,
                           static_cast<BYTE*>(dib_bits));
    Gdiplus::Graphics graphics(&bitmap);
    graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    graphics.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    graphics.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
    graphics.SetCompositingMode(Gdiplus::CompositingModeSourceOver);
    graphics.SetCompositingQuality(Gdiplus::CompositingQualityHighQuality);

    const Gdiplus::REAL w = static_cast<Gdiplus::REAL>(width);
    const Gdiplus::REAL h = static_cast<Gdiplus::REAL>(height);
    const bool show_hover_ui = is_hovered_ && !config_.locked;

    const Gdiplus::REAL pill_inset_x = 1.0f * scale;
    const Gdiplus::REAL pill_inset_y = 1.5f * scale;
    const Gdiplus::RectF pill_rect(pill_inset_x, pill_inset_y,
                                   (std::max)(1.0f, w - pill_inset_x * 2.0f),
                                   (std::max)(1.0f, h - pill_inset_y * 2.0f));
    const Gdiplus::REAL pill_radius = 10.0f * scale;

    if (show_hover_ui) {
      // Sleek frosted glass pill behind lyrics + mini transport controls.
      Gdiplus::GraphicsPath pill_path;
      AddRoundedRectPath(&pill_path, pill_rect, pill_radius);

      const Gdiplus::Color pill_fill =
          is_light_taskbar_ ? Gdiplus::Color(216, 248, 250, 253)
                            : Gdiplus::Color(186, 26, 30, 40);
      const Gdiplus::SolidBrush fill_brush(pill_fill);
      graphics.FillPath(&fill_brush, &pill_path);

      const Gdiplus::Color pill_border =
          is_light_taskbar_ ? Gdiplus::Color(44, 15, 23, 42)
                            : Gdiplus::Color(64, 255, 255, 255);
      const Gdiplus::Pen border_pen(pill_border,
                                    (std::max)(1.0f, 1.0f * scale));
      graphics.DrawPath(&border_pen, &pill_path);
    } else if (!config_.locked) {
      // Imperceptible alpha=1 hit-target fill so UpdateLayeredWindow delivers
      // continuous hover events across glyph gaps without mouse-leave flicker.
      Gdiplus::GraphicsPath hit_path;
      AddRoundedRectPath(&hit_path, pill_rect, pill_radius);
      const Gdiplus::SolidBrush hit_brush(Gdiplus::Color(1, 0, 0, 0));
      graphics.FillPath(&hit_brush, &hit_path);
    }

    // Choose crisp CJK + Latin Windows UI font.
    Gdiplus::FontFamily primary_family(L"Microsoft YaHei UI");
    Gdiplus::FontFamily fallback_family(L"Segoe UI");
    const Gdiplus::FontFamily* active_family =
        primary_family.IsAvailable()
            ? &primary_family
            : (fallback_family.IsAvailable()
                   ? &fallback_family
                   : Gdiplus::FontFamily::GenericSansSerif());

    std::wstring primary_text = config_.line;
    std::wstring secondary_text = config_.sub_line;
    if (primary_text.empty() && !secondary_text.empty()) {
      primary_text = secondary_text;
      secondary_text.clear();
    } else if (primary_text.empty()) {
      primary_text = kDefaultTaskbarPlaceholder;
    }

    const Gdiplus::REAL pad_left = 10.0f * scale;
    const Gdiplus::REAL pad_right =
        show_hover_ui
            ? (w - static_cast<Gdiplus::REAL>(btn_prev_rect_.left) +
               6.0f * scale)
            : 10.0f * scale;
    const Gdiplus::REAL avail_w =
        (std::max)(24.0f, w - pad_left - pad_right);

    const bool show_dual = config_.dual_line && !secondary_text.empty();
    const Gdiplus::REAL base_font_px =
        static_cast<Gdiplus::REAL>(config_.font_size_dp) * scale;

    const Gdiplus::REAL main_font_px =
        show_dual ? (std::min)(base_font_px, h * 0.44f)
                  : (std::min)(base_font_px + 1.5f * scale, h * 0.56f);
    const Gdiplus::REAL sub_font_px =
        (std::max)(9.5f * scale,
                   (std::min)(base_font_px - 3.0f * scale, h * 0.30f));

    const Gdiplus::Font main_font(active_family, main_font_px,
                                  Gdiplus::FontStyleBold, Gdiplus::UnitPixel);

    // GenericTypographic eliminates phantom side padding so karaoke clip
    // progress aligns tightly with active glyphs.
    const Gdiplus::StringFormat* generic_typo =
        Gdiplus::StringFormat::GenericTypographic();
    Gdiplus::StringFormat typo_fmt(generic_typo);
    typo_fmt.SetAlignment(Gdiplus::StringAlignmentNear);
    typo_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    typo_fmt.SetTrimming(Gdiplus::StringTrimmingNone);
    typo_fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                            Gdiplus::StringFormatFlagsMeasureTrailingSpaces);

    Gdiplus::StringFormat ellipsis_fmt(generic_typo);
    ellipsis_fmt.SetAlignment(Gdiplus::StringAlignmentNear);
    ellipsis_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    ellipsis_fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    ellipsis_fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    const Gdiplus::RectF primary_vp =
        show_dual
            ? Gdiplus::RectF(pad_left, h * 0.06f, avail_w, h * 0.50f)
            : Gdiplus::RectF(pad_left, 0.0f, avail_w, h);

    const Gdiplus::Color base_color =
        is_light_taskbar_ ? Gdiplus::Color(135, 24, 28, 36)
                          : Gdiplus::Color(156, 238, 242, 248);
    const Gdiplus::Color highlight_color =
        BuildHighlightColor(config_.accent_argb, is_light_taskbar_);
    const Gdiplus::Color secondary_color =
        is_light_taskbar_ ? Gdiplus::Color(168, 42, 48, 58)
                          : Gdiplus::Color(178, 224, 232, 242);

    const bool has_karaoke_progress =
        (config_.progress >= 0.0 && config_.progress < 1.0);
    const bool full_highlight = !has_karaoke_progress;
    const Gdiplus::REAL clamped_progress =
        has_karaoke_progress
            ? static_cast<Gdiplus::REAL>(
                  (std::clamp)(config_.progress, 0.0, 1.0))
            : 1.0f;
    const Gdiplus::REAL marquee_t =
        (std::clamp)((clamped_progress - 0.12f) / 0.76f, 0.0f, 1.0f);

    // Measure primary line width for alignment, karaoke clipping, and marquee.
    Gdiplus::RectF measured_main{};
    const Gdiplus::RectF measure_box(0.0f, 0.0f, 16000.0f, primary_vp.Height);
    graphics.MeasureString(primary_text.c_str(),
                           static_cast<int>(primary_text.size()), &main_font,
                           measure_box, &typo_fmt, &measured_main);
    const Gdiplus::REAL main_text_w = measured_main.Width;

    {
      const Gdiplus::GraphicsState vp_state = graphics.Save();
      graphics.SetClip(primary_vp, Gdiplus::CombineModeIntersect);

      const bool overflows = (main_text_w > primary_vp.Width + 0.5f);
      const bool use_marquee = overflows && has_karaoke_progress;

      Gdiplus::REAL draw_x = primary_vp.X;
      if (use_marquee) {
        draw_x = primary_vp.X - (main_text_w - primary_vp.Width) * marquee_t;
      } else if (!overflows) {
        if (config_.position == "center") {
          draw_x = primary_vp.X + (primary_vp.Width - main_text_w) * 0.5f;
        } else if (config_.position == "right") {
          draw_x = primary_vp.X + (primary_vp.Width - main_text_w);
        }
      }

      const Gdiplus::RectF draw_rect =
          (overflows && !use_marquee)
              ? primary_vp
              : Gdiplus::RectF(draw_x, primary_vp.Y,
                               main_text_w + 12.0f * scale, primary_vp.Height);
      const Gdiplus::StringFormat& active_fmt =
          (overflows && !use_marquee) ? ellipsis_fmt : typo_fmt;

      if (full_highlight) {
        DrawCrispText(&graphics, primary_text, main_font, draw_rect, active_fmt,
                      highlight_color, is_light_taskbar_, scale, true);
      } else {
        // Draw base translucent lyric line first.
        DrawCrispText(&graphics, primary_text, main_font, draw_rect, active_fmt,
                      base_color, is_light_taskbar_, scale, true);

        // Clip 0 .. (draw_x + main_text_w * progress) and overdraw highlight.
        const Gdiplus::REAL clip_end = draw_x + main_text_w * clamped_progress;
        const Gdiplus::REAL clip_w = clip_end - primary_vp.X;
        if (clip_w > 0.5f) {
          const Gdiplus::GraphicsState hl_state = graphics.Save();
          const Gdiplus::RectF hl_clip(
              primary_vp.X, primary_vp.Y,
              (std::min)(clip_w, primary_vp.Width), primary_vp.Height);
          graphics.SetClip(hl_clip, Gdiplus::CombineModeIntersect);
          DrawCrispText(&graphics, primary_text, main_font, draw_rect,
                        active_fmt, highlight_color, is_light_taskbar_, scale,
                        false);
          graphics.Restore(hl_state);
        }
      }

      graphics.Restore(vp_state);
    }

    if (show_dual) {
      const Gdiplus::Font sub_font(active_family, sub_font_px,
                                   Gdiplus::FontStyleRegular,
                                   Gdiplus::UnitPixel);
      const Gdiplus::RectF sub_vp(pad_left, h * 0.54f, avail_w, h * 0.40f);

      Gdiplus::RectF measured_sub{};
      const Gdiplus::RectF sub_measure_box(0.0f, 0.0f, 16000.0f, sub_vp.Height);
      graphics.MeasureString(secondary_text.c_str(),
                             static_cast<int>(secondary_text.size()), &sub_font,
                             sub_measure_box, &typo_fmt, &measured_sub);
      const Gdiplus::REAL sub_text_w = measured_sub.Width;

      const Gdiplus::GraphicsState sub_state = graphics.Save();
      graphics.SetClip(sub_vp, Gdiplus::CombineModeIntersect);

      const bool sub_overflows = (sub_text_w > sub_vp.Width + 0.5f);
      const bool sub_marquee = sub_overflows && has_karaoke_progress;
      Gdiplus::REAL sub_x = sub_vp.X;
      if (sub_marquee) {
        sub_x = sub_vp.X - (sub_text_w - sub_vp.Width) * marquee_t;
      } else if (!sub_overflows) {
        if (config_.position == "center") {
          sub_x = sub_vp.X + (sub_vp.Width - sub_text_w) * 0.5f;
        } else if (config_.position == "right") {
          sub_x = sub_vp.X + (sub_vp.Width - sub_text_w);
        }
      }

      const Gdiplus::RectF sub_draw_rect =
          (sub_overflows && !sub_marquee)
              ? sub_vp
              : Gdiplus::RectF(sub_x, sub_vp.Y, sub_text_w + 10.0f * scale,
                               sub_vp.Height);
      const Gdiplus::StringFormat& sub_fmt =
          (sub_overflows && !sub_marquee) ? ellipsis_fmt : typo_fmt;

      DrawCrispText(&graphics, secondary_text, sub_font, sub_draw_rect, sub_fmt,
                    secondary_color, is_light_taskbar_, scale, true);

      graphics.Restore(sub_state);
    }

    if (show_hover_ui) {
      DrawTransportButton(&graphics, btn_prev_rect_, 0,
                          hovered_zone_ == HitZone::kPrev,
                          pressed_zone_ == HitZone::kPrev, is_light_taskbar_,
                          scale);
      DrawTransportButton(&graphics, btn_play_rect_,
                          config_.is_playing ? 2 : 1,
                          hovered_zone_ == HitZone::kPlayPause,
                          pressed_zone_ == HitZone::kPlayPause,
                          is_light_taskbar_, scale);
      DrawTransportButton(&graphics, btn_next_rect_, 3,
                          hovered_zone_ == HitZone::kNext,
                          pressed_zone_ == HitZone::kNext, is_light_taskbar_,
                          scale);
    }
  }

  HGDIOBJ old_bitmap = SelectObject(mem_dc, dib_bitmap);
  POINT src_pt = {0, 0};
  SIZE wnd_size = {width, height};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.BlendFlags = 0;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;

  UpdateLayeredWindow(hwnd_, screen_dc, nullptr, &wnd_size, mem_dc, &src_pt, 0,
                      &blend, ULW_ALPHA);

  SelectObject(mem_dc, old_bitmap);
  DeleteObject(dib_bitmap);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
}

// static
LRESULT CALLBACK TaskbarLyricsWindow::WndProc(HWND hwnd,
                                              UINT message,
                                              WPARAM wparam,
                                              LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    auto* self = static_cast<TaskbarLyricsWindow*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    if (self != nullptr) {
      self->hwnd_ = hwnd;
    }
    return TRUE;
  }

  auto* self = reinterpret_cast<TaskbarLyricsWindow*>(
      GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self != nullptr) {
    return self->HandleMessage(hwnd, message, wparam, lparam);
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

LRESULT TaskbarLyricsWindow::HandleMessage(HWND hwnd,
                                           UINT message,
                                           WPARAM wparam,
                                           LPARAM lparam) noexcept {
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    if (config_.visible) {
      bool visual_changed = false;
      RefreshTaskbarPlacement(true, &visual_changed);
      if (!suppressed_by_fullscreen_ && !suppressed_by_taskbar_hidden_) {
        Render();
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        HWND tray_hwnd = FindWindowW(L"Shell_TrayWnd", nullptr);
        EnsureAboveTaskbar(tray_hwnd);
      }
    }
    return 0;
  }

  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case WM_TIMER:
      if (wparam == kHealthTimerId) {
        OnHealthTimer();
        return 0;
      }
      break;

    case WM_SETCURSOR: {
      if (!config_.locked && LOWORD(lparam) == HTCLIENT) {
        POINT pt{};
        if (GetCursorPos(&pt) != FALSE && ScreenToClient(hwnd, &pt) != FALSE) {
          const HitZone zone = HitTest(static_cast<int>(pt.x),
                                       static_cast<int>(pt.y));
          if (zone != HitZone::kNone) {
            SetCursor(LoadCursorW(nullptr, IDC_HAND));
            return TRUE;
          }
        }
      }
      break;
    }

    case WM_MOUSEMOVE: {
      if (!config_.locked) {
        if (!tracking_mouse_) {
          TRACKMOUSEEVENT tme{};
          tme.cbSize = sizeof(TRACKMOUSEEVENT);
          tme.dwFlags = TME_LEAVE;
          tme.hwndTrack = hwnd;
          if (TrackMouseEvent(&tme) != FALSE) {
            tracking_mouse_ = true;
          }
        }
        const bool was_hovered = is_hovered_;
        is_hovered_ = true;
        const HitZone zone = HitTest(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
        if (!was_hovered || zone != hovered_zone_) {
          hovered_zone_ = zone;
          Render();
        }
      }
      return 0;
    }

    case WM_MOUSELEAVE: {
      tracking_mouse_ = false;
      const bool had_state =
          is_hovered_ || hovered_zone_ != HitZone::kNone ||
          pressed_zone_ != HitZone::kNone;
      is_hovered_ = false;
      hovered_zone_ = HitZone::kNone;
      pressed_zone_ = HitZone::kNone;
      if (had_state && config_.visible && IsWindowVisible(hwnd) != FALSE) {
        Render();
      }
      return 0;
    }

    case WM_LBUTTONDOWN:
    case WM_LBUTTONDBLCLK: {
      if (config_.locked) {
        return 0;
      }
      is_hovered_ = true;
      const HitZone zone = HitTest(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
      if (message == WM_LBUTTONDBLCLK && zone == HitZone::kText) {
        DispatchAction(HitZone::kText);
        return 0;
      }
      pressed_zone_ = zone;
      hovered_zone_ = zone;
      SetCapture(hwnd);
      Render();
      return 0;
    }

    case WM_LBUTTONUP: {
      if (config_.locked) {
        return 0;
      }
      if (GetCapture() == hwnd) {
        ReleaseCapture();
      }
      const HitZone release_zone =
          HitTest(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
      const HitZone action_zone =
          (release_zone == pressed_zone_) ? release_zone : HitZone::kNone;
      pressed_zone_ = HitZone::kNone;
      hovered_zone_ = release_zone;
      Render();
      if (action_zone != HitZone::kNone) {
        DispatchAction(action_zone);
      }
      return 0;
    }

    case WM_CAPTURECHANGED: {
      if (pressed_zone_ != HitZone::kNone) {
        pressed_zone_ = HitZone::kNone;
        if (config_.visible && IsWindowVisible(hwnd) != FALSE) {
          Render();
        }
      }
      return 0;
    }

    case WM_RBUTTONDOWN:
    case WM_RBUTTONUP:
    case WM_CONTEXTMENU:
      return 0;

    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
    case WM_SETTINGCHANGE: {
      if (config_.visible) {
        bool visual_changed = false;
        RefreshTaskbarPlacement(true, &visual_changed);
        if (!suppressed_by_fullscreen_ && !suppressed_by_taskbar_hidden_) {
          Render();
          HWND tray_hwnd = FindWindowW(L"Shell_TrayWnd", nullptr);
          EnsureAboveTaskbar(tray_hwnd);
        }
      }
      return 0;
    }

    case WM_DESTROY:
      StopHealthTimer();
      hwnd_ = nullptr;
      is_hovered_ = false;
      tracking_mouse_ = false;
      hovered_zone_ = HitZone::kNone;
      pressed_zone_ = HitZone::kNone;
      has_placed_rect_ = false;
      return 0;
  }

  return DefWindowProcW(hwnd, message, wparam, lparam);
}
