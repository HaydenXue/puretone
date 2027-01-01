#ifndef RUNNER_PLUGIN_JS_ENGINE_H_
#define RUNNER_PLUGIN_JS_ENGINE_H_

#include <flutter/binary_messenger.h>
#include <flutter/flutter_engine.h>

#include <memory>
#include <string>

// Native Windows C++ QuickJS-ng sandbox for `melune-ext/v1` JS plugins.
// Mirrors Android's `MelunePluginJsEngine.kt` 1:1 on MethodChannel
// `com.xhd2005.puretone.v3/plugin_js`:
// - Dedicated 4 MB-stack QuickJS-ng worker thread with Promise job & timer pump
// - Background WinHTTP CORS-free network bridge (`winhttp.lib`)
// - Synchronous Windows CNG BCrypt crypto (`bcrypt.lib`)
// - Persistent atomic KV storage under `%APPDATA%\MELUNE\store\plugins_kv\`
// - Thread-safe UI-thread marshaling for Flutter MethodChannel calls & replies
class PluginJsEngine {
 public:
  // Registers the `com.xhd2005.puretone.v3/plugin_js` MethodChannel on
  // |engine->messenger()|. If |app_version| is empty, falls back to
  // FLUTTER_VERSION (when defined) or "3.0.0".
  explicit PluginJsEngine(flutter::FlutterEngine* engine,
                          const std::string& app_version = std::string());

  // Alternate constructor taking a BinaryMessenger directly and wide version.
  PluginJsEngine(flutter::BinaryMessenger* messenger,
                 const std::wstring& app_version);

  ~PluginJsEngine();

  PluginJsEngine(const PluginJsEngine&) = delete;
  PluginJsEngine& operator=(const PluginJsEngine&) = delete;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_PLUGIN_JS_ENGINE_H_
