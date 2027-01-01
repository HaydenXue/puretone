#include "desktop_window_bridge.h"

#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <optional>
#include <string>

#include "utils.h"

namespace {

constexpr char kWindowChannelName[] = "com.xhd2005.puretone.v3/window";

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int input_len = static_cast<int>(utf8.size());
  const int target_len =
      MultiByteToWideChar(CP_UTF8, 0, utf8.data(), input_len, nullptr, 0);
  if (target_len <= 0) {
    return std::wstring();
  }
  std::wstring result(static_cast<size_t>(target_len), L'\0');
  const int converted = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), input_len, result.data(), target_len);
  if (converted <= 0) {
    return std::wstring();
  }
  return result;
}

std::string TrimAscii(const std::string& input) {
  size_t start = 0;
  while (start < input.size() &&
         std::isspace(static_cast<unsigned char>(input[start])) != 0) {
    ++start;
  }
  size_t end = input.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(input[end - 1])) != 0) {
    --end;
  }
  return input.substr(start, end - start);
}

bool StartsWithCaseInsensitive(const std::string& text, const char* prefix) {
  size_t i = 0;
  while (prefix[i] != '\0') {
    if (i >= text.size()) {
      return false;
    }
    const unsigned char a = static_cast<unsigned char>(text[i]);
    const unsigned char b = static_cast<unsigned char>(prefix[i]);
    if (std::tolower(a) != std::tolower(b)) {
      return false;
    }
    ++i;
  }
  return true;
}

bool HasExecutableExtension(const std::wstring& path) {
  const size_t dot = path.find_last_of(L'.');
  if (dot == std::wstring::npos || dot + 1 >= path.size()) {
    return false;
  }
  std::wstring ext = path.substr(dot + 1);
  for (wchar_t& ch : ext) {
    if (ch >= L'A' && ch <= L'Z') {
      ch = static_cast<wchar_t>(ch - L'A' + L'a');
    }
  }
  return ext == L"exe" || ext == L"bat" || ext == L"cmd" || ext == L"com" ||
         ext == L"ps1" || ext == L"vbs" || ext == L"js" || ext == L"msi" ||
         ext == L"scr" || ext == L"pif" || ext == L"hta";
}

const flutter::EncodableMap* AsMap(const flutter::EncodableValue* value) {
  if (value == nullptr) {
    return nullptr;
  }
  return std::get_if<flutter::EncodableMap>(value);
}

bool GetBoolArg(const flutter::EncodableMap* map,
                const char* key,
                bool fallback) {
  if (map == nullptr) {
    return fallback;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return fallback;
  }
  if (const auto* val = std::get_if<bool>(&it->second)) {
    return *val;
  }
  return fallback;
}

std::string GetStringArg(const flutter::EncodableMap* map,
                         const char* key,
                         const std::string& fallback = std::string()) {
  if (map == nullptr) {
    return fallback;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return fallback;
  }
  if (const auto* val = std::get_if<std::string>(&it->second)) {
    return *val;
  }
  return fallback;
}

int64_t GetInt64Arg(const flutter::EncodableMap* map,
                    const char* key,
                    int64_t fallback) {
  if (map == nullptr) {
    return fallback;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return fallback;
  }
  const std::optional<int64_t> parsed = it->second.TryGetLongValue();
  return parsed.has_value() ? *parsed : fallback;
}

bool TryGetInt64Arg(const flutter::EncodableMap* map,
                    const char* key,
                    int64_t* out_value) {
  if (map == nullptr || out_value == nullptr) {
    return false;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return false;
  }
  const std::optional<int64_t> parsed = it->second.TryGetLongValue();
  if (parsed.has_value()) {
    *out_value = *parsed;
    return true;
  }
  if (const auto* dbl = std::get_if<double>(&it->second)) {
    if (std::isfinite(*dbl) && *dbl >= -1000000.0 && *dbl <= 1000000.0) {
      *out_value = static_cast<int64_t>(std::llround(*dbl));
      return true;
    }
  }
  return false;
}

double GetDoubleArg(const flutter::EncodableMap* map,
                    const char* key,
                    double fallback) {
  if (map == nullptr) {
    return fallback;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return fallback;
  }
  if (const auto* dbl = std::get_if<double>(&it->second)) {
    return std::isfinite(*dbl) ? *dbl : fallback;
  }
  const std::optional<int64_t> parsed = it->second.TryGetLongValue();
  if (parsed.has_value()) {
    return static_cast<double>(*parsed);
  }
  return fallback;
}

}  // namespace

DesktopWindowBridge::DesktopWindowBridge(Win32Window* window,
                                         flutter::FlutterEngine* engine)
    : window_(window),
      lyrics_window_(std::make_unique<DesktopLyricsWindow>()),
      taskbar_lyrics_window_(std::make_unique<TaskbarLyricsWindow>()) {
  if (window_ == nullptr || engine == nullptr ||
      engine->messenger() == nullptr) {
    return;
  }

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), kWindowChannelName,
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleMethodCall(call, std::move(result)); });

  window_->SetWindowStateCallback(
      [this](bool maximized, bool fullscreen, bool mini_mode) {
        NotifyWindowStateChanged(maximized, fullscreen, mini_mode);
      });

  window_->SetTrayActionCallback([this](const std::string& action) {
    if (action == "quit") {
      if (lyrics_window_ != nullptr) {
        lyrics_window_->Destroy();
      }
      if (taskbar_lyrics_window_ != nullptr) {
        taskbar_lyrics_window_->Destroy();
      }
    }
    NotifyTrayAction(action);
  });

  if (taskbar_lyrics_window_ != nullptr) {
    taskbar_lyrics_window_->SetActionCallback(
        [this](const std::string& action) { NotifyTrayAction(action); });
    taskbar_lyrics_window_->SetActivateMainCallback([this]() {
      if (window_ != nullptr) {
        window_->RestoreAndFocus();
      }
      NotifyTrayAction("showWindow");
    });
  }
}

DesktopWindowBridge::~DesktopWindowBridge() {
  if (window_ != nullptr) {
    window_->SetWindowStateCallback(nullptr);
    window_->SetTrayActionCallback(nullptr);
  }
  if (channel_ != nullptr) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
  if (taskbar_lyrics_window_ != nullptr) {
    taskbar_lyrics_window_->SetActionCallback(nullptr);
    taskbar_lyrics_window_->SetActivateMainCallback(nullptr);
    taskbar_lyrics_window_->Destroy();
    taskbar_lyrics_window_.reset();
  }
  if (lyrics_window_ != nullptr) {
    lyrics_window_->Destroy();
    lyrics_window_.reset();
  }
}

void DesktopWindowBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (window_ == nullptr) {
    result->Error("NO_WINDOW", "Main window handle is unavailable.");
    return;
  }

  const std::string& method = call.method_name();
  const flutter::EncodableMap* args = AsMap(call.arguments());

  if (method == "startDrag") {
    window_->StartDrag();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "minimize") {
    window_->Minimize();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "toggleMaximize") {
    const bool maximized = window_->ToggleMaximize();
    flutter::EncodableMap response;
    response[flutter::EncodableValue("maximized")] =
        flutter::EncodableValue(maximized);
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "closeWindow") {
    window_->RequestClose();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "quitApp") {
    if (taskbar_lyrics_window_ != nullptr) {
      taskbar_lyrics_window_->Destroy();
    }
    if (lyrics_window_ != nullptr) {
      lyrics_window_->Destroy();
    }
    window_->QuitApp();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "toggleFullscreen") {
    const bool fullscreen = window_->ToggleFullscreen();
    flutter::EncodableMap response;
    response[flutter::EncodableValue("fullscreen")] =
        flutter::EncodableValue(fullscreen);
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "setFullscreen") {
    const bool enabled = GetBoolArg(args, "enabled", false);
    const bool fullscreen = window_->SetFullscreen(enabled);
    flutter::EncodableMap response;
    response[flutter::EncodableValue("fullscreen")] =
        flutter::EncodableValue(fullscreen);
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "getWindowState") {
    flutter::EncodableMap response;
    response[flutter::EncodableValue("maximized")] =
        flutter::EncodableValue(window_->IsWindowMaximized());
    response[flutter::EncodableValue("fullscreen")] =
        flutter::EncodableValue(window_->IsFullscreen());
    response[flutter::EncodableValue("miniMode")] =
        flutter::EncodableValue(window_->IsMiniMode());
    AppendMiniPositionFields(&response);
    response[flutter::EncodableValue("closeToTray")] =
        flutter::EncodableValue(window_->GetCloseToTray());
    response[flutter::EncodableValue("lyricsVisible")] =
        flutter::EncodableValue(lyrics_window_ != nullptr &&
                                lyrics_window_->IsVisible());
    response[flutter::EncodableValue("lyricsLocked")] =
        flutter::EncodableValue(lyrics_window_ != nullptr &&
                                lyrics_window_->IsLocked());
    response[flutter::EncodableValue("taskbarLyricsVisible")] =
        flutter::EncodableValue(taskbar_lyrics_window_ != nullptr &&
                                taskbar_lyrics_window_->IsVisible());
    response[flutter::EncodableValue("taskbarLyricsLocked")] =
        flutter::EncodableValue(taskbar_lyrics_window_ != nullptr &&
                                taskbar_lyrics_window_->IsLocked());
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "setMiniMode") {
    const bool enabled = GetBoolArg(args, "enabled", false);
    int64_t raw_x = 0;
    int64_t raw_y = 0;
    bool has_xy =
        TryGetInt64Arg(args, "x", &raw_x) && TryGetInt64Arg(args, "y", &raw_y);
    if (!has_xy) {
      has_xy = TryGetInt64Arg(args, "miniX", &raw_x) &&
               TryGetInt64Arg(args, "miniY", &raw_y);
    }
    const bool allow_pos = GetBoolArg(args, "hasPos", true) &&
                           GetBoolArg(args, "hasX", true) &&
                           GetBoolArg(args, "hasMiniPos", true);
    const bool has_pos = has_xy && allow_pos;
    constexpr int64_t kMinCoord = -1000000;
    constexpr int64_t kMaxCoord = 1000000;
    const int target_x =
        static_cast<int>((std::clamp)(raw_x, kMinCoord, kMaxCoord));
    const int target_y =
        static_cast<int>((std::clamp)(raw_y, kMinCoord, kMaxCoord));
    const bool mini_mode =
        window_->SetMiniMode(enabled, has_pos, target_x, target_y);
    flutter::EncodableMap response;
    response[flutter::EncodableValue("miniMode")] =
        flutter::EncodableValue(mini_mode);
    AppendMiniPositionFields(&response);
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "setCloseToTray") {
    const bool enabled = GetBoolArg(args, "enabled", false);
    window_->SetCloseToTray(enabled);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setDarkMode") {
    const bool dark = GetBoolArg(args, "dark", true);
    window_->SetDarkMode(dark);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setWindowBackdrop") {
    const std::string mode = GetStringArg(args, "mode", "album");
    const bool applied = window_->SetBackdropMode(mode);
    result->Success(flutter::EncodableValue(applied));
    return;
  }

  if (method == "updateTrayState") {
    const std::wstring title = Utf16FromUtf8(GetStringArg(args, "title"));
    const std::wstring artist = Utf16FromUtf8(GetStringArg(args, "artist"));
    const bool is_playing = GetBoolArg(args, "isPlaying", false);
    window_->UpdateTrayState(title, artist, is_playing);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setDesktopLyrics") {
    const bool visible = GetBoolArg(args, "visible", false);
    const bool locked = GetBoolArg(args, "locked", false);
    const bool dual_line = GetBoolArg(args, "dualLine", true);
    const std::wstring line = Utf16FromUtf8(GetStringArg(args, "line"));
    const std::wstring sub_line = Utf16FromUtf8(GetStringArg(args, "subLine"));
    const int64_t accent_raw =
        GetInt64Arg(args, "accentArgb", static_cast<int64_t>(0xFFFFFFFFu));
    const uint32_t accent_argb = static_cast<uint32_t>(accent_raw & 0xFFFFFFFF);

    if (lyrics_window_ != nullptr) {
      lyrics_window_->UpdateContent(visible, locked, dual_line, line, sub_line,
                                    accent_argb);
      window_->SetTrayLyricsVisible(lyrics_window_->IsVisible());
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setTaskbarLyrics") {
    if (taskbar_lyrics_window_ != nullptr) {
      TaskbarLyricsWindow::Config cfg;
      cfg.visible = GetBoolArg(args, "visible", false);
      cfg.line = Utf16FromUtf8(GetStringArg(args, "line"));
      cfg.sub_line = Utf16FromUtf8(GetStringArg(args, "subLine"));
      cfg.progress = GetDoubleArg(args, "progress", -1.0);
      cfg.is_playing = GetBoolArg(args, "isPlaying", false);
      const int64_t accent_raw =
          GetInt64Arg(args, "accentArgb", static_cast<int64_t>(0xFFFFFFFFu));
      cfg.accent_argb = static_cast<uint32_t>(accent_raw & 0xFFFFFFFF);
      cfg.position = GetStringArg(args, "position", "left");

      int64_t width_raw = 340;
      if (TryGetInt64Arg(args, "width", &width_raw)) {
        cfg.width_dp =
            static_cast<int>((std::clamp)(width_raw, int64_t{140}, int64_t{800}));
      }
      int64_t offset_raw = 0;
      if (TryGetInt64Arg(args, "offsetX", &offset_raw)) {
        cfg.offset_x_dp = static_cast<int>(
            (std::clamp)(offset_raw, int64_t{-2000}, int64_t{2000}));
      }
      int64_t font_raw = 14;
      if (TryGetInt64Arg(args, "fontSize", &font_raw)) {
        cfg.font_size_dp =
            static_cast<int>((std::clamp)(font_raw, int64_t{10}, int64_t{24}));
      }

      cfg.dual_line = GetBoolArg(args, "dualLine", true);
      cfg.locked = GetBoolArg(args, "locked", false);
      cfg.auto_hide_fullscreen = GetBoolArg(args, "autoHideFullscreen", true);

      taskbar_lyrics_window_->UpdateConfig(cfg);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pickFolder") {
    const flutter::EncodableMap response = PickFolder();
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "pickFileText") {
    const flutter::EncodableMap response = PickFileText();
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "openExternalUrl") {
    const std::string url = GetStringArg(args, "url");
    const bool opened = OpenExternalUrl(url);
    result->Success(flutter::EncodableValue(opened));
    return;
  }

  if (method == "allowConnectFirewall") {
    const bool allowed = AllowConnectFirewall();
    result->Success(flutter::EncodableValue(allowed));
    return;
  }

  result->NotImplemented();
}

void DesktopWindowBridge::AppendMiniPositionFields(
    flutter::EncodableMap* map) const {
  if (map == nullptr) {
    return;
  }
  const bool has_mini_pos =
      window_ != nullptr && window_->HasSavedMiniPosition();
  const int32_t mini_x = window_ != nullptr
                             ? static_cast<int32_t>(window_->GetSavedMiniX())
                             : 0;
  const int32_t mini_y = window_ != nullptr
                             ? static_cast<int32_t>(window_->GetSavedMiniY())
                             : 0;
  (*map)[flutter::EncodableValue("hasMiniPos")] =
      flutter::EncodableValue(has_mini_pos);
  (*map)[flutter::EncodableValue("miniX")] = flutter::EncodableValue(mini_x);
  (*map)[flutter::EncodableValue("miniY")] = flutter::EncodableValue(mini_y);
}

void DesktopWindowBridge::NotifyWindowStateChanged(bool maximized,
                                                   bool fullscreen,
                                                   bool mini_mode) {
  if (channel_ == nullptr) {
    return;
  }
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("maximized")] =
      flutter::EncodableValue(maximized);
  payload[flutter::EncodableValue("fullscreen")] =
      flutter::EncodableValue(fullscreen);
  payload[flutter::EncodableValue("miniMode")] =
      flutter::EncodableValue(mini_mode);
  AppendMiniPositionFields(&payload);
  channel_->InvokeMethod(
      "windowStateChanged",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

void DesktopWindowBridge::NotifyTrayAction(const std::string& action) {
  if (channel_ == nullptr) {
    return;
  }
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  channel_->InvokeMethod(
      "trayAction",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

flutter::EncodableMap DesktopWindowBridge::PickFolder() {
  bool cancelled = true;
  std::string path_utf8;
  std::string label_utf8;

  IFileOpenDialog* dialog = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (SUCCEEDED(hr) && dialog != nullptr) {
    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM |
                         FOS_PATHMUSTEXIST);
    }
    // Select music folder
    dialog->SetTitle(L"\u9009\u62E9\u97F3\u4E50\u6587\u4EF6\u5939");

    hr = dialog->Show(window_ != nullptr ? window_->GetHandle() : nullptr);
    if (SUCCEEDED(hr)) {
      IShellItem* item = nullptr;
      if (SUCCEEDED(dialog->GetResult(&item)) && item != nullptr) {
        PWSTR file_path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &file_path)) &&
            file_path != nullptr) {
          path_utf8 = Utf8FromUtf16(file_path);
          CoTaskMemFree(file_path);

          PWSTR display_name = nullptr;
          if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY,
                                             &display_name)) &&
              display_name != nullptr) {
            label_utf8 = Utf8FromUtf16(display_name);
            CoTaskMemFree(display_name);
          }
          if (label_utf8.empty()) {
            label_utf8 = path_utf8;
          }
          cancelled = path_utf8.empty();
        }
        item->Release();
      }
    }
    dialog->Release();
  }

  flutter::EncodableMap response;
  response[flutter::EncodableValue("cancelled")] =
      flutter::EncodableValue(cancelled);
  response[flutter::EncodableValue("path")] =
      flutter::EncodableValue(path_utf8);
  response[flutter::EncodableValue("label")] =
      flutter::EncodableValue(label_utf8);
  return response;
}

flutter::EncodableMap DesktopWindowBridge::PickFileText() {
  bool cancelled = true;
  std::string name_utf8;
  std::string text_utf8;
  std::string error_utf8;

  IFileOpenDialog* dialog = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (SUCCEEDED(hr) && dialog != nullptr) {
    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST |
                         FOS_PATHMUSTEXIST);
    }
    // Select MELUNE plugin package or script file
    dialog->SetTitle(L"\u9009\u62E9\u5F25\u97F3\u63D2\u4EF6\u5305\u6216\u811A\u672C\u6587\u4EF6");
    static const COMDLG_FILTERSPEC kFilters[] = {
        {L"MELUNE Plugin (*.melune;*.json;*.js;*.txt)",
         L"*.melune;*.json;*.js;*.txt"},
        {L"All Files (*.*)", L"*.*"},
    };
    dialog->SetFileTypes(2, kFilters);
    dialog->SetFileTypeIndex(1);

    hr = dialog->Show(window_ != nullptr ? window_->GetHandle() : nullptr);
    if (SUCCEEDED(hr)) {
      IShellItem* item = nullptr;
      if (SUCCEEDED(dialog->GetResult(&item)) && item != nullptr) {
        PWSTR file_path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &file_path)) &&
            file_path != nullptr) {
          PWSTR display_name = nullptr;
          if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY,
                                             &display_name)) &&
              display_name != nullptr) {
            name_utf8 = Utf8FromUtf16(display_name);
            CoTaskMemFree(display_name);
          }

          std::ifstream ifs(file_path, std::ios::binary | std::ios::ate);
          if (ifs.is_open()) {
            const std::streamoff size = ifs.tellg();
            constexpr std::streamoff kMaxBytes = 8 * 1024 * 1024;
            if (size >= 0 && size <= kMaxBytes) {
              ifs.seekg(0, std::ios::beg);
              text_utf8.resize(static_cast<size_t>(size));
              if (size > 0) {
                ifs.read(text_utf8.data(), size);
              }
              // Strip optional UTF-8 BOM
              if (text_utf8.size() >= 3 &&
                  static_cast<unsigned char>(text_utf8[0]) == 0xEF &&
                  static_cast<unsigned char>(text_utf8[1]) == 0xBB &&
                  static_cast<unsigned char>(text_utf8[2]) == 0xBF) {
                text_utf8.erase(0, 3);
              }
              cancelled = false;
            } else {
              error_utf8 = "File exceeds 8 MB limit";
            }
          } else {
            error_utf8 = "Unable to open selected file";
          }
          CoTaskMemFree(file_path);
        }
        item->Release();
      }
    }
    dialog->Release();
  } else {
    error_utf8 = "Failed to initialize native file picker";
  }

  flutter::EncodableMap response;
  response[flutter::EncodableValue("cancelled")] =
      flutter::EncodableValue(cancelled);
  response[flutter::EncodableValue("name")] =
      flutter::EncodableValue(name_utf8);
  response[flutter::EncodableValue("text")] =
      flutter::EncodableValue(text_utf8);
  response[flutter::EncodableValue("error")] =
      flutter::EncodableValue(error_utf8);
  return response;
}

bool DesktopWindowBridge::OpenExternalUrl(const std::string& raw_url) {
  const std::string trimmed = TrimAscii(raw_url);
  if (trimmed.empty()) {
    return false;
  }

  const bool is_http = StartsWithCaseInsensitive(trimmed, "http://") ||
                       StartsWithCaseInsensitive(trimmed, "https://");

  std::wstring target;
  if (is_http) {
    target = Utf16FromUtf8(trimmed);
  } else {
    std::string candidate = trimmed;
    if (StartsWithCaseInsensitive(candidate, "file:///")) {
      candidate = candidate.substr(8);
      std::replace(candidate.begin(), candidate.end(), '/', '\\');
    } else if (candidate.find("://") != std::string::npos) {
      // Reject non-HTTP/HTTPS URI schemes.
      return false;
    }

    target = Utf16FromUtf8(candidate);
    if (target.empty()) {
      return false;
    }
    const DWORD attrs = GetFileAttributesW(target.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES) {
      return false;
    }
    if ((attrs & FILE_ATTRIBUTE_DIRECTORY) == 0 &&
        HasExecutableExtension(target)) {
      return false;
    }
  }

  if (target.empty()) {
    return false;
  }

  HWND owner = window_ != nullptr ? window_->GetHandle() : nullptr;
  HINSTANCE shell_res = ShellExecuteW(owner, L"open", target.c_str(), nullptr,
                                      nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(shell_res) > 32;
}

bool DesktopWindowBridge::AllowConnectFirewall() {
  wchar_t exe_buf[MAX_PATH] = {0};
  const DWORD len = GetModuleFileNameW(nullptr, exe_buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return false;
  }
  const std::wstring exe_path(exe_buf, len);
  const std::wstring cmd_args =
      L"/c netsh advfirewall firewall delete rule name=\"MELUNE Connect\" >nul 2>&1 & "
      L"netsh advfirewall firewall add rule name=\"MELUNE Connect\" dir=in action=allow program=\"" +
      exe_path + L"\" enable=yes profile=any";

  HWND owner = window_ != nullptr ? window_->GetHandle() : nullptr;
  HINSTANCE shell_res = ShellExecuteW(owner, L"runas", L"cmd.exe",
                                      cmd_args.c_str(), nullptr, SW_HIDE);
  return reinterpret_cast<INT_PTR>(shell_res) > 32;
}
