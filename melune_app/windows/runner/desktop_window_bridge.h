#ifndef RUNNER_DESKTOP_WINDOW_BRIDGE_H_
#define RUNNER_DESKTOP_WINDOW_BRIDGE_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "desktop_lyrics_window.h"
#include "taskbar_lyrics_window.h"
#include "win32_window.h"

// Bridges Flutter Dart UI on `com.xhd2005.puretone.v3/window` with Win32
// frameless window chrome, DWM Acrylic/Mica backdrop, system tray, native
// folder/file pickers, external URL launcher, desktop floating lyrics, and
// Windows taskbar lyrics.
class DesktopWindowBridge {
 public:
  DesktopWindowBridge(Win32Window* window, flutter::FlutterEngine* engine);
  ~DesktopWindowBridge();

  DesktopWindowBridge(const DesktopWindowBridge&) = delete;
  DesktopWindowBridge& operator=(const DesktopWindowBridge&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void NotifyWindowStateChanged(bool maximized,
                                bool fullscreen,
                                bool mini_mode);
  void NotifyTrayAction(const std::string& action);
  void AppendMiniPositionFields(flutter::EncodableMap* map) const;

  flutter::EncodableMap PickFolder();
  flutter::EncodableMap PickFileText();
  bool OpenExternalUrl(const std::string& url);
  bool AllowConnectFirewall();

  Win32Window* window_ = nullptr;
  std::unique_ptr<DesktopLyricsWindow> lyrics_window_;
  std::unique_ptr<TaskbarLyricsWindow> taskbar_lyrics_window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_DESKTOP_WINDOW_BRIDGE_H_
