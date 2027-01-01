#include "win32_window.h"

#include <windows.h>
#include <windowsx.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cwchar>

#include "resource.h"

namespace {

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

constexpr DWORD kDwmCornerDoNotRound = 1;
constexpr DWORD kDwmCornerRound = 2;

// Windows 11 22H2+ DWM system backdrop constants (dwmapi.h enum values).
constexpr DWORD kDwmwaSystemBackdropType = 38;  // DWMWA_SYSTEMBACKDROP_TYPE
constexpr DWORD kDwmsbtNone = 1;                // DWMSBT_NONE
constexpr DWORD kDwmsbtMainWindow = 2;          // DWMSBT_MAINWINDOW (Mica)
constexpr DWORD kDwmsbtTransientWindow = 3;     // DWMSBT_TRANSIENTWINDOW (Acrylic)
constexpr DWORD kDwmsbtTabbedWindow = 4;        // DWMSBT_TABBEDWINDOW (Mica Alt)

// Windows 10 SetWindowCompositionAttribute fallback definitions.
constexpr DWORD kWcaAccentPolicy = 19;
constexpr int kAccentDisabled = 0;
constexpr int kAccentEnableAcrylicBlurBehind = 4;
constexpr DWORD kAccentFlagAllowGradientColor = 2;

struct AccentPolicy {
  int accent_state;
  DWORD accent_flags;
  DWORD gradient_color;  // 0xAABBGGRR
  int animation_id;
};

struct WindowCompositionAttribData {
  DWORD attrib;
  PVOID data;
  SIZE_T size_of_data;
};

using SetWindowCompositionAttributeFn =
    BOOL(WINAPI*)(HWND, WindowCompositionAttribData*);

std::string NormalizeBackdropMode(const std::string& mode) {
  std::string lower;
  lower.reserve(mode.size());
  for (unsigned char ch : mode) {
    lower.push_back(static_cast<char>(std::tolower(ch)));
  }
  if (lower == "acrylic" || lower == "mica" || lower == "album" ||
      lower == "solid") {
    return lower;
  }
  return "album";
}

bool ApplyWin10CompositionAccent(HWND hwnd,
                                 bool enable,
                                 bool is_dark,
                                 bool is_mica) {
  if (hwnd == nullptr) {
    return false;
  }
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32 == nullptr) {
    return false;
  }
  auto set_wca = reinterpret_cast<SetWindowCompositionAttributeFn>(
      GetProcAddress(user32, "SetWindowCompositionAttribute"));
  if (set_wca == nullptr) {
    return false;
  }

  AccentPolicy policy{};
  if (enable) {
    policy.accent_state = kAccentEnableAcrylicBlurBehind;
    policy.accent_flags = kAccentFlagAllowGradientColor;
    // Format: 0xAABBGGRR. Non-zero alpha is required on Win10 for acrylic.
    if (is_dark) {
      policy.gradient_color = is_mica ? 0xB8201A16u : 0x8C1C1614u;
    } else {
      policy.gradient_color = is_mica ? 0xB8F8F4F2u : 0x99FAF6F4u;
    }
  } else {
    policy.accent_state = kAccentDisabled;
    policy.accent_flags = 0;
    policy.gradient_color = 0;
  }
  policy.animation_id = 0;

  WindowCompositionAttribData data{};
  data.attrib = kWcaAccentPolicy;
  data.data = &policy;
  data.size_of_data = sizeof(policy);
  return set_wca(hwnd, &data) != FALSE;
}

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr const wchar_t kDefaultTrayTooltip[] = L"\u5F25\u97F3 \u00B7 MELUNE";

constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] =
    L"AppsUseLightTheme";

constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kChildSubclassId = 1001;

constexpr UINT kTrayCmdShowWindow = 40001;
constexpr UINT kTrayCmdTogglePlay = 40002;
constexpr UINT kTrayCmdPrev = 40003;
constexpr UINT kTrayCmdNext = 40004;
constexpr UINT kTrayCmdToggleLyrics = 40005;
constexpr UINT kTrayCmdQuit = 40006;

static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

int Scale(int source, double scale_factor) {
  return static_cast<int>(std::lround(source * scale_factor));
}

void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryW(L"User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

void CopyWideStringTruncated(wchar_t* dest,
                             size_t dest_count,
                             const std::wstring& source) {
  if (dest == nullptr || dest_count == 0) {
    return;
  }
  const size_t copy_len = (std::min)(source.size(), dest_count - 1);
  if (copy_len > 0) {
    std::wmemcpy(dest, source.c_str(), copy_len);
  }
  dest[copy_len] = L'\0';
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  const wchar_t* GetWindowClass();
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;
  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASSW window_class{};
    window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandleW(nullptr);
    window_class.hIcon =
        LoadIconW(window_class.hInstance, MAKEINTRESOURCEW(IDI_APP_ICON));
    window_class.hbrBackground = nullptr;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClassW(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClassW(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() : tray_tooltip_(kDefaultTrayTooltip) {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale_factor = static_cast<double>(dpi) / 96.0;

  HWND window = CreateWindowW(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      Scale(static_cast<int>(origin.x), scale_factor),
      Scale(static_cast<int>(origin.y), scale_factor),
      Scale(static_cast<int>(size.width), scale_factor),
      Scale(static_cast<int>(size.height), scale_factor), nullptr, nullptr,
      GetModuleHandleW(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL) != FALSE;
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* window_struct = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto* that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProcW(window, message, wparam, lparam);
}

// static
LRESULT CALLBACK Win32Window::ChildContentSubclassProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam,
    UINT_PTR subclass_id,
    DWORD_PTR ref_data) noexcept {
  if (message == WM_NCHITTEST) {
    auto* self = reinterpret_cast<Win32Window*>(ref_data);
    if (self != nullptr) {
      const LRESULT border_hit = self->HitTestResizeBorder(
          GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
      if (border_hit != HTCLIENT) {
        return HTTRANSPARENT;
      }
    }
  } else if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(hwnd, ChildContentSubclassProc, subclass_id);
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

LRESULT Win32Window::HitTestResizeBorder(int screen_x,
                                         int screen_y) const noexcept {
  if (window_handle_ == nullptr || is_fullscreen_ ||
      IsZoomed(window_handle_) != FALSE) {
    return HTCLIENT;
  }

  RECT rc{};
  if (!GetWindowRect(window_handle_, &rc)) {
    return HTCLIENT;
  }

  const UINT dpi = FlutterDesktopGetDpiForHWND(window_handle_);
  const double scale = static_cast<double>(dpi) / 96.0;
  const int border = (std::max)(6, Scale(6, scale));
  const int corner = (std::max)(10, Scale(10, scale));

  const int left = static_cast<int>(rc.left);
  const int top = static_cast<int>(rc.top);
  const int right = static_cast<int>(rc.right);
  const int bottom = static_cast<int>(rc.bottom);

  const bool on_left = (screen_x >= left && screen_x < left + border);
  const bool on_right = (screen_x < right && screen_x >= right - border);
  const bool on_top = (screen_y >= top && screen_y < top + border);
  const bool on_bottom = (screen_y < bottom && screen_y >= bottom - border);

  const bool near_left = (screen_x >= left && screen_x < left + corner);
  const bool near_right = (screen_x < right && screen_x >= right - corner);
  const bool near_top = (screen_y >= top && screen_y < top + corner);
  const bool near_bottom = (screen_y < bottom && screen_y >= bottom - corner);

  if ((on_top && near_left) || (on_left && near_top)) {
    return HTTOPLEFT;
  }
  if ((on_top && near_right) || (on_right && near_top)) {
    return HTTOPRIGHT;
  }
  if ((on_bottom && near_left) || (on_left && near_bottom)) {
    return HTBOTTOMLEFT;
  }
  if ((on_bottom && near_right) || (on_right && near_bottom)) {
    return HTBOTTOMRIGHT;
  }
  if (on_left) {
    return HTLEFT;
  }
  if (on_right) {
    return HTRIGHT;
  }
  if (on_top) {
    return HTTOP;
  }
  if (on_bottom) {
    return HTBOTTOM;
  }
  return HTCLIENT;
}

LRESULT Win32Window::MessageHandler(HWND hwnd,
                                    UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_icon_added_ = false;
    CreateTrayIcon();
    return 0;
  }

  switch (message) {
    case WM_NCCALCSIZE: {
      if (wparam != 0) {
        auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
        if (IsZoomed(hwnd) != FALSE && !is_fullscreen_) {
          const LONG frame_x = static_cast<LONG>(
              GetSystemMetrics(SM_CXFRAME) +
              GetSystemMetrics(SM_CXPADDEDBORDER));
          const LONG frame_y = static_cast<LONG>(
              GetSystemMetrics(SM_CYFRAME) +
              GetSystemMetrics(SM_CXPADDEDBORDER));
          params->rgrc[0].left += frame_x;
          params->rgrc[0].top += frame_y;
          params->rgrc[0].right -= frame_x;
          params->rgrc[0].bottom -= frame_y;
        }
        return 0;
      }
      break;
    }

    case WM_NCHITTEST:
      return HitTestResizeBorder(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));

    case WM_DWMCOMPOSITIONCHANGED:
      ApplyFramelessFrame(hwnd, !is_fullscreen_, native_backdrop_active_);
      if (backdrop_mode_ == "acrylic" || backdrop_mode_ == "mica") {
        ApplyBackdropModeInternal(backdrop_mode_);
      }
      return 0;

    case WM_CLOSE: {
      if (ShouldHideToTrayOnClose()) {
        ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      DestroyTrayIcon();
      break;
    }

    case WM_DESTROY:
      DestroyTrayIcon();
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      const auto* new_rect = reinterpret_cast<const RECT*>(lparam);
      if (new_rect != nullptr) {
        const int new_width = static_cast<int>(new_rect->right - new_rect->left);
        const int new_height =
            static_cast<int>(new_rect->bottom - new_rect->top);
        SetWindowPos(hwnd, nullptr, static_cast<int>(new_rect->left),
                     static_cast<int>(new_rect->top), new_width, new_height,
                     SWP_NOZORDER | SWP_NOACTIVATE);
      }
      return 0;
    }

    case WM_GETMINMAXINFO: {
      auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
      HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
      const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
      const double scale_factor = static_cast<double>(dpi) / 96.0;
      if (is_mini_mode_) {
        mmi->ptMinTrackSize.x = static_cast<LONG>(Scale(320, scale_factor));
        mmi->ptMinTrackSize.y = static_cast<LONG>(Scale(92, scale_factor));
      } else {
        mmi->ptMinTrackSize.x = static_cast<LONG>(Scale(980, scale_factor));
        mmi->ptMinTrackSize.y = static_cast<LONG>(Scale(640, scale_factor));
      }
      MONITORINFO mi{};
      mi.cbSize = sizeof(MONITORINFO);
      if (GetMonitorInfoW(monitor, &mi) != FALSE) {
        const LONG frame_x = static_cast<LONG>(
            GetSystemMetrics(SM_CXFRAME) +
            GetSystemMetrics(SM_CXPADDEDBORDER));
        const LONG frame_y = static_cast<LONG>(
            GetSystemMetrics(SM_CYFRAME) +
            GetSystemMetrics(SM_CXPADDEDBORDER));
        const RECT& work = mi.rcWork;
        const RECT& mon = mi.rcMonitor;
        mmi->ptMaxPosition.x = (work.left - mon.left) - frame_x;
        mmi->ptMaxPosition.y = (work.top - mon.top) - frame_y;
        mmi->ptMaxSize.x = (work.right - work.left) + frame_x * 2;
        mmi->ptMaxSize.y = (work.bottom - work.top) + frame_y * 2;
      }
      return 0;
    }

    case WM_SIZE: {
      const RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        MoveWindow(child_content_, static_cast<int>(rect.left),
                   static_cast<int>(rect.top),
                   static_cast<int>(rect.right - rect.left),
                   static_cast<int>(rect.bottom - rect.top), TRUE);
      }
      if (wparam != SIZE_MINIMIZED) {
        EmitWindowState(false);
      }
      return 0;
    }

    case WM_EXITSIZEMOVE: {
      if (is_mini_mode_ && IsIconic(hwnd) == FALSE) {
        RECT rc{};
        if (GetWindowRect(hwnd, &rc) != FALSE) {
          saved_mini_x_ = static_cast<int>(rc.left);
          saved_mini_y_ = static_cast<int>(rc.top);
          has_saved_mini_pos_ = true;
          EmitWindowState(true);
          return 0;
        }
      }
      EmitWindowState(false);
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      if (has_explicit_dark_mode_) {
        const BOOL enable_dark = explicit_dark_mode_ ? TRUE : FALSE;
        DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &enable_dark,
                              sizeof(enable_dark));
      } else {
        UpdateTheme(hwnd);
      }
      if (backdrop_mode_ == "acrylic" || backdrop_mode_ == "mica") {
        ApplyBackdropModeInternal(backdrop_mode_);
      }
      return 0;

    case kTrayCallbackMessage: {
      const UINT tray_msg = LOWORD(lparam);
      if (tray_msg == WM_LBUTTONUP || tray_msg == WM_LBUTTONDBLCLK) {
        RestoreAndFocus();
        EmitTrayAction("showWindow");
      } else if (tray_msg == WM_RBUTTONUP || tray_msg == WM_CONTEXTMENU) {
        ShowTrayMenu();
      }
      return 0;
    }
  }

  return DefWindowProcW(hwnd, message, wparam, lparam);
}

void Win32Window::Destroy() {
  if (child_content_ != nullptr) {
    if (IsWindow(child_content_) != FALSE) {
      RemoveWindowSubclass(child_content_, ChildContentSubclassProc,
                           kChildSubclassId);
    }
    child_content_ = nullptr;
  }

  OnDestroy();

  DestroyTrayIcon();

  if (window_handle_ != nullptr) {
    HWND handle = window_handle_;
    window_handle_ = nullptr;
    DestroyWindow(handle);
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  if (child_content_ != nullptr) {
    RemoveWindowSubclass(child_content_, ChildContentSubclassProc,
                         kChildSubclassId);
  }

  child_content_ = content;
  SetParent(content, window_handle_);
  SetWindowSubclass(child_content_, ChildContentSubclassProc, kChildSubclassId,
                    reinterpret_cast<DWORD_PTR>(this));

  const RECT frame = GetClientArea();
  MoveWindow(content, static_cast<int>(frame.left), static_cast<int>(frame.top),
             static_cast<int>(frame.right - frame.left),
             static_cast<int>(frame.bottom - frame.top), TRUE);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame{};
  if (window_handle_ != nullptr) {
    GetClientRect(window_handle_, &frame);
  }
  return frame;
}

HWND Win32Window::GetHandle() const {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::SetWindowStateCallback(WindowStateCallback callback) {
  window_state_callback_ = std::move(callback);
}

void Win32Window::SetTrayActionCallback(TrayActionCallback callback) {
  tray_action_callback_ = std::move(callback);
}

void Win32Window::StartDrag() {
  if (window_handle_ == nullptr || is_fullscreen_) {
    return;
  }
  ReleaseCapture();
  SendMessageW(window_handle_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
}

void Win32Window::Minimize() {
  if (window_handle_ == nullptr) {
    return;
  }
  ShowWindow(window_handle_, SW_MINIMIZE);
}

bool Win32Window::ToggleMaximize() {
  if (window_handle_ == nullptr) {
    return false;
  }
  if (is_fullscreen_) {
    SetFullscreen(false);
  }
  if (is_mini_mode_) {
    SetMiniMode(false);
  }
  if (IsZoomed(window_handle_) != FALSE) {
    ShowWindow(window_handle_, SW_RESTORE);
  } else {
    ShowWindow(window_handle_, SW_MAXIMIZE);
  }
  EmitWindowState(false);
  return IsWindowMaximized();
}

bool Win32Window::IsWindowMaximized() const {
  return window_handle_ != nullptr && !is_fullscreen_ &&
         IsZoomed(window_handle_) != FALSE;
}

void Win32Window::RequestClose() {
  if (window_handle_ == nullptr) {
    return;
  }
  PostMessageW(window_handle_, WM_CLOSE, 0, 0);
}

void Win32Window::QuitApp() {
  force_quit_ = true;
  DestroyTrayIcon();
  if (window_handle_ != nullptr) {
    PostMessageW(window_handle_, WM_CLOSE, 0, 0);
  }
}

bool Win32Window::ToggleFullscreen() {
  return SetFullscreen(!is_fullscreen_);
}

bool Win32Window::SetFullscreen(bool enabled) {
  if (window_handle_ == nullptr || is_fullscreen_ == enabled) {
    return is_fullscreen_;
  }

  if (enabled) {
    if (is_mini_mode_) {
      SetMiniMode(false);
    }
    saved_fullscreen_style_ = GetWindowLongPtrW(window_handle_, GWL_STYLE);
    saved_fullscreen_placement_.length = sizeof(WINDOWPLACEMENT);
    has_saved_fullscreen_placement_ =
        (GetWindowPlacement(window_handle_, &saved_fullscreen_placement_) !=
         FALSE);

    HMONITOR monitor =
        MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{};
    mi.cbSize = sizeof(MONITORINFO);
    if (GetMonitorInfoW(monitor, &mi) == FALSE) {
      return is_fullscreen_;
    }

    is_fullscreen_ = true;
    SetWindowLongPtrW(
        window_handle_, GWL_STYLE,
        saved_fullscreen_style_ & ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW));
    ApplyFramelessFrame(window_handle_, false, native_backdrop_active_);
    SetWindowPos(window_handle_, HWND_TOP, static_cast<int>(mi.rcMonitor.left),
                 static_cast<int>(mi.rcMonitor.top),
                 static_cast<int>(mi.rcMonitor.right - mi.rcMonitor.left),
                 static_cast<int>(mi.rcMonitor.bottom - mi.rcMonitor.top),
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    EmitWindowState(true);
  } else {
    is_fullscreen_ = false;
    const LONG_PTR restore_style =
        saved_fullscreen_style_ != 0
            ? saved_fullscreen_style_
            : static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    SetWindowLongPtrW(window_handle_, GWL_STYLE, restore_style);
    if (has_saved_fullscreen_placement_) {
      SetWindowPlacement(window_handle_, &saved_fullscreen_placement_);
    }
    ApplyFramelessFrame(window_handle_, true, native_backdrop_active_);
    SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
    EmitWindowState(true);
  }

  return is_fullscreen_;
}

bool Win32Window::IsFullscreen() const {
  return is_fullscreen_;
}

bool Win32Window::SetMiniMode(bool enabled,
                              bool has_pos,
                              int target_x,
                              int target_y) {
  if (window_handle_ == nullptr || is_mini_mode_ == enabled) {
    return is_mini_mode_;
  }

  if (enabled) {
    if (is_fullscreen_) {
      SetFullscreen(false);
    }
    saved_mini_placement_.length = sizeof(WINDOWPLACEMENT);
    has_saved_mini_placement_ =
        (GetWindowPlacement(window_handle_, &saved_mini_placement_) != FALSE);

    if (IsZoomed(window_handle_) != FALSE) {
      ShowWindow(window_handle_, SW_RESTORE);
    }

    is_mini_mode_ = true;

    HMONITOR active_monitor =
        MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST);
    const UINT active_dpi = FlutterDesktopGetDpiForMonitor(active_monitor);
    const double active_scale = static_cast<double>(active_dpi) / 96.0;
    int mini_w = Scale(360, active_scale);
    int mini_h = Scale(104, active_scale);
    const int margin = Scale(24, active_scale);

    int x = margin;
    int y = margin;
    if (has_pos) {
      x = target_x;
      y = target_y;
    } else if (has_saved_mini_pos_) {
      x = saved_mini_x_;
      y = saved_mini_y_;
    } else {
      MONITORINFO mi{};
      mi.cbSize = sizeof(MONITORINFO);
      if (GetMonitorInfoW(active_monitor, &mi) != FALSE) {
        x = static_cast<int>(mi.rcWork.right) - mini_w - margin;
        y = static_cast<int>(mi.rcWork.bottom) - mini_h - margin;
      }
    }

    // Clamp candidate coordinates before building RECT to avoid signed overflow.
    constexpr int kCoordLimit = 1000000;
    x = (std::clamp)(x, -kCoordLimit, kCoordLimit);
    y = (std::clamp)(y, -kCoordLimit, kCoordLimit);

    const RECT candidate_rect = {
        static_cast<LONG>(x),
        static_cast<LONG>(y),
        static_cast<LONG>(x + mini_w),
        static_cast<LONG>(y + mini_h),
    };
    HMONITOR target_monitor =
        MonitorFromRect(&candidate_rect, MONITOR_DEFAULTTONEAREST);
    if (target_monitor == nullptr) {
      target_monitor = active_monitor;
    }

    UINT target_dpi = active_dpi;
    MONITORINFO target_mi{};
    target_mi.cbSize = sizeof(MONITORINFO);
    if (target_monitor != nullptr &&
        GetMonitorInfoW(target_monitor, &target_mi) != FALSE) {
      if (target_monitor != active_monitor) {
        target_dpi = FlutterDesktopGetDpiForMonitor(target_monitor);
        const double target_scale = static_cast<double>(target_dpi) / 96.0;
        mini_w = Scale(360, target_scale);
        mini_h = Scale(104, target_scale);
      }
      const int work_left = static_cast<int>(target_mi.rcWork.left);
      const int work_top = static_cast<int>(target_mi.rcWork.top);
      const int work_right = static_cast<int>(target_mi.rcWork.right);
      const int work_bottom = static_cast<int>(target_mi.rcWork.bottom);
      const int max_x = (std::max)(work_left, work_right - mini_w);
      const int max_y = (std::max)(work_top, work_bottom - mini_h);
      x = (std::clamp)(x, work_left, max_x);
      y = (std::clamp)(y, work_top, max_y);
    }

    saved_mini_x_ = x;
    saved_mini_y_ = y;
    has_saved_mini_pos_ = true;

    SetWindowPos(window_handle_, HWND_TOPMOST, x, y, mini_w, mini_h,
                 SWP_SHOWWINDOW | SWP_FRAMECHANGED);
    if (target_dpi != active_dpi) {
      // Re-apply exact size and origin after crossing mixed-DPI monitors.
      SetWindowPos(window_handle_, HWND_TOPMOST, x, y, mini_w, mini_h,
                   SWP_NOACTIVATE | SWP_FRAMECHANGED);
    }
    EmitWindowState(true);
  } else {
    if (IsIconic(window_handle_) == FALSE) {
      RECT mini_rect{};
      if (GetWindowRect(window_handle_, &mini_rect) != FALSE) {
        saved_mini_x_ = static_cast<int>(mini_rect.left);
        saved_mini_y_ = static_cast<int>(mini_rect.top);
        has_saved_mini_pos_ = true;
      }
    }

    is_mini_mode_ = false;
    SetWindowPos(window_handle_, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

    if (has_saved_mini_placement_) {
      SetWindowPlacement(window_handle_, &saved_mini_placement_);
      SetWindowPos(window_handle_, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW | SWP_FRAMECHANGED);
    } else {
      HMONITOR monitor =
          MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST);
      const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
      const double scale = static_cast<double>(dpi) / 96.0;
      SetWindowPos(window_handle_, HWND_NOTOPMOST, 0, 0, Scale(1280, scale),
                   Scale(820, scale),
                   SWP_NOMOVE | SWP_SHOWWINDOW | SWP_FRAMECHANGED);
    }
    EmitWindowState(true);
  }

  return is_mini_mode_;
}

bool Win32Window::IsMiniMode() const {
  return is_mini_mode_;
}

bool Win32Window::HasSavedMiniPosition() const {
  return has_saved_mini_pos_;
}

int Win32Window::GetSavedMiniX() const {
  return saved_mini_x_;
}

int Win32Window::GetSavedMiniY() const {
  return saved_mini_y_;
}

void Win32Window::SetCloseToTray(bool enabled) {
  close_to_tray_ = enabled;
}

bool Win32Window::GetCloseToTray() const {
  return close_to_tray_;
}

bool Win32Window::ShouldHideToTrayOnClose() const {
  return close_to_tray_ && !force_quit_;
}

void Win32Window::SetDarkMode(bool dark) {
  has_explicit_dark_mode_ = true;
  explicit_dark_mode_ = dark;
  if (window_handle_ != nullptr) {
    const BOOL enable_dark = dark ? TRUE : FALSE;
    DwmSetWindowAttribute(window_handle_, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark, sizeof(enable_dark));
    if (backdrop_mode_ == "acrylic" || backdrop_mode_ == "mica") {
      ApplyBackdropModeInternal(backdrop_mode_);
    }
  }
}

bool Win32Window::SetBackdropMode(const std::string& mode) {
  const std::string normalized = NormalizeBackdropMode(mode);
  backdrop_mode_ = normalized;
  return ApplyBackdropModeInternal(normalized);
}

bool Win32Window::IsDarkModeEffective() const {
  if (has_explicit_dark_mode_) {
    return explicit_dark_mode_;
  }
  DWORD light_mode = 0;
  DWORD light_mode_size = sizeof(light_mode);
  const LSTATUS result = RegGetValueW(
      HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
      kGetPreferredBrightnessRegValue, RRF_RT_REG_DWORD, nullptr, &light_mode,
      &light_mode_size);
  if (result == ERROR_SUCCESS) {
    return light_mode == 0;
  }
  return true;
}

bool Win32Window::ApplyBackdropModeInternal(
    const std::string& normalized_mode) {
  if (window_handle_ == nullptr) {
    native_backdrop_active_ = false;
    return false;
  }

  const bool want_acrylic = (normalized_mode == "acrylic");
  const bool want_mica = (normalized_mode == "mica");

  if (want_acrylic || want_mica) {
    // Extend DWM glass sheet into entire client area so hardware Acrylic / Mica
    // shows cleanly behind translucent Flutter layers.
    ApplyFramelessFrame(window_handle_, !is_fullscreen_, true);

    const DWORD backdrop_type =
        want_acrylic ? kDwmsbtTransientWindow : kDwmsbtMainWindow;
    const HRESULT hr = DwmSetWindowAttribute(
        window_handle_, kDwmwaSystemBackdropType, &backdrop_type,
        sizeof(backdrop_type));
    if (SUCCEEDED(hr)) {
      if (using_composition_accent_) {
        ApplyWin10CompositionAccent(window_handle_, false, false, false);
        using_composition_accent_ = false;
      }
      native_backdrop_active_ = true;
      SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                       SWP_FRAMECHANGED);
      return true;
    }

    // Fallback for Windows 10 (< 22621) via SetWindowCompositionAttribute.
    const bool dark = IsDarkModeEffective();
    if (ApplyWin10CompositionAccent(window_handle_, true, dark, want_mica)) {
      using_composition_accent_ = true;
      native_backdrop_active_ = true;
      return true;
    }

    // OS does not support native backdrop; restore standard 1px frameless
    // margins so Win11 rounded corners and shadow remain intact.
    using_composition_accent_ = false;
    native_backdrop_active_ = false;
    ApplyFramelessFrame(window_handle_, !is_fullscreen_, false);
    return false;
  }

  // "album" or "solid": reset DWM system backdrop and Win10 composition accent.
  const DWORD none_backdrop = kDwmsbtNone;
  (void)DwmSetWindowAttribute(window_handle_, kDwmwaSystemBackdropType,
                              &none_backdrop, sizeof(none_backdrop));
  ApplyWin10CompositionAccent(window_handle_, false, false, false);
  using_composition_accent_ = false;
  native_backdrop_active_ = false;

  // Restore standard 1px margin keeping Win11 rounded corners + shadow intact.
  ApplyFramelessFrame(window_handle_, !is_fullscreen_, false);
  SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
  return false;
}

void Win32Window::UpdateTrayState(const std::wstring& title,
                                  const std::wstring& artist,
                                  bool is_playing) {
  tray_is_playing_ = is_playing;
  if (!title.empty() && !artist.empty()) {
    tray_tooltip_ = title + L" - " + artist + L" \u00B7 \u5F25\u97F3";
  } else if (!title.empty()) {
    tray_tooltip_ = title + L" \u00B7 \u5F25\u97F3";
  } else {
    tray_tooltip_ = kDefaultTrayTooltip;
  }
  UpdateTrayTooltip();
}

void Win32Window::SetTrayLyricsVisible(bool visible) {
  tray_lyrics_visible_ = visible;
}

void Win32Window::RestoreAndFocus() {
  if (window_handle_ == nullptr) {
    return;
  }
  if (IsWindowVisible(window_handle_) == FALSE) {
    ShowWindow(window_handle_, SW_SHOW);
  }
  if (IsIconic(window_handle_) != FALSE) {
    ShowWindow(window_handle_, SW_RESTORE);
  }
  SetForegroundWindow(window_handle_);
  if (child_content_ != nullptr) {
    SetFocus(child_content_);
  }
}

bool Win32Window::OnCreate() {
  taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");
  ApplyFramelessFrame(window_handle_, true, native_backdrop_active_);
  if (backdrop_mode_ == "acrylic" || backdrop_mode_ == "mica") {
    ApplyBackdropModeInternal(backdrop_mode_);
  }
  SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
  CreateTrayIcon();
  return true;
}

void Win32Window::OnDestroy() {
  DestroyTrayIcon();
}

// static
void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode = 0;
  DWORD light_mode_size = sizeof(light_mode);
  const LSTATUS result = RegGetValueW(
      HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
      kGetPreferredBrightnessRegValue, RRF_RT_REG_DWORD, nullptr, &light_mode,
      &light_mode_size);

  if (result == ERROR_SUCCESS) {
    const BOOL enable_dark_mode = (light_mode == 0) ? TRUE : FALSE;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}

// static
void Win32Window::ApplyFramelessFrame(HWND const window,
                                      bool rounded_corners,
                                      bool extend_full_frame) {
  if (window == nullptr) {
    return;
  }
  const MARGINS margins =
      extend_full_frame ? MARGINS{-1, -1, -1, -1} : MARGINS{0, 0, 0, 1};
  DwmExtendFrameIntoClientArea(window, &margins);

  const DWORD corner_pref =
      rounded_corners ? kDwmCornerRound : kDwmCornerDoNotRound;
  (void)DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE,
                              &corner_pref, sizeof(corner_pref));
}

void Win32Window::CreateTrayIcon() {
  if (tray_icon_added_ || window_handle_ == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = window_handle_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMessage;
  nid.hIcon =
      LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  CopyWideStringTruncated(nid.szTip, sizeof(nid.szTip) / sizeof(nid.szTip[0]),
                          tray_tooltip_);
  tray_icon_added_ = (Shell_NotifyIconW(NIM_ADD, &nid) != FALSE);
}

void Win32Window::DestroyTrayIcon() {
  if (!tray_icon_added_ || window_handle_ == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = window_handle_;
  nid.uID = kTrayIconId;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_icon_added_ = false;
}

void Win32Window::UpdateTrayTooltip() {
  if (!tray_icon_added_ || window_handle_ == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = window_handle_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_TIP;
  CopyWideStringTruncated(nid.szTip, sizeof(nid.szTip) / sizeof(nid.szTip[0]),
                          tray_tooltip_);
  Shell_NotifyIconW(NIM_MODIFY, &nid);
}

void Win32Window::ShowTrayMenu() {
  if (window_handle_ == nullptr) {
    return;
  }
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }

  // Show main window
  AppendMenuW(menu, MF_STRING, kTrayCmdShowWindow,
              L"\u663E\u793A\u4E3B\u7A97\u53E3");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  // Pause / Play (toggles dynamically with tray_is_playing_)
  const wchar_t* play_label =
      tray_is_playing_ ? L"\u6682\u505C" : L"\u64AD\u653E";
  AppendMenuW(menu, MF_STRING, kTrayCmdTogglePlay, play_label);

  // Previous / Next track
  AppendMenuW(menu, MF_STRING, kTrayCmdPrev, L"\u4E0A\u4E00\u9996");
  AppendMenuW(menu, MF_STRING, kTrayCmdNext, L"\u4E0B\u4E00\u9996");

  // Desktop floating lyrics
  const UINT lyrics_flags =
      static_cast<UINT>(MF_STRING) |
      static_cast<UINT>(tray_lyrics_visible_ ? MF_CHECKED : MF_UNCHECKED);
  AppendMenuW(menu, lyrics_flags, kTrayCmdToggleLyrics,
              L"\u684C\u9762\u60AC\u6D6E\u6B4C\u8BCD");

  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  // Quit MELUNE
  AppendMenuW(menu, MF_STRING, kTrayCmdQuit, L"\u9000\u51FA\u5F25\u97F3");

  POINT cursor_pt{};
  GetCursorPos(&cursor_pt);
  SetForegroundWindow(window_handle_);
  const UINT cmd = static_cast<UINT>(TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY,
      static_cast<int>(cursor_pt.x), static_cast<int>(cursor_pt.y), 0,
      window_handle_, nullptr));
  PostMessageW(window_handle_, WM_NULL, 0, 0);
  DestroyMenu(menu);

  switch (cmd) {
    case kTrayCmdShowWindow:
      RestoreAndFocus();
      EmitTrayAction("showWindow");
      break;
    case kTrayCmdTogglePlay:
      EmitTrayAction("togglePlay");
      break;
    case kTrayCmdPrev:
      EmitTrayAction("prev");
      break;
    case kTrayCmdNext:
      EmitTrayAction("next");
      break;
    case kTrayCmdToggleLyrics:
      EmitTrayAction("toggleLyrics");
      break;
    case kTrayCmdQuit:
      EmitTrayAction("quit");
      QuitApp();
      break;
    default:
      break;
  }
}

void Win32Window::EmitWindowState(bool force) {
  const bool maximized = IsWindowMaximized();
  if (!force && maximized == last_notified_maximized_ &&
      is_fullscreen_ == last_notified_fullscreen_ &&
      is_mini_mode_ == last_notified_mini_mode_) {
    return;
  }
  last_notified_maximized_ = maximized;
  last_notified_fullscreen_ = is_fullscreen_;
  last_notified_mini_mode_ = is_mini_mode_;

  if (window_state_callback_) {
    window_state_callback_(maximized, is_fullscreen_, is_mini_mode_);
  }
}

void Win32Window::EmitTrayAction(const std::string& action) {
  if (tray_action_callback_) {
    tray_action_callback_(action);
  }
}
