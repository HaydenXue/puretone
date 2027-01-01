#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>

// A class abstraction for a high DPI-aware Win32 Window. Intended to be
// inherited from by classes that wish to specialize with custom
// rendering and input handling.
class Win32Window {
 public:
  static constexpr UINT kTrayCallbackMessage = WM_APP + 101;

  using WindowStateCallback =
      std::function<void(bool maximized, bool fullscreen, bool mini_mode)>;
  using TrayActionCallback = std::function<void(const std::string& action)>;

  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x_in, unsigned int y_in) : x(x_in), y(y_in) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width_in, unsigned int height_in)
        : width(width_in), height(height_in) {}
  };

  Win32Window();
  virtual ~Win32Window();

  // Creates a win32 window with |title| that is positioned and sized using
  // |origin| and |size|. New windows are created on the default monitor. Window
  // sizes are specified to the OS in physical pixels, hence to ensure a
  // consistent size this function will scale the inputted width and height as
  // appropriate for the default monitor. The window is invisible until
  // |Show| is called. Returns true if the window was created successfully.
  bool Create(const std::wstring& title, const Point& origin, const Size& size);

  // Show the current window. Returns true if the window was successfully shown.
  bool Show();

  // Release OS resources associated with window.
  void Destroy();

  // Inserts |content| into the window tree.
  void SetChildContent(HWND content);

  // Returns the backing Window handle to enable clients to set icon and other
  // window properties. Returns nullptr if the window has been destroyed.
  HWND GetHandle() const;

  // If true, closing this window will quit the application.
  void SetQuitOnClose(bool quit_on_close);

  // Return a RECT representing the bounds of the current client area.
  RECT GetClientArea();

  // Desktop chrome, tray, fullscreen, and mini-player controls.
  void SetWindowStateCallback(WindowStateCallback callback);
  void SetTrayActionCallback(TrayActionCallback callback);

  void StartDrag();
  void Minimize();
  bool ToggleMaximize();
  bool IsWindowMaximized() const;
  void RequestClose();
  void QuitApp();

  bool ToggleFullscreen();
  bool SetFullscreen(bool enabled);
  bool IsFullscreen() const;

  bool SetMiniMode(bool enabled,
                   bool has_pos = false,
                   int target_x = 0,
                   int target_y = 0);
  bool IsMiniMode() const;
  bool HasSavedMiniPosition() const;
  int GetSavedMiniX() const;
  int GetSavedMiniY() const;

  void SetCloseToTray(bool enabled);
  bool GetCloseToTray() const;
  bool ShouldHideToTrayOnClose() const;

  void SetDarkMode(bool dark);
  bool SetBackdropMode(const std::string& mode);
  void UpdateTrayState(const std::wstring& title,
                       const std::wstring& artist,
                       bool is_playing);
  void SetTrayLyricsVisible(bool visible);
  void RestoreAndFocus();

 protected:
  // Processes and routes salient window messages for mouse handling,
  // size change and DPI. Delegates handling of these to member overloads that
  // inheriting classes can handle.
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;

  // Called when Create is called, allowing subclass window-related
  // setup. Subclasses should return false if setup fails.
  virtual bool OnCreate();

  // Called when Destroy is called.
  virtual void OnDestroy();

 private:
  friend class WindowClassRegistrar;

  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;

  static LRESULT CALLBACK ChildContentSubclassProc(HWND hwnd,
                                                   UINT message,
                                                   WPARAM wparam,
                                                   LPARAM lparam,
                                                   UINT_PTR subclass_id,
                                                   DWORD_PTR ref_data) noexcept;

  static Win32Window* GetThisFromHandle(HWND const window) noexcept;
  static void UpdateTheme(HWND const window);
  static void ApplyFramelessFrame(HWND const window,
                                  bool rounded_corners,
                                  bool extend_full_frame = false);

  bool IsDarkModeEffective() const;
  bool ApplyBackdropModeInternal(const std::string& normalized_mode);

  LRESULT HitTestResizeBorder(int screen_x, int screen_y) const noexcept;
  void CreateTrayIcon();
  void DestroyTrayIcon();
  void UpdateTrayTooltip();
  void ShowTrayMenu();
  void EmitWindowState(bool force = false);
  void EmitTrayAction(const std::string& action);

  bool quit_on_close_ = false;
  bool close_to_tray_ = false;
  bool force_quit_ = false;
  bool is_fullscreen_ = false;
  bool is_mini_mode_ = false;

  bool has_explicit_dark_mode_ = false;
  bool explicit_dark_mode_ = true;

  std::string backdrop_mode_ = "album";
  bool native_backdrop_active_ = false;
  bool using_composition_accent_ = false;

  bool tray_icon_added_ = false;
  bool tray_is_playing_ = false;
  bool tray_lyrics_visible_ = false;
  std::wstring tray_tooltip_;
  UINT taskbar_created_msg_ = 0;

  bool has_saved_fullscreen_placement_ = false;
  LONG_PTR saved_fullscreen_style_ = 0;
  WINDOWPLACEMENT saved_fullscreen_placement_{};

  bool has_saved_mini_placement_ = false;
  WINDOWPLACEMENT saved_mini_placement_{};

  bool has_saved_mini_pos_ = false;
  int saved_mini_x_ = 0;
  int saved_mini_y_ = 0;

  bool last_notified_maximized_ = false;
  bool last_notified_fullscreen_ = false;
  bool last_notified_mini_mode_ = false;

  WindowStateCallback window_state_callback_;
  TrayActionCallback tray_action_callback_;

  // Window handle for top level window.
  HWND window_handle_ = nullptr;

  // Window handle for hosted content.
  HWND child_content_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
