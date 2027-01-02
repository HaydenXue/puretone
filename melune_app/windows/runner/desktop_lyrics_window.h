#ifndef RUNNER_DESKTOP_LYRICS_WINDOW_H_
#define RUNNER_DESKTOP_LYRICS_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <string>

// Lightweight Win32 layered always-on-top transparent desktop lyrics overlay.
// Renders premultiplied ARGB text via GDI+ and commits via UpdateLayeredWindow
// without stealing focus from the user's active window.
class DesktopLyricsWindow {
 public:
  DesktopLyricsWindow();
  ~DesktopLyricsWindow();

  DesktopLyricsWindow(const DesktopLyricsWindow&) = delete;
  DesktopLyricsWindow& operator=(const DesktopLyricsWindow&) = delete;

  // Shows the overlay lazily without activating it.
  void Show();

  // Hides the overlay while keeping its last dragged position.
  void Hide();

  // Toggles click-through lock mode (WS_EX_TRANSPARENT).
  void SetLocked(bool locked);

  // Updates visibility, lock state, layout mode, text lines, and accent color.
  void UpdateContent(bool visible,
                     bool locked,
                     bool dual_line,
                     const std::wstring& line,
                     const std::wstring& sub_line,
                     uint32_t accent_argb);

  // Destroys the native window and releases resources.
  void Destroy();

  bool IsVisible() const { return visible_; }
  bool IsLocked() const { return locked_; }

 private:
  bool EnsureGdiplusStarted();
  bool EnsureCreated();
  void ApplyLockExStyle();
  void AssertTopmost();
  void StartTopmostTimer();
  void StopTopmostTimer();
  void Render();

  static LRESULT CALLBACK WndProc(HWND hwnd,
                                  UINT message,
                                  WPARAM wparam,
                                  LPARAM lparam) noexcept;
  LRESULT HandleMessage(HWND hwnd,
                        UINT message,
                        WPARAM wparam,
                        LPARAM lparam) noexcept;

  HWND hwnd_ = nullptr;
  ULONG_PTR gdiplus_token_ = 0;
  bool gdiplus_initialized_ = false;
  bool class_registered_ = false;
  bool topmost_timer_running_ = false;

  bool visible_ = false;
  bool locked_ = false;
  bool dual_line_ = true;
  bool is_hovered_ = false;
  bool tracking_mouse_ = false;

  std::wstring line_;
  std::wstring sub_line_;
  uint32_t accent_argb_ = 0xFFFFFFFFu;
};

#endif  // RUNNER_DESKTOP_LYRICS_WINDOW_H_
