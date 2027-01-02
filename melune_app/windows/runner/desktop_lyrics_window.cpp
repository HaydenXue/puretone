#include "desktop_lyrics_window.h"

#include <windows.h>
#include <windowsx.h>
#include <objidl.h>
#include <flutter_windows.h>

#include <algorithm>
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

constexpr wchar_t kDesktopLyricsWindowClass[] = L"MELUNE_DESKTOP_LYRICS_WND";
constexpr wchar_t kDefaultLyricsPlaceholder[] = L"\u5F25\u97F3 \u00B7 MELUNE";

constexpr int kBaseWidthLogical = 720;
constexpr int kBaseHeightLogical = 92;
constexpr int kBottomMarginLogical = 56;

constexpr UINT_PTR kTopmostTimerId = 2;
constexpr UINT kTopmostTimerIntervalMs = 250;

int ScaleInt(int logical_value, double scale_factor) {
  return static_cast<int>(std::lround(logical_value * scale_factor));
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

void DrawShadowedText(Gdiplus::Graphics* graphics,
                      const std::wstring& text,
                      const Gdiplus::Font& font,
                      const Gdiplus::RectF& rect,
                      const Gdiplus::StringFormat& format,
                      const Gdiplus::Color& foreground,
                      Gdiplus::REAL scale) {
  if (text.empty()) {
    return;
  }

  const Gdiplus::REAL outline_offset = (std::max)(1.0f, 1.15f * scale);
  const Gdiplus::REAL drop_offset = (std::max)(1.5f, 2.2f * scale);

  const Gdiplus::SolidBrush halo_brush(Gdiplus::Color(140, 6, 8, 14));
  const Gdiplus::SolidBrush drop_brush(Gdiplus::Color(195, 0, 0, 0));
  const Gdiplus::SolidBrush fg_brush(foreground);

  const int text_len = static_cast<int>(text.size());

  // Soft dark drop shadow below text for readability over bright windows.
  Gdiplus::RectF drop_rect(rect.X, rect.Y + drop_offset, rect.Width,
                           rect.Height);
  graphics->DrawString(text.c_str(), text_len, &font, drop_rect, &format,
                       &drop_brush);

  // Subtle 4-direction dark halo so crisp white glyphs never wash out.
  const Gdiplus::REAL offsets[4][2] = {
      {-outline_offset, 0.0f},
      {outline_offset, 0.0f},
      {0.0f, -outline_offset},
      {0.0f, outline_offset},
  };
  for (int i = 0; i < 4; ++i) {
    Gdiplus::RectF halo_rect(rect.X + offsets[i][0], rect.Y + offsets[i][1],
                             rect.Width, rect.Height);
    graphics->DrawString(text.c_str(), text_len, &font, halo_rect, &format,
                         &halo_brush);
  }

  graphics->DrawString(text.c_str(), text_len, &font, rect, &format, &fg_brush);
}

Gdiplus::Color BuildPrimaryTextColor(uint32_t accent_argb) {
  const uint8_t ar = static_cast<uint8_t>((accent_argb >> 16) & 0xFFu);
  const uint8_t ag = static_cast<uint8_t>((accent_argb >> 8) & 0xFFu);
  const uint8_t ab = static_cast<uint8_t>(accent_argb & 0xFFu);

  // Blend 16% accent luminance into pure white to keep contrast crisp.
  const uint8_t r = static_cast<uint8_t>((255u * 84u + ar * 16u) / 100u);
  const uint8_t g = static_cast<uint8_t>((255u * 84u + ag * 16u) / 100u);
  const uint8_t b = static_cast<uint8_t>((255u * 84u + ab * 16u) / 100u);
  return Gdiplus::Color(255, r, g, b);
}

}  // namespace

DesktopLyricsWindow::DesktopLyricsWindow() = default;

DesktopLyricsWindow::~DesktopLyricsWindow() {
  Destroy();
  if (gdiplus_initialized_) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
    gdiplus_initialized_ = false;
  }
}

bool DesktopLyricsWindow::EnsureGdiplusStarted() {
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

bool DesktopLyricsWindow::EnsureCreated() {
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
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = DesktopLyricsWindow::WndProc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_SIZEALL);
    wc.lpszClassName = kDesktopLyricsWindowClass;
    if (RegisterClassExW(&wc) != 0 ||
        GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
      class_registered_ = true;
    } else {
      return false;
    }
  }

  const POINT origin_pt = {0, 0};
  HMONITOR monitor = MonitorFromPoint(origin_pt, MONITOR_DEFAULTTOPRIMARY);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = static_cast<double>(dpi) / 96.0;

  const int width = ScaleInt(kBaseWidthLogical, scale);
  const int height = ScaleInt(kBaseHeightLogical, scale);
  const int bottom_margin = ScaleInt(kBottomMarginLogical, scale);

  int pos_x = 120;
  int pos_y = 600;
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (GetMonitorInfoW(monitor, &mi)) {
    const int work_w = static_cast<int>(mi.rcWork.right - mi.rcWork.left);
    pos_x = static_cast<int>(mi.rcWork.left) + (work_w - width) / 2;
    pos_y = static_cast<int>(mi.rcWork.bottom) - height - bottom_margin;
  }

  DWORD ex_style =
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (locked_) {
    ex_style |= WS_EX_TRANSPARENT;
  }

  hwnd_ = CreateWindowExW(ex_style, kDesktopLyricsWindowClass,
                          kDefaultLyricsPlaceholder, WS_POPUP, pos_x, pos_y,
                          width, height, nullptr, nullptr, instance, this);
  return hwnd_ != nullptr;
}

void DesktopLyricsWindow::Show() {
  if (!EnsureCreated()) {
    return;
  }
  visible_ = true;
  ApplyLockExStyle();
  Render();
  ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  StartTopmostTimer();
  AssertTopmost();
}

void DesktopLyricsWindow::Hide() {
  visible_ = false;
  is_hovered_ = false;
  tracking_mouse_ = false;
  StopTopmostTimer();
  if (hwnd_ != nullptr) {
    ShowWindow(hwnd_, SW_HIDE);
  }
}

void DesktopLyricsWindow::SetLocked(bool locked) {
  locked_ = locked;
  if (locked_) {
    is_hovered_ = false;
    tracking_mouse_ = false;
  }
  if (hwnd_ != nullptr) {
    ApplyLockExStyle();
    if (visible_) {
      Render();
    }
  }
}

void DesktopLyricsWindow::UpdateContent(bool visible,
                                        bool locked,
                                        bool dual_line,
                                        const std::wstring& line,
                                        const std::wstring& sub_line,
                                        uint32_t accent_argb) {
  const bool lock_changed = (locked_ != locked);
  locked_ = locked;
  if (locked_) {
    is_hovered_ = false;
    tracking_mouse_ = false;
  }
  dual_line_ = dual_line;
  line_ = line;
  sub_line_ = sub_line;
  accent_argb_ = (accent_argb != 0u) ? accent_argb : 0xFFFFFFFFu;

  if (!visible) {
    Hide();
    return;
  }

  if (!EnsureCreated()) {
    return;
  }

  const bool was_visible = visible_;
  visible_ = true;
  if (lock_changed || !was_visible) {
    ApplyLockExStyle();
  }
  Render();
  if (!was_visible || !IsWindowVisible(hwnd_)) {
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  }
  StartTopmostTimer();
  AssertTopmost();
}

void DesktopLyricsWindow::Destroy() {
  visible_ = false;
  is_hovered_ = false;
  tracking_mouse_ = false;
  StopTopmostTimer();
  if (hwnd_ != nullptr) {
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  if (class_registered_) {
    UnregisterClassW(kDesktopLyricsWindowClass, GetModuleHandleW(nullptr));
    class_registered_ = false;
  }
}

void DesktopLyricsWindow::ApplyLockExStyle() {
  if (hwnd_ == nullptr) {
    return;
  }
  LONG_PTR ex_style = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  ex_style |= static_cast<LONG_PTR>(WS_EX_LAYERED | WS_EX_TOPMOST |
                                    WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
  if (locked_) {
    ex_style |= static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  } else {
    ex_style &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
  }
  SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex_style);
  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void DesktopLyricsWindow::AssertTopmost() {
  if (hwnd_ == nullptr || !visible_ || IsWindowVisible(hwnd_) == FALSE) {
    return;
  }

  LONG_PTR ex_style = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  if ((ex_style & WS_EX_TOPMOST) == 0) {
    ex_style |= static_cast<LONG_PTR>(WS_EX_LAYERED | WS_EX_TOPMOST |
                                     WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
    if (locked_) {
      ex_style |= static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
    }
    SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex_style);
  }

  SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                   SWP_NOOWNERZORDER);
}

void DesktopLyricsWindow::StartTopmostTimer() {
  if (hwnd_ == nullptr || topmost_timer_running_) {
    return;
  }
  if (SetTimer(hwnd_, kTopmostTimerId, kTopmostTimerIntervalMs, nullptr) != 0) {
    topmost_timer_running_ = true;
  }
}

void DesktopLyricsWindow::StopTopmostTimer() {
  if (hwnd_ != nullptr && topmost_timer_running_) {
    KillTimer(hwnd_, kTopmostTimerId);
  }
  topmost_timer_running_ = false;
}

void DesktopLyricsWindow::Render() {
  if (hwnd_ == nullptr || !gdiplus_initialized_) {
    return;
  }

  RECT rc{};
  if (!GetWindowRect(hwnd_, &rc)) {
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

  const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd_);
  const Gdiplus::REAL scale = static_cast<Gdiplus::REAL>(dpi) / 96.0f;

  {
    // Wrap raw DIB bits as PixelFormat32bppPARGB so GDI+ writes exact
    // premultiplied alpha bytes directly for UpdateLayeredWindow(ULW_ALPHA).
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

    // Subtle frosted pill backdrop ONLY when hovered and unlocked.
    if (is_hovered_ && !locked_) {
      const Gdiplus::REAL inset = 2.0f * scale;
      const Gdiplus::RectF pill_rect(inset, inset, w - inset * 2.0f,
                                     h - inset * 2.0f);
      Gdiplus::GraphicsPath pill_path;
      AddRoundedRectPath(&pill_path, pill_rect, 18.0f * scale);

      const Gdiplus::SolidBrush bg_brush(Gdiplus::Color(152, 16, 20, 28));
      graphics.FillPath(&bg_brush, &pill_path);

      const Gdiplus::Pen border_pen(Gdiplus::Color(92, 255, 255, 255),
                                    (std::max)(1.0f, 1.0f * scale));
      graphics.DrawPath(&border_pen, &pill_path);
    }

    // Choose crisp CJK + Latin UI font.
    Gdiplus::FontFamily primary_family(L"Microsoft YaHei UI");
    Gdiplus::FontFamily fallback_family(L"Segoe UI");
    const Gdiplus::FontFamily* active_family =
        primary_family.IsAvailable()
            ? &primary_family
            : (fallback_family.IsAvailable()
                   ? &fallback_family
                   : Gdiplus::FontFamily::GenericSansSerif());

    Gdiplus::StringFormat format;
    format.SetAlignment(Gdiplus::StringAlignmentCenter);
    format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    format.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    format.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    std::wstring primary_text = line_;
    std::wstring secondary_text = sub_line_;
    if (primary_text.empty() && !secondary_text.empty()) {
      primary_text = secondary_text;
      secondary_text.clear();
    } else if (primary_text.empty() && is_hovered_ && !locked_) {
      primary_text = kDefaultLyricsPlaceholder;
    }

    const Gdiplus::REAL pad_x = 20.0f * scale;
    const Gdiplus::REAL text_w = (std::max)(16.0f, w - pad_x * 2.0f);
    const Gdiplus::Color primary_color = BuildPrimaryTextColor(accent_argb_);
    const Gdiplus::Color secondary_color(217, 230, 236, 245);  // #D9E6ECF5

    const bool show_dual = dual_line_ && !secondary_text.empty();
    const Gdiplus::Font main_font(active_family, 24.0f * scale,
                                  Gdiplus::FontStyleBold, Gdiplus::UnitPixel);

    if (show_dual) {
      const Gdiplus::Font sub_font(active_family, 15.0f * scale,
                                   Gdiplus::FontStyleRegular,
                                   Gdiplus::UnitPixel);
      const Gdiplus::RectF top_rect(pad_x, 6.0f * scale, text_w, h * 0.54f);
      const Gdiplus::RectF bottom_rect(pad_x, h * 0.54f, text_w,
                                       h * 0.40f);
      DrawShadowedText(&graphics, primary_text, main_font, top_rect, format,
                       primary_color, scale);
      DrawShadowedText(&graphics, secondary_text, sub_font, bottom_rect, format,
                       secondary_color, scale);
    } else {
      const Gdiplus::RectF center_rect(pad_x, 0.0f, text_w, h);
      DrawShadowedText(&graphics, primary_text, main_font, center_rect, format,
                       primary_color, scale);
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
LRESULT CALLBACK DesktopLyricsWindow::WndProc(HWND hwnd,
                                              UINT message,
                                              WPARAM wparam,
                                              LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    auto* self = static_cast<DesktopLyricsWindow*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    if (self != nullptr) {
      self->hwnd_ = hwnd;
    }
    return TRUE;
  }

  auto* self = reinterpret_cast<DesktopLyricsWindow*>(
      GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self != nullptr) {
    return self->HandleMessage(hwnd, message, wparam, lparam);
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

LRESULT DesktopLyricsWindow::HandleMessage(HWND hwnd,
                                           UINT message,
                                           WPARAM wparam,
                                           LPARAM lparam) noexcept {
  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case WM_TIMER:
      if (wparam == kTopmostTimerId) {
        AssertTopmost();
        return 0;
      }
      break;

    case WM_LBUTTONDOWN: {
      if (!locked_) {
        ReleaseCapture();
        SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
        return 0;
      }
      break;
    }

    case WM_MOUSEMOVE: {
      if (!locked_) {
        if (!tracking_mouse_) {
          TRACKMOUSEEVENT tme{};
          tme.cbSize = sizeof(TRACKMOUSEEVENT);
          tme.dwFlags = TME_LEAVE;
          tme.hwndTrack = hwnd;
          if (TrackMouseEvent(&tme) != FALSE) {
            tracking_mouse_ = true;
          }
        }
        if (!is_hovered_) {
          is_hovered_ = true;
          Render();
        }
      }
      return 0;
    }

    case WM_MOUSELEAVE: {
      tracking_mouse_ = false;
      if (is_hovered_) {
        is_hovered_ = false;
        Render();
      }
      return 0;
    }

    case WM_DPICHANGED: {
      const auto* suggested = reinterpret_cast<const RECT*>(lparam);
      if (suggested != nullptr) {
        SetWindowPos(hwnd, HWND_TOPMOST, suggested->left, suggested->top,
                     static_cast<int>(suggested->right - suggested->left),
                     static_cast<int>(suggested->bottom - suggested->top),
                     SWP_NOACTIVATE);
        if (visible_) {
          Render();
        }
      }
      return 0;
    }

    case WM_DESTROY:
      topmost_timer_running_ = false;
      hwnd_ = nullptr;
      visible_ = false;
      is_hovered_ = false;
      tracking_mouse_ = false;
      return 0;
  }

  return DefWindowProcW(hwnd, message, wparam, lparam);
}
