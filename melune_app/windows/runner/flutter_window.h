#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "desktop_window_bridge.h"
#include "plugin_js_engine.h"
#include "win32_window.h"

// A window that hosts a Flutter view and desktop Win32 integration bridge.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native Win32 desktop window, tray, desktop lyrics, and taskbar lyrics bridge.
  std::unique_ptr<DesktopWindowBridge> desktop_bridge_;

  // Native Windows QuickJS-ng `melune-ext/v1` plugin sandbox engine.
  std::unique_ptr<PluginJsEngine> plugin_js_engine_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
