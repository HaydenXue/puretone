#ifndef RUNNER_TASKBAR_LYRICS_WINDOW_H_
#define RUNNER_TASKBAR_LYRICS_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>

// Flagship native Win32 layered overlay anchored cleanly into the Windows 11/10
// taskbar. Supports KRC progressive karaoke highlight, dual/single-line layout,
// smooth long-line marquee, taskbar light/dark adaptation, fullscreen auto-hide,
// and hover frosted mini transport controls via GDI+ UpdateLayeredWindow.
class TaskbarLyricsWindow {
 public:
  struct Config {
    bool visible = false;
    std::wstring line;
    std::wstring sub_line;
    double progress = -1.0;  // Negative or >= 1.0 renders full highlight.
    bool is_playing = false;
    uint32_t accent_argb = 0xFFFFFFFFu;
    std::string position = "left";  // "left" | "center" | "right"
    int width_dp = 340;
    int offset_x_dp = 0;
    int font_size_dp = 14;
    bool dual_line = true;
    bool locked = false;
    bool auto_hide_fullscreen = true;
  };

  using ActionCallback = std::function<void(const std::string& action)>;
  using ActivateMainCallback = std::function<void()>;

  TaskbarLyricsWindow();
  ~TaskbarLyricsWindow();

  TaskbarLyricsWindow(const TaskbarLyricsWindow&) = delete;
  TaskbarLyricsWindow& operator=(const TaskbarLyricsWindow&) = delete;

  void SetActionCallback(ActionCallback callback);
  void SetActivateMainCallback(ActivateMainCallback callback);

  // Updates visibility, lyric lines, karaoke progress, anchor position, and
  // rendering options. Lazily creates the native layered window when shown.
  void UpdateConfig(const Config& config);

  // Hides the overlay and stops the background health/anchor timer.
  void Hide();

  // Destroys the native window and releases all OS resources.
  void Destroy();

  bool IsVisible() const { return config_.visible; }
  bool IsLocked() const { return config_.locked; }

 private:
  enum class HitZone {
    kNone,
    kText,
    kPrev,
    kPlayPause,
    kNext,
  };

  bool EnsureGdiplusStarted();
  bool EnsureCreated();
  void ApplyLockExStyle();
  void StartHealthTimer();
  void StopHealthTimer();
  void OnHealthTimer();

  bool QueryFullscreenSuppressed() const;
  bool RefreshTaskbarPlacement(bool force_reposition, bool* visual_changed);
  void EnsureAboveTaskbar(HWND tray_hwnd);

  void Render();
  HitZone HitTest(int client_x, int client_y) const;
  void UpdateButtonRects(int width, int height, double scale);
  void DispatchAction(HitZone zone);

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
  UINT taskbar_created_msg_ = 0;
  bool timer_running_ = false;

  Config config_;

  bool suppressed_by_fullscreen_ = false;
  bool suppressed_by_taskbar_hidden_ = false;
  bool is_light_taskbar_ = false;

  bool is_hovered_ = false;
  bool tracking_mouse_ = false;
  HitZone hovered_zone_ = HitZone::kNone;
  HitZone pressed_zone_ = HitZone::kNone;

  RECT last_placed_rect_{};
  bool has_placed_rect_ = false;
  UINT last_dpi_ = 96;

  // Client-coordinate bounds for hover mini transport buttons.
  RECT btn_prev_rect_{};
  RECT btn_play_rect_{};
  RECT btn_next_rect_{};

  ActionCallback on_action_callback_;
  ActivateMainCallback on_activate_main_callback_;
};

#endif  // RUNNER_TASKBAR_LYRICS_WINDOW_H_
