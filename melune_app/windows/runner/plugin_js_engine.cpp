#include "plugin_js_engine.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <windows.h>
#include <bcrypt.h>
#include <process.h>
#include <winhttp.h>

#include <flutter/encodable_value.h>
#include <flutter/method_call.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <charconv>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable : 4100 4127 4244 4267)
#endif
#include "third_party/quickjs/quickjs.h"
#if defined(_MSC_VER)
#pragma warning(pop)
#endif

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif
#ifndef WINHTTP_OPTION_DECOMPRESSION
#define WINHTTP_OPTION_DECOMPRESSION 118
#endif
#ifndef WINHTTP_DECOMPRESSION_FLAG_GZIP
#define WINHTTP_DECOMPRESSION_FLAG_GZIP 0x00000001
#endif
#ifndef WINHTTP_DECOMPRESSION_FLAG_DEFLATE
#define WINHTTP_DECOMPRESSION_FLAG_DEFLATE 0x00000002
#endif
#ifndef WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3
#define WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3 0x00002000
#endif

namespace {

constexpr char kPluginJsChannelName[] = "com.xhd2005.puretone.v3/plugin_js";
constexpr size_t kMaxHttpResponseBytes = 16u * 1024u * 1024u;
constexpr size_t kJsMemoryLimitBytes = 128u * 1024u * 1024u;
constexpr size_t kJsMaxStackBytes = 1024u * 1024u;
constexpr unsigned int kWorkerThreadStackBytes = 4u * 1024u * 1024u;
constexpr UINT kWmRunUiTasks = WM_APP + 0x51;
constexpr wchar_t kUiWindowClassName[] = L"MelunePluginJsEngineUiHost";

constexpr char kDefaultConnectStatusJson[] =
    "{\"running\":false,\"hostIp\":\"127.0.0.1\",\"port\":43828,\"pin\":\"\","
    "\"connectedCount\":0,\"discoveredCount\":0,\"activeRemoteName\":\"\","
    "\"webdavEnabled\":false,\"lastSyncSummary\":\"\"}";

constexpr char kDefaultListenTogetherStatusJson[] =
    "{\"joined\":false,\"roomId\":\"\",\"roomName\":\"\",\"memberCount\":0,"
    "\"isOwner\":false,\"currentSongTitle\":\"\"}";

// ============================================================================
// Section 1: String, UTF-8/UTF-16, Hex, and Base64 Utilities
// ============================================================================

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  if (utf8.size() > static_cast<size_t>(std::numeric_limits<int>::max())) {
    return std::wstring();
  }
  const int in_len = static_cast<int>(utf8.size());
  const int needed =
      MultiByteToWideChar(CP_UTF8, 0, utf8.data(), in_len, nullptr, 0);
  if (needed <= 0) {
    return std::wstring();
  }
  std::wstring out(static_cast<size_t>(needed), L'\0');
  const int written = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), in_len,
                                          out.data(), needed);
  if (written <= 0) {
    return std::wstring();
  }
  return out;
}

std::string Utf8FromUtf16(const wchar_t* wide, size_t len) {
  if (wide == nullptr || len == 0) {
    return std::string();
  }
  if (len > static_cast<size_t>(std::numeric_limits<int>::max())) {
    return std::string();
  }
  const int in_len = static_cast<int>(len);
  const int needed = WideCharToMultiByte(CP_UTF8, 0, wide, in_len, nullptr, 0,
                                         nullptr, nullptr);
  if (needed <= 0) {
    return std::string();
  }
  std::string out(static_cast<size_t>(needed), '\0');
  const int written = WideCharToMultiByte(CP_UTF8, 0, wide, in_len, out.data(),
                                          needed, nullptr, nullptr);
  if (written <= 0) {
    return std::string();
  }
  return out;
}

std::string Utf8FromUtf16(const std::wstring& wide) {
  return Utf8FromUtf16(wide.data(), wide.size());
}

std::string TrimAscii(const std::string& s) {
  size_t start = 0;
  while (start < s.size() &&
         std::isspace(static_cast<unsigned char>(s[start])) != 0) {
    ++start;
  }
  size_t end = s.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(s[end - 1])) != 0) {
    --end;
  }
  return s.substr(start, end - start);
}

std::string ToLowerAscii(std::string s) {
  for (char& ch : s) {
    if (ch >= 'A' && ch <= 'Z') {
      ch = static_cast<char>(ch - 'A' + 'a');
    }
  }
  return s;
}

std::string ToUpperAscii(std::string s) {
  for (char& ch : s) {
    if (ch >= 'a' && ch <= 'z') {
      ch = static_cast<char>(ch - 'a' + 'A');
    }
  }
  return s;
}

bool EqualsIgnoreCaseAscii(const std::string& a, const char* b) {
  const size_t blen = std::strlen(b);
  if (a.size() != blen) {
    return false;
  }
  for (size_t i = 0; i < blen; ++i) {
    const unsigned char ca = static_cast<unsigned char>(a[i]);
    const unsigned char cb = static_cast<unsigned char>(b[i]);
    if (std::tolower(ca) != std::tolower(cb)) {
      return false;
    }
  }
  return true;
}

std::string BytesToHex(const uint8_t* data, size_t len, bool uppercase) {
  static constexpr char kHexLower[] = "0123456789abcdef";
  static constexpr char kHexUpper[] = "0123456789ABCDEF";
  const char* table = uppercase ? kHexUpper : kHexLower;
  std::string out;
  out.resize(len * 2);
  for (size_t i = 0; i < len; ++i) {
    const uint8_t b = data[i];
    out[i * 2] = table[(b >> 4) & 0x0F];
    out[i * 2 + 1] = table[b & 0x0F];
  }
  return out;
}

bool HexToBytes(const std::string& hex, std::vector<uint8_t>* out) {
  if (out == nullptr) {
    return false;
  }
  out->clear();
  std::string clean;
  clean.reserve(hex.size());
  for (char c : hex) {
    if (std::isspace(static_cast<unsigned char>(c)) == 0) {
      clean.push_back(c);
    }
  }
  if ((clean.size() & 1u) != 0) {
    return false;
  }
  auto nibble = [](char c) -> int {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
  };
  out->reserve(clean.size() / 2);
  for (size_t i = 0; i < clean.size(); i += 2) {
    const int hi = nibble(clean[i]);
    const int lo = nibble(clean[i + 1]);
    if (hi < 0 || lo < 0) {
      out->clear();
      return false;
    }
    out->push_back(static_cast<uint8_t>((hi << 4) | lo));
  }
  return true;
}

std::string Base64Encode(const uint8_t* data, size_t len) {
  static constexpr char kAlphabet[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  if (data == nullptr || len == 0) {
    return std::string();
  }
  std::string out;
  out.reserve(((len + 2) / 3) * 4);
  size_t i = 0;
  while (i + 3 <= len) {
    const uint32_t v = (static_cast<uint32_t>(data[i]) << 16) |
                       (static_cast<uint32_t>(data[i + 1]) << 8) |
                       static_cast<uint32_t>(data[i + 2]);
    out.push_back(kAlphabet[(v >> 18) & 0x3F]);
    out.push_back(kAlphabet[(v >> 12) & 0x3F]);
    out.push_back(kAlphabet[(v >> 6) & 0x3F]);
    out.push_back(kAlphabet[v & 0x3F]);
    i += 3;
  }
  const size_t rem = len - i;
  if (rem == 1) {
    const uint32_t v = static_cast<uint32_t>(data[i]) << 16;
    out.push_back(kAlphabet[(v >> 18) & 0x3F]);
    out.push_back(kAlphabet[(v >> 12) & 0x3F]);
    out.push_back('=');
    out.push_back('=');
  } else if (rem == 2) {
    const uint32_t v = (static_cast<uint32_t>(data[i]) << 16) |
                       (static_cast<uint32_t>(data[i + 1]) << 8);
    out.push_back(kAlphabet[(v >> 18) & 0x3F]);
    out.push_back(kAlphabet[(v >> 12) & 0x3F]);
    out.push_back(kAlphabet[(v >> 6) & 0x3F]);
    out.push_back('=');
  }
  return out;
}

bool Base64Decode(const std::string& input, std::vector<uint8_t>* out) {
  if (out == nullptr) {
    return false;
  }
  out->clear();
  out->reserve((input.size() * 3) / 4);

  auto decode_char = [](unsigned char c) -> int {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return 26 + (c - 'a');
    if (c >= '0' && c <= '9') return 52 + (c - '0');
    if (c == '+' || c == '-') return 62;
    if (c == '/' || c == '_') return 63;
    return -1;
  };

  uint32_t buf = 0;
  int bits = 0;
  for (char raw_c : input) {
    const unsigned char c = static_cast<unsigned char>(raw_c);
    if (std::isspace(c) != 0) {
      continue;
    }
    if (c == '=') {
      break;
    }
    const int val = decode_char(c);
    if (val < 0) {
      out->clear();
      return false;
    }
    buf = (buf << 6) | static_cast<uint32_t>(val);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out->push_back(static_cast<uint8_t>((buf >> bits) & 0xFFu));
    }
  }
  return true;
}

std::string DefaultAppVersion() {
#if defined(FLUTTER_VERSION)
  const std::string ver(FLUTTER_VERSION);
  if (!ver.empty()) {
    return ver;
  }
#endif
  return "3.0.0";
}

void DebugLog(const std::string& line) {
#if defined(_DEBUG)
  const std::wstring wline = Utf16FromUtf8("[PluginJsEngine] " + line + "\n");
  OutputDebugStringW(wline.c_str());
#else
  (void)line;
#endif
}

// ============================================================================
// Section 2: Zero-Exception JSON Value, Parser, Serializer & EncodableValue
// ============================================================================

void AppendJsonString(std::string* out, const std::string& s) {
  out->push_back('"');
  for (size_t i = 0; i < s.size(); ++i) {
    const unsigned char c = static_cast<unsigned char>(s[i]);
    switch (c) {
      case '"':
        out->append("\\\"");
        break;
      case '\\':
        out->append("\\\\");
        break;
      case '\b':
        out->append("\\b");
        break;
      case '\f':
        out->append("\\f");
        break;
      case '\n':
        out->append("\\n");
        break;
      case '\r':
        out->append("\\r");
        break;
      case '\t':
        out->append("\\t");
        break;
      default:
        if (c < 0x20u) {
          char esc[8];
          std::snprintf(esc, sizeof(esc), "\\u%04x", static_cast<unsigned>(c));
          out->append(esc);
        } else if (c == 0xE2u && i + 2 < s.size() &&
                   static_cast<unsigned char>(s[i + 1]) == 0x80u &&
                   (static_cast<unsigned char>(s[i + 2]) == 0xA8u ||
                    static_cast<unsigned char>(s[i + 2]) == 0xA9u)) {
          // Escape JS line/paragraph separators U+2028 / U+2029 safely.
          out->append(static_cast<unsigned char>(s[i + 2]) == 0xA8u
                          ? "\\u2028"
                          : "\\u2029");
          i += 2;
        } else {
          out->push_back(static_cast<char>(c));
        }
        break;
    }
  }
  out->push_back('"');
}

void AppendJsonDouble(std::string* out, double value) {
  if (!std::isfinite(value)) {
    out->append("null");
    return;
  }
  if (value == 0.0) {
    out->push_back('0');
    return;
  }
  char buf[64];
  const auto res = std::to_chars(buf, buf + sizeof(buf), value);
  if (res.ec == std::errc()) {
    out->append(buf, static_cast<size_t>(res.ptr - buf));
    return;
  }
  const int n = std::snprintf(buf, sizeof(buf), "%.17g", value);
  if (n > 0) {
    out->append(buf, static_cast<size_t>(n));
  } else {
    out->append("0");
  }
}

struct JsonValue {
  enum class Type { Null, Bool, Number, String, Array, Object };

  Type type = Type::Null;
  bool bool_val = false;
  double num_val = 0.0;
  std::string str_val;
  std::vector<JsonValue> arr_val;
  std::map<std::string, JsonValue> obj_val;

  static JsonValue MakeNull() { return JsonValue{}; }
  static JsonValue MakeBool(bool v) {
    JsonValue j;
    j.type = Type::Bool;
    j.bool_val = v;
    return j;
  }
  static JsonValue MakeNumber(double v) {
    JsonValue j;
    j.type = Type::Number;
    j.num_val = v;
    return j;
  }
  static JsonValue MakeInt(int64_t v) {
    JsonValue j;
    j.type = Type::Number;
    j.num_val = static_cast<double>(v);
    return j;
  }
  static JsonValue MakeString(std::string v) {
    JsonValue j;
    j.type = Type::String;
    j.str_val = std::move(v);
    return j;
  }
  static JsonValue MakeArray() {
    JsonValue j;
    j.type = Type::Array;
    return j;
  }
  static JsonValue MakeObject() {
    JsonValue j;
    j.type = Type::Object;
    return j;
  }

  const JsonValue* Find(const std::string& key) const {
    if (type != Type::Object) {
      return nullptr;
    }
    const auto it = obj_val.find(key);
    if (it == obj_val.end()) {
      return nullptr;
    }
    return &it->second;
  }
};

void SerializeJsonValue(const JsonValue& val, std::string* out) {
  switch (val.type) {
    case JsonValue::Type::Null:
      out->append("null");
      break;
    case JsonValue::Type::Bool:
      out->append(val.bool_val ? "true" : "false");
      break;
    case JsonValue::Type::Number:
      AppendJsonDouble(out, val.num_val);
      break;
    case JsonValue::Type::String:
      AppendJsonString(out, val.str_val);
      break;
    case JsonValue::Type::Array:
      out->push_back('[');
      for (size_t i = 0; i < val.arr_val.size(); ++i) {
        if (i > 0) out->push_back(',');
        SerializeJsonValue(val.arr_val[i], out);
      }
      out->push_back(']');
      break;
    case JsonValue::Type::Object: {
      out->push_back('{');
      bool first = true;
      for (const auto& kv : val.obj_val) {
        if (!first) out->push_back(',');
        first = false;
        AppendJsonString(out, kv.first);
        out->push_back(':');
        SerializeJsonValue(kv.second, out);
      }
      out->push_back('}');
      break;
    }
  }
}

std::string SerializeJsonValue(const JsonValue& val) {
  std::string out;
  out.reserve(128);
  SerializeJsonValue(val, &out);
  return out;
}

class JsonParser {
 public:
  explicit JsonParser(const std::string& src) : src_(src) {}

  bool Parse(JsonValue* out) {
    if (out == nullptr) {
      return false;
    }
    SkipWs();
    if (!ParseValue(out, 0)) {
      return false;
    }
    SkipWs();
    return pos_ == src_.size();
  }

 private:
  static constexpr int kMaxDepth = 64;

  void SkipWs() {
    while (pos_ < src_.size()) {
      const char c = src_[pos_];
      if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
        ++pos_;
      } else {
        break;
      }
    }
  }

  static void AppendUtf8CodePoint(std::string* out, uint32_t cp) {
    if (cp <= 0x7Fu) {
      out->push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FFu) {
      out->push_back(static_cast<char>(0xC0u | (cp >> 6)));
      out->push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else if (cp <= 0xFFFFu) {
      out->push_back(static_cast<char>(0xE0u | (cp >> 12)));
      out->push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
      out->push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else if (cp <= 0x10FFFFu) {
      out->push_back(static_cast<char>(0xF0u | (cp >> 18)));
      out->push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
      out->push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
      out->push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
    } else {
      out->append("\xEF\xBF\xBD");
    }
  }

  bool ParseHex4(uint32_t* out) {
    if (pos_ + 4 > src_.size()) {
      return false;
    }
    uint32_t v = 0;
    for (int i = 0; i < 4; ++i) {
      const char c = src_[pos_++];
      v <<= 4;
      if (c >= '0' && c <= '9') {
        v |= static_cast<uint32_t>(c - '0');
      } else if (c >= 'a' && c <= 'f') {
        v |= static_cast<uint32_t>(10 + (c - 'a'));
      } else if (c >= 'A' && c <= 'F') {
        v |= static_cast<uint32_t>(10 + (c - 'A'));
      } else {
        return false;
      }
    }
    *out = v;
    return true;
  }

  bool ParseString(std::string* out) {
    if (pos_ >= src_.size() || src_[pos_] != '"') {
      return false;
    }
    ++pos_;
    out->clear();
    while (pos_ < src_.size()) {
      const char c = src_[pos_++];
      if (c == '"') {
        return true;
      }
      if (static_cast<unsigned char>(c) < 0x20u) {
        return false;
      }
      if (c != '\\') {
        out->push_back(c);
        continue;
      }
      if (pos_ >= src_.size()) {
        return false;
      }
      const char esc = src_[pos_++];
      switch (esc) {
        case '"':
          out->push_back('"');
          break;
        case '\\':
          out->push_back('\\');
          break;
        case '/':
          out->push_back('/');
          break;
        case 'b':
          out->push_back('\b');
          break;
        case 'f':
          out->push_back('\f');
          break;
        case 'n':
          out->push_back('\n');
          break;
        case 'r':
          out->push_back('\r');
          break;
        case 't':
          out->push_back('\t');
          break;
        case 'u': {
          uint32_t code = 0;
          if (!ParseHex4(&code)) {
            return false;
          }
          if (code >= 0xD800u && code <= 0xDBFFu && pos_ + 2 <= src_.size() &&
              src_[pos_] == '\\' && src_[pos_ + 1] == 'u') {
            const size_t saved = pos_;
            pos_ += 2;
            uint32_t low = 0;
            if (ParseHex4(&low) && low >= 0xDC00u && low <= 0xDFFFu) {
              const uint32_t combined =
                  0x10000u + (((code - 0xD800u) << 10) | (low - 0xDC00u));
              AppendUtf8CodePoint(out, combined);
            } else {
              pos_ = saved;
              AppendUtf8CodePoint(out, 0xFFFDu);
            }
          } else {
            AppendUtf8CodePoint(out, code);
          }
          break;
        }
        default:
          return false;
      }
    }
    return false;
  }

  bool ParseNumber(double* out) {
    const size_t start = pos_;
    if (pos_ < src_.size() && src_[pos_] == '-') {
      ++pos_;
    }
    if (pos_ >= src_.size()) {
      return false;
    }
    if (src_[pos_] == '0') {
      ++pos_;
    } else if (src_[pos_] >= '1' && src_[pos_] <= '9') {
      while (pos_ < src_.size() && src_[pos_] >= '0' && src_[pos_] <= '9') {
        ++pos_;
      }
    } else {
      return false;
    }
    if (pos_ < src_.size() && src_[pos_] == '.') {
      ++pos_;
      if (pos_ >= src_.size() || src_[pos_] < '0' || src_[pos_] > '9') {
        return false;
      }
      while (pos_ < src_.size() && src_[pos_] >= '0' && src_[pos_] <= '9') {
        ++pos_;
      }
    }
    if (pos_ < src_.size() && (src_[pos_] == 'e' || src_[pos_] == 'E')) {
      ++pos_;
      if (pos_ < src_.size() && (src_[pos_] == '+' || src_[pos_] == '-')) {
        ++pos_;
      }
      if (pos_ >= src_.size() || src_[pos_] < '0' || src_[pos_] > '9') {
        return false;
      }
      while (pos_ < src_.size() && src_[pos_] >= '0' && src_[pos_] <= '9') {
        ++pos_;
      }
    }
    double val = 0.0;
    const auto res =
        std::from_chars(src_.data() + start, src_.data() + pos_, val);
    if (res.ec != std::errc() || res.ptr != src_.data() + pos_ ||
        !std::isfinite(val)) {
      return false;
    }
    *out = val;
    return true;
  }

  bool ParseValue(JsonValue* out, int depth) {
    if (depth > kMaxDepth || pos_ >= src_.size()) {
      return false;
    }
    const char c = src_[pos_];
    if (c == 'n') {
      if (src_.compare(pos_, 4, "null") == 0) {
        pos_ += 4;
        *out = JsonValue::MakeNull();
        return true;
      }
      return false;
    }
    if (c == 't') {
      if (src_.compare(pos_, 4, "true") == 0) {
        pos_ += 4;
        *out = JsonValue::MakeBool(true);
        return true;
      }
      return false;
    }
    if (c == 'f') {
      if (src_.compare(pos_, 5, "false") == 0) {
        pos_ += 5;
        *out = JsonValue::MakeBool(false);
        return true;
      }
      return false;
    }
    if (c == '"') {
      std::string s;
      if (!ParseString(&s)) {
        return false;
      }
      *out = JsonValue::MakeString(std::move(s));
      return true;
    }
    if (c == '-' || (c >= '0' && c <= '9')) {
      double num = 0.0;
      if (!ParseNumber(&num)) {
        return false;
      }
      *out = JsonValue::MakeNumber(num);
      return true;
    }
    if (c == '[') {
      ++pos_;
      *out = JsonValue::MakeArray();
      SkipWs();
      if (pos_ < src_.size() && src_[pos_] == ']') {
        ++pos_;
        return true;
      }
      for (;;) {
        SkipWs();
        JsonValue elem;
        if (!ParseValue(&elem, depth + 1)) {
          return false;
        }
        out->arr_val.push_back(std::move(elem));
        SkipWs();
        if (pos_ >= src_.size()) {
          return false;
        }
        if (src_[pos_] == ']') {
          ++pos_;
          return true;
        }
        if (src_[pos_] != ',') {
          return false;
        }
        ++pos_;
      }
    }
    if (c == '{') {
      ++pos_;
      *out = JsonValue::MakeObject();
      SkipWs();
      if (pos_ < src_.size() && src_[pos_] == '}') {
        ++pos_;
        return true;
      }
      for (;;) {
        SkipWs();
        std::string key;
        if (!ParseString(&key)) {
          return false;
        }
        SkipWs();
        if (pos_ >= src_.size() || src_[pos_] != ':') {
          return false;
        }
        ++pos_;
        SkipWs();
        JsonValue val;
        if (!ParseValue(&val, depth + 1)) {
          return false;
        }
        out->obj_val[std::move(key)] = std::move(val);
        SkipWs();
        if (pos_ >= src_.size()) {
          return false;
        }
        if (src_[pos_] == '}') {
          ++pos_;
          return true;
        }
        if (src_[pos_] != ',') {
          return false;
        }
        ++pos_;
      }
    }
    return false;
  }

  const std::string& src_;
  size_t pos_ = 0;
};

bool ParseJson(const std::string& src, JsonValue* out) {
  JsonParser parser(src);
  return parser.Parse(out);
}

std::string EncodableKeyToString(const flutter::EncodableValue& key) {
  if (const auto* s = std::get_if<std::string>(&key)) {
    return *s;
  }
  if (const auto* i32 = std::get_if<int32_t>(&key)) {
    return std::to_string(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(&key)) {
    return std::to_string(*i64);
  }
  if (const auto* b = std::get_if<bool>(&key)) {
    return *b ? "true" : "false";
  }
  if (const auto* d = std::get_if<double>(&key)) {
    std::string s;
    AppendJsonDouble(&s, *d);
    return s;
  }
  return std::string();
}

void AppendEncodableAsJson(std::string* out,
                           const flutter::EncodableValue* value,
                           int depth = 0) {
  if (value == nullptr || value->IsNull() || depth > 64) {
    out->append("null");
    return;
  }
  if (const auto* b = std::get_if<bool>(value)) {
    out->append(*b ? "true" : "false");
    return;
  }
  if (const auto* i32 = std::get_if<int32_t>(value)) {
    out->append(std::to_string(*i32));
    return;
  }
  if (const auto* i64 = std::get_if<int64_t>(value)) {
    out->append(std::to_string(*i64));
    return;
  }
  if (const auto* d = std::get_if<double>(value)) {
    AppendJsonDouble(out, *d);
    return;
  }
  if (const auto* s = std::get_if<std::string>(value)) {
    AppendJsonString(out, *s);
    return;
  }
  if (const auto* u8 = std::get_if<std::vector<uint8_t>>(value)) {
    out->push_back('[');
    for (size_t i = 0; i < u8->size(); ++i) {
      if (i > 0) out->push_back(',');
      out->append(std::to_string(static_cast<unsigned>((*u8)[i])));
    }
    out->push_back(']');
    return;
  }
  if (const auto* vi32 = std::get_if<std::vector<int32_t>>(value)) {
    out->push_back('[');
    for (size_t i = 0; i < vi32->size(); ++i) {
      if (i > 0) out->push_back(',');
      out->append(std::to_string((*vi32)[i]));
    }
    out->push_back(']');
    return;
  }
  if (const auto* vi64 = std::get_if<std::vector<int64_t>>(value)) {
    out->push_back('[');
    for (size_t i = 0; i < vi64->size(); ++i) {
      if (i > 0) out->push_back(',');
      out->append(std::to_string((*vi64)[i]));
    }
    out->push_back(']');
    return;
  }
  if (const auto* vf = std::get_if<std::vector<float>>(value)) {
    out->push_back('[');
    for (size_t i = 0; i < vf->size(); ++i) {
      if (i > 0) out->push_back(',');
      AppendJsonDouble(out, static_cast<double>((*vf)[i]));
    }
    out->push_back(']');
    return;
  }
  if (const auto* vd = std::get_if<std::vector<double>>(value)) {
    out->push_back('[');
    for (size_t i = 0; i < vd->size(); ++i) {
      if (i > 0) out->push_back(',');
      AppendJsonDouble(out, (*vd)[i]);
    }
    out->push_back(']');
    return;
  }
  if (const auto* list = std::get_if<flutter::EncodableList>(value)) {
    out->push_back('[');
    for (size_t i = 0; i < list->size(); ++i) {
      if (i > 0) out->push_back(',');
      AppendEncodableAsJson(out, &(*list)[i], depth + 1);
    }
    out->push_back(']');
    return;
  }
  if (const auto* map = std::get_if<flutter::EncodableMap>(value)) {
    out->push_back('{');
    bool first = true;
    for (const auto& entry : *map) {
      if (entry.first.IsNull()) {
        continue;
      }
      if (!first) out->push_back(',');
      first = false;
      AppendJsonString(out, EncodableKeyToString(entry.first));
      out->push_back(':');
      AppendEncodableAsJson(out, &entry.second, depth + 1);
    }
    out->push_back('}');
    return;
  }
  out->append("null");
}

std::string EncodableValueToJson(const flutter::EncodableValue* value) {
  std::string out;
  out.reserve(64);
  AppendEncodableAsJson(&out, value);
  return out;
}

const flutter::EncodableMap* AsEncodableMap(
    const flutter::EncodableValue* value) {
  if (value == nullptr) {
    return nullptr;
  }
  return std::get_if<flutter::EncodableMap>(value);
}

const flutter::EncodableValue* FindArg(const flutter::EncodableMap* map,
                                       const char* key) {
  if (map == nullptr) {
    return nullptr;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return nullptr;
  }
  return &it->second;
}

std::string GetStringArg(const flutter::EncodableMap* map,
                         const char* key,
                         const std::string& fallback = std::string()) {
  const auto* v = FindArg(map, key);
  if (v == nullptr) {
    return fallback;
  }
  if (const auto* s = std::get_if<std::string>(v)) {
    return *s;
  }
  return fallback;
}

bool GetBoolArg(const flutter::EncodableMap* map,
                const char* key,
                bool fallback) {
  const auto* v = FindArg(map, key);
  if (v == nullptr) {
    return fallback;
  }
  if (const auto* b = std::get_if<bool>(v)) {
    return *b;
  }
  return fallback;
}

int64_t GetIntArg(const flutter::EncodableMap* map,
                  const char* key,
                  int64_t fallback) {
  const auto* v = FindArg(map, key);
  if (v == nullptr) {
    return fallback;
  }
  const std::optional<int64_t> iv = v->TryGetLongValue();
  if (iv.has_value()) {
    return *iv;
  }
  if (const auto* d = std::get_if<double>(v)) {
    if (std::isfinite(*d)) {
      return static_cast<int64_t>(*d);
    }
  }
  return fallback;
}

double GetDoubleArg(const flutter::EncodableMap* map,
                    const char* key,
                    double fallback) {
  const auto* v = FindArg(map, key);
  if (v == nullptr) {
    return fallback;
  }
  if (const auto* d = std::get_if<double>(v)) {
    return std::isfinite(*d) ? *d : fallback;
  }
  const std::optional<int64_t> iv = v->TryGetLongValue();
  if (iv.has_value()) {
    return static_cast<double>(*iv);
  }
  return fallback;
}

std::string EncodeSnapshotField(const flutter::EncodableValue* value,
                                const std::string& fallback) {
  if (value == nullptr || value->IsNull()) {
    return fallback;
  }
  if (const auto* s = std::get_if<std::string>(value)) {
    const std::string trimmed = TrimAscii(*s);
    return trimmed.empty() ? fallback : trimmed;
  }
  return EncodableValueToJson(value);
}

// Helper to build a flat JSON object string from pre-encoded key/JSON pairs.
class JsonObjectBuilder {
 public:
  JsonObjectBuilder() { buf_.push_back('{'); }

  void AddString(const char* key, const std::string& val) {
    AddKey(key);
    AppendJsonString(&buf_, val);
  }

  void AddRawJson(const char* key, const std::string& raw_json) {
    AddKey(key);
    buf_.append(raw_json.empty() ? "null" : raw_json);
  }

  void AddInt(const char* key, int64_t val) {
    AddKey(key);
    buf_.append(std::to_string(val));
  }

  void AddDouble(const char* key, double val) {
    AddKey(key);
    AppendJsonDouble(&buf_, val);
  }

  void AddEncodable(const char* key,
                    const flutter::EncodableValue* val,
                    const char* default_json) {
    AddKey(key);
    if (val == nullptr || val->IsNull()) {
      buf_.append(default_json);
    } else {
      AppendEncodableAsJson(&buf_, val);
    }
  }

  std::string Finish() {
    buf_.push_back('}');
    return std::move(buf_);
  }

 private:
  void AddKey(const char* key) {
    if (!first_) {
      buf_.push_back(',');
    }
    first_ = false;
    AppendJsonString(&buf_, key);
    buf_.push_back(':');
  }

  std::string buf_;
  bool first_ = true;
};

// ============================================================================
// Section 3: Windows CNG BCrypt Crypto (`bcrypt.lib`)
// ============================================================================

std::string ComputeCngHashHex(LPCWSTR alg_id, const std::string& text) {
  if (text.size() > static_cast<size_t>(std::numeric_limits<ULONG>::max())) {
    return std::string();
  }
  BCRYPT_ALG_HANDLE h_alg = nullptr;
  BCRYPT_HASH_HANDLE h_hash = nullptr;
  std::string result;

  if (!BCRYPT_SUCCESS(BCryptOpenAlgorithmProvider(&h_alg, alg_id, nullptr, 0))) {
    return result;
  }

  DWORD obj_len = 0;
  DWORD hash_len = 0;
  DWORD cb_data = 0;
  if (BCRYPT_SUCCESS(BCryptGetProperty(
          h_alg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PUCHAR>(&obj_len),
          sizeof(obj_len), &cb_data, 0)) &&
      BCRYPT_SUCCESS(BCryptGetProperty(
          h_alg, BCRYPT_HASH_LENGTH, reinterpret_cast<PUCHAR>(&hash_len),
          sizeof(hash_len), &cb_data, 0)) &&
      obj_len > 0 && hash_len > 0) {
    std::vector<uint8_t> hash_obj(obj_len);
    std::vector<uint8_t> digest(hash_len);

    if (BCRYPT_SUCCESS(BCryptCreateHash(
            h_alg, &h_hash, hash_obj.data(), obj_len, nullptr, 0, 0))) {
      uint8_t dummy = 0;
      PUCHAR data_ptr = text.empty()
                            ? &dummy
                            : reinterpret_cast<PUCHAR>(
                                  const_cast<char*>(text.data()));
      const ULONG data_len = static_cast<ULONG>(text.size());
      if (BCRYPT_SUCCESS(BCryptHashData(h_hash, data_ptr, data_len, 0)) &&
          BCRYPT_SUCCESS(BCryptFinishHash(h_hash, digest.data(), hash_len, 0))) {
        result = BytesToHex(digest.data(), digest.size(), false);
      }
      BCryptDestroyHash(h_hash);
    }
  }

  BCryptCloseAlgorithmProvider(h_alg, 0);
  return result;
}

std::vector<uint8_t> NormalizeAesKeyBytes(const std::string& key,
                                          size_t target_len) {
  if (target_len == 0) {
    // Match Kotlin's aes128EcbHexSync: keep 16/24/32 verbatim, else pad/truncate to 16.
    if (key.size() == 16 || key.size() == 24 || key.size() == 32) {
      return std::vector<uint8_t>(key.begin(), key.end());
    }
    target_len = 16;
  }
  std::vector<uint8_t> out(target_len, 0);
  const size_t copy_len = std::min(key.size(), target_len);
  if (copy_len > 0) {
    std::memcpy(out.data(), key.data(), copy_len);
  }
  return out;
}

bool CngAesTransform(bool encrypt,
                     const uint8_t* input,
                     size_t input_len,
                     const std::vector<uint8_t>& key_bytes,
                     bool use_cbc,
                     const std::vector<uint8_t>& iv_bytes,
                     std::vector<uint8_t>* output) {
  if (output == nullptr ||
      input_len > static_cast<size_t>(std::numeric_limits<ULONG>::max())) {
    return false;
  }
  output->clear();

  BCRYPT_ALG_HANDLE h_alg = nullptr;
  BCRYPT_KEY_HANDLE h_key = nullptr;
  bool ok = false;

  if (!BCRYPT_SUCCESS(BCryptOpenAlgorithmProvider(
          &h_alg, BCRYPT_AES_ALGORITHM, nullptr, 0))) {
    return false;
  }

  const wchar_t* mode_str =
      use_cbc ? BCRYPT_CHAIN_MODE_CBC : BCRYPT_CHAIN_MODE_ECB;
  const ULONG mode_bytes = static_cast<ULONG>((std::wcslen(mode_str) + 1) *
                                              sizeof(wchar_t));
  DWORD key_obj_len = 0;
  DWORD cb_data = 0;

  if (BCRYPT_SUCCESS(BCryptSetProperty(
          h_alg, BCRYPT_CHAINING_MODE,
          reinterpret_cast<PUCHAR>(const_cast<wchar_t*>(mode_str)), mode_bytes,
          0)) &&
      BCRYPT_SUCCESS(BCryptGetProperty(
          h_alg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PUCHAR>(&key_obj_len),
          sizeof(key_obj_len), &cb_data, 0)) &&
      key_obj_len > 0) {
    std::vector<uint8_t> key_obj(key_obj_len);
    if (BCRYPT_SUCCESS(BCryptGenerateSymmetricKey(
            h_alg, &h_key, key_obj.data(), key_obj_len,
            const_cast<PUCHAR>(key_bytes.data()),
            static_cast<ULONG>(key_bytes.size()), 0))) {
      std::vector<uint8_t> iv_copy;
      PUCHAR iv_ptr = nullptr;
      ULONG iv_len = 0;
      if (use_cbc) {
        iv_copy.assign(16, 0);
        const size_t n = std::min<size_t>(iv_bytes.size(), 16);
        if (n > 0) {
          std::memcpy(iv_copy.data(), iv_bytes.data(), n);
        }
        iv_ptr = iv_copy.data();
        iv_len = 16;
      }

      uint8_t dummy = 0;
      PUCHAR in_ptr = (input == nullptr || input_len == 0)
                          ? &dummy
                          : const_cast<PUCHAR>(input);
      const ULONG in_len = static_cast<ULONG>(input_len);
      ULONG out_len = 0;

      // Query required output buffer size.
      std::vector<uint8_t> iv_query = iv_copy;
      PUCHAR iv_q_ptr = use_cbc ? iv_query.data() : nullptr;
      const NTSTATUS st_size =
          encrypt ? BCryptEncrypt(h_key, in_ptr, in_len, nullptr, iv_q_ptr,
                                  iv_len, nullptr, 0, &out_len,
                                  BCRYPT_BLOCK_PADDING)
                  : BCryptDecrypt(h_key, in_ptr, in_len, nullptr, iv_q_ptr,
                                  iv_len, nullptr, 0, &out_len,
                                  BCRYPT_BLOCK_PADDING);
      if (BCRYPT_SUCCESS(st_size)) {
        output->resize(out_len);
        PUCHAR out_ptr = output->empty() ? &dummy : output->data();
        ULONG written = 0;
        const NTSTATUS st_run =
            encrypt ? BCryptEncrypt(h_key, in_ptr, in_len, nullptr, iv_ptr,
                                    iv_len, out_ptr, out_len, &written,
                                    BCRYPT_BLOCK_PADDING)
                    : BCryptDecrypt(h_key, in_ptr, in_len, nullptr, iv_ptr,
                                    iv_len, out_ptr, out_len, &written,
                                    BCRYPT_BLOCK_PADDING);
        if (BCRYPT_SUCCESS(st_run)) {
          output->resize(written);
          ok = true;
        }
      }
      BCryptDestroyKey(h_key);
    }
  }

  BCryptCloseAlgorithmProvider(h_alg, 0);
  if (!ok) {
    output->clear();
  }
  return ok;
}

std::string Aes128EcbHex(const std::string& plain_text,
                         const std::string& key) {
  const std::vector<uint8_t> key_bytes = NormalizeAesKeyBytes(key, 0);
  std::vector<uint8_t> encrypted;
  if (!CngAesTransform(
          true, reinterpret_cast<const uint8_t*>(plain_text.data()),
          plain_text.size(), key_bytes, false, {}, &encrypted)) {
    return std::string();
  }
  return BytesToHex(encrypted.data(), encrypted.size(), true);
}

void ParseAesMode(const std::string& raw_mode,
                  size_t* key_size_out,
                  bool* use_cbc_out) {
  const std::string mode = ToLowerAscii(TrimAscii(raw_mode));
  *use_cbc_out = (mode.find("cbc") != std::string::npos);
  if (mode.find("256") != std::string::npos) {
    *key_size_out = 32;
  } else if (mode.find("192") != std::string::npos) {
    *key_size_out = 24;
  } else if (mode.find("128") != std::string::npos) {
    *key_size_out = 16;
  } else {
    *key_size_out = 0;
  }
}

std::string AesEncryptString(const std::string& plain_text,
                             const std::string& key,
                             const std::string& mode,
                             const std::string& iv,
                             const std::string& output_encoding) {
  size_t key_size = 0;
  bool use_cbc = false;
  ParseAesMode(mode, &key_size, &use_cbc);
  const std::vector<uint8_t> key_bytes = NormalizeAesKeyBytes(key, key_size);
  const std::vector<uint8_t> iv_bytes(iv.begin(), iv.end());
  std::vector<uint8_t> encrypted;
  if (!CngAesTransform(
          true, reinterpret_cast<const uint8_t*>(plain_text.data()),
          plain_text.size(), key_bytes, use_cbc, iv_bytes, &encrypted)) {
    return std::string();
  }
  const std::string enc = ToLowerAscii(TrimAscii(output_encoding));
  if (enc == "base64") {
    return Base64Encode(encrypted.data(), encrypted.size());
  }
  return BytesToHex(encrypted.data(), encrypted.size(), enc != "hex_lower");
}

std::string AesDecryptString(const std::string& cipher_text,
                             const std::string& key,
                             const std::string& mode,
                             const std::string& iv,
                             const std::string& input_encoding) {
  size_t key_size = 0;
  bool use_cbc = false;
  ParseAesMode(mode, &key_size, &use_cbc);
  const std::vector<uint8_t> key_bytes = NormalizeAesKeyBytes(key, key_size);
  const std::vector<uint8_t> iv_bytes(iv.begin(), iv.end());
  std::vector<uint8_t> cipher_bytes;
  const std::string enc = ToLowerAscii(TrimAscii(input_encoding));
  bool decoded = false;
  if (enc == "base64") {
    decoded = Base64Decode(cipher_text, &cipher_bytes);
  } else {
    decoded = HexToBytes(cipher_text, &cipher_bytes);
  }
  if (!decoded) {
    return std::string();
  }
  std::vector<uint8_t> plain;
  if (!CngAesTransform(false, cipher_bytes.data(), cipher_bytes.size(),
                       key_bytes, use_cbc, iv_bytes, &plain)) {
    return std::string();
  }
  return std::string(reinterpret_cast<const char*>(plain.data()), plain.size());
}

// ============================================================================
// Section 4: Persistent Atomic KV Storage (`%APPDATA%\MELUNE\store\plugins_kv\`)
// ============================================================================

std::wstring GetEnvVarW(const wchar_t* name) {
  const DWORD needed = GetEnvironmentVariableW(name, nullptr, 0);
  if (needed == 0) {
    return std::wstring();
  }
  std::wstring buf(needed, L'\0');
  const DWORD written = GetEnvironmentVariableW(name, buf.data(), needed);
  if (written == 0 || written >= needed) {
    return std::wstring();
  }
  buf.resize(written);
  return buf;
}

void EnsureDirectoryRecursive(const std::wstring& dir_path) {
  if (dir_path.empty()) {
    return;
  }
  size_t pos = 0;
  if (dir_path.size() >= 3 && dir_path[1] == L':' &&
      (dir_path[2] == L'\\' || dir_path[2] == L'/')) {
    pos = 3;
  }
  while (pos < dir_path.size()) {
    const size_t sep = dir_path.find_first_of(L"\\/", pos);
    const std::wstring sub =
        (sep == std::wstring::npos) ? dir_path : dir_path.substr(0, sep);
    if (!sub.empty()) {
      CreateDirectoryW(sub.c_str(), nullptr);
    }
    if (sep == std::wstring::npos) {
      break;
    }
    pos = sep + 1;
  }
}

bool ReadWholeFileW(const std::wstring& path, std::string* out) {
  if (out == nullptr) {
    return false;
  }
  out->clear();
  HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                         OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER file_size{};
  bool ok = false;
  if (GetFileSizeEx(h, &file_size) && file_size.QuadPart >= 0 &&
      file_size.QuadPart <= 16LL * 1024LL * 1024LL) {
    const size_t sz = static_cast<size_t>(file_size.QuadPart);
    out->resize(sz);
    size_t total = 0;
    ok = true;
    while (total < sz) {
      const DWORD chunk = static_cast<DWORD>(
          std::min<size_t>(sz - total, 1024u * 1024u));
      DWORD read_bytes = 0;
      if (!ReadFile(h, out->data() + total, chunk, &read_bytes, nullptr)) {
        ok = false;
        break;
      }
      if (read_bytes == 0) {
        out->resize(total);
        break;
      }
      total += read_bytes;
    }
  }
  CloseHandle(h);
  if (!ok) {
    out->clear();
  }
  return ok;
}

bool WriteWholeFileAtomicW(const std::wstring& path, const std::string& data) {
  const std::wstring tmp_path = path + L".tmp";
  HANDLE h = CreateFileW(tmp_path.c_str(), GENERIC_WRITE, 0, nullptr,
                         CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    return false;
  }
  bool ok = true;
  size_t total = 0;
  while (total < data.size()) {
    const DWORD chunk = static_cast<DWORD>(
        std::min<size_t>(data.size() - total, 1024u * 1024u));
    DWORD written = 0;
    if (!WriteFile(h, data.data() + total, chunk, &written, nullptr) ||
        written == 0) {
      ok = false;
      break;
    }
    total += written;
  }
  if (ok) {
    FlushFileBuffers(h);
  }
  CloseHandle(h);
  if (!ok) {
    DeleteFileW(tmp_path.c_str());
    return false;
  }
  if (!MoveFileExW(tmp_path.c_str(), path.c_str(),
                   MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    DeleteFileW(tmp_path.c_str());
    return false;
  }
  return true;
}

class PluginKvStore {
 public:
  PluginKvStore() {
    std::wstring base = GetEnvVarW(L"APPDATA");
    if (base.empty()) {
      base = GetEnvVarW(L"LOCALAPPDATA");
    }
    if (base.empty()) {
      wchar_t tmp[MAX_PATH] = {0};
      const DWORD n = GetTempPathW(MAX_PATH, tmp);
      if (n > 0 && n < MAX_PATH) {
        base.assign(tmp, n);
      }
    }
    while (!base.empty() && (base.back() == L'\\' || base.back() == L'/')) {
      base.pop_back();
    }
    if (!base.empty()) {
      base_dir_ = base + L"\\MELUNE\\store\\plugins_kv";
      EnsureDirectoryRecursive(base_dir_);
    }
  }

  std::optional<std::string> Get(const std::string& plugin_id,
                                 const std::string& key) {
    std::lock_guard<std::mutex> lock(mu_);
    auto& map = LoadPluginMapLocked(plugin_id);
    const auto it = map.find(key);
    if (it == map.end()) {
      return std::nullopt;
    }
    return it->second;
  }

  void Set(const std::string& plugin_id,
           const std::string& key,
           const std::string& value) {
    std::lock_guard<std::mutex> lock(mu_);
    auto& map = LoadPluginMapLocked(plugin_id);
    map[key] = value;
    SavePluginMapLocked(plugin_id, map);
  }

  void Remove(const std::string& plugin_id, const std::string& key) {
    std::lock_guard<std::mutex> lock(mu_);
    auto& map = LoadPluginMapLocked(plugin_id);
    const auto it = map.find(key);
    if (it != map.end()) {
      map.erase(it);
      SavePluginMapLocked(plugin_id, map);
    }
  }

  std::vector<std::string> Keys(const std::string& plugin_id) {
    std::lock_guard<std::mutex> lock(mu_);
    auto& map = LoadPluginMapLocked(plugin_id);
    std::vector<std::string> out;
    out.reserve(map.size());
    for (const auto& kv : map) {
      out.push_back(kv.first);
    }
    return out;
  }

 private:
  static std::string SanitizePluginId(const std::string& raw) {
    std::string out;
    out.reserve(raw.size());
    for (char c : raw) {
      const unsigned char uc = static_cast<unsigned char>(c);
      if (std::isalnum(uc) != 0 || c == '.' || c == '_' || c == '-') {
        out.push_back(c);
      } else {
        out.push_back('_');
      }
    }
    if (out.empty() || out == "." || out == "..") {
      return "_default";
    }
    return out;
  }

  std::wstring FilePathFor(const std::string& safe_id) const {
    if (base_dir_.empty()) {
      return std::wstring();
    }
    return base_dir_ + L"\\" + Utf16FromUtf8(safe_id) + L".json";
  }

  std::map<std::string, std::string>& LoadPluginMapLocked(
      const std::string& plugin_id) {
    const std::string safe_id = SanitizePluginId(plugin_id);
    const auto it = cache_.find(safe_id);
    if (it != cache_.end()) {
      return it->second;
    }
    std::map<std::string, std::string> loaded;
    const std::wstring path = FilePathFor(safe_id);
    std::string content;
    if (!path.empty() && ReadWholeFileW(path, &content) && !content.empty()) {
      JsonValue root;
      if (ParseJson(content, &root) && root.type == JsonValue::Type::Object) {
        for (const auto& kv : root.obj_val) {
          if (kv.second.type == JsonValue::Type::String) {
            loaded[kv.first] = kv.second.str_val;
          } else {
            loaded[kv.first] = SerializeJsonValue(kv.second);
          }
        }
      }
    }
    auto inserted = cache_.emplace(safe_id, std::move(loaded));
    return inserted.first->second;
  }

  void SavePluginMapLocked(const std::string& plugin_id,
                           const std::map<std::string, std::string>& map) {
    if (base_dir_.empty()) {
      return;
    }
    EnsureDirectoryRecursive(base_dir_);
    const std::string safe_id = SanitizePluginId(plugin_id);
    const std::wstring path = FilePathFor(safe_id);
    JsonValue obj = JsonValue::MakeObject();
    for (const auto& kv : map) {
      obj.obj_val[kv.first] = JsonValue::MakeString(kv.second);
    }
    WriteWholeFileAtomicW(path, SerializeJsonValue(obj));
  }

  std::mutex mu_;
  std::wstring base_dir_;
  std::unordered_map<std::string, std::map<std::string, std::string>> cache_;
};

// ============================================================================
// Section 5: WinHTTP CORS-Free Network Client (`winhttp.lib`)
// ============================================================================

class ScopedWinHttpHandle {
 public:
  explicit ScopedWinHttpHandle(HINTERNET h = nullptr) : handle_(h) {}
  ~ScopedWinHttpHandle() { Reset(); }

  ScopedWinHttpHandle(const ScopedWinHttpHandle&) = delete;
  ScopedWinHttpHandle& operator=(const ScopedWinHttpHandle&) = delete;

  void Reset(HINTERNET h = nullptr) {
    if (handle_ != nullptr) {
      WinHttpCloseHandle(handle_);
    }
    handle_ = h;
  }

  HINTERNET get() const { return handle_; }
  explicit operator bool() const { return handle_ != nullptr; }

 private:
  HINTERNET handle_ = nullptr;
};

struct ParsedHttpUrl {
  bool is_https = false;
  std::wstring host;
  INTERNET_PORT port = INTERNET_DEFAULT_HTTP_PORT;
  std::wstring path_and_query;
};

bool ParseHttpUrl(const std::string& raw_url, ParsedHttpUrl* out) {
  const std::string trimmed = TrimAscii(raw_url);
  if (trimmed.empty() || out == nullptr) {
    return false;
  }
  const std::wstring wide = Utf16FromUtf8(trimmed);
  if (wide.empty()) {
    return false;
  }

  URL_COMPONENTSW comps{};
  comps.dwStructSize = sizeof(comps);
  comps.dwSchemeLength = static_cast<DWORD>(-1);
  comps.dwHostNameLength = static_cast<DWORD>(-1);
  comps.dwUrlPathLength = static_cast<DWORD>(-1);
  comps.dwExtraInfoLength = static_cast<DWORD>(-1);

  if (!WinHttpCrackUrl(wide.c_str(), static_cast<DWORD>(wide.size()), 0,
                       &comps)) {
    return false;
  }
  if (comps.nScheme != INTERNET_SCHEME_HTTP &&
      comps.nScheme != INTERNET_SCHEME_HTTPS) {
    return false;
  }
  if (comps.lpszHostName == nullptr || comps.dwHostNameLength == 0) {
    return false;
  }

  out->is_https = (comps.nScheme == INTERNET_SCHEME_HTTPS);
  out->host.assign(comps.lpszHostName, comps.dwHostNameLength);
  out->port = comps.nPort;
  out->path_and_query.clear();
  if (comps.lpszUrlPath != nullptr && comps.dwUrlPathLength > 0) {
    out->path_and_query.append(comps.lpszUrlPath, comps.dwUrlPathLength);
  } else {
    out->path_and_query = L"/";
  }
  if (comps.lpszExtraInfo != nullptr && comps.dwExtraInfoLength > 0) {
    out->path_and_query.append(comps.lpszExtraInfo, comps.dwExtraInfoLength);
  }
  return true;
}

std::string FormatWinHttpError(DWORD err) {
  switch (err) {
    case ERROR_WINHTTP_TIMEOUT:
      return "HTTP request timed out";
    case ERROR_WINHTTP_NAME_NOT_RESOLVED:
      return "DNS resolution failed";
    case ERROR_WINHTTP_CANNOT_CONNECT:
      return "Unable to connect to remote host";
    case ERROR_WINHTTP_CONNECTION_ERROR:
      return "Connection reset or aborted";
    case ERROR_WINHTTP_SECURE_FAILURE:
      return "TLS/SSL handshake failed";
    default: {
      char buf[64];
      std::snprintf(buf, sizeof(buf), "WinHTTP error (%lu)",
                    static_cast<unsigned long>(err));
      return std::string(buf);
    }
  }
}

bool IsTransientWinHttpError(DWORD err) {
  return err == ERROR_WINHTTP_CONNECTION_ERROR ||
         err == ERROR_WINHTTP_INCORRECT_HANDLE_STATE ||
         err == ERROR_WINHTTP_RESEND_REQUEST;
}

int ClampInt(int val, int lo, int hi) {
  if (val < lo) return lo;
  if (val > hi) return hi;
  return val;
}

int ReadOptInt(const JsonValue& obj, const char* key, int fallback) {
  const JsonValue* v = obj.Find(key);
  if (v == nullptr || v->type != JsonValue::Type::Number) {
    return fallback;
  }
  return static_cast<int>(v->num_val);
}

std::string ExecuteWinHttpRequest(const std::string& options_json) {
  auto make_error = [](const std::string& msg) -> std::string {
    JsonValue reply = JsonValue::MakeObject();
    reply.obj_val["__error"] = JsonValue::MakeString(msg);
    return SerializeJsonValue(reply);
  };

  JsonValue opts;
  if (!ParseJson(options_json, &opts) || opts.type != JsonValue::Type::Object) {
    return make_error("Invalid HTTP options JSON");
  }

  std::string url;
  if (const JsonValue* v = opts.Find("url");
      v != nullptr && v->type == JsonValue::Type::String) {
    url = TrimAscii(v->str_val);
  }
  ParsedHttpUrl parsed_url;
  if (!ParseHttpUrl(url, &parsed_url)) {
    return make_error("Unsupported URL scheme; only http/https are permitted");
  }

  std::string method = "GET";
  if (const JsonValue* v = opts.Find("method");
      v != nullptr && v->type == JsonValue::Type::String) {
    const std::string m = ToUpperAscii(TrimAscii(v->str_val));
    if (!m.empty()) {
      method = m;
    }
  }

  std::string body_encoding = "utf8";
  if (const JsonValue* v = opts.Find("bodyEncoding");
      v != nullptr && v->type == JsonValue::Type::String) {
    body_encoding = ToLowerAscii(TrimAscii(v->str_val));
  }

  std::string response_type = "text";
  if (const JsonValue* v = opts.Find("responseType");
      v != nullptr && v->type == JsonValue::Type::String) {
    response_type = ToLowerAscii(TrimAscii(v->str_val));
  }

  bool follow_redirects = true;
  if (const JsonValue* v = opts.Find("followRedirects");
      v != nullptr && v->type == JsonValue::Type::Bool) {
    follow_redirects = v->bool_val;
  }

  const int unified_timeout = ReadOptInt(opts, "timeoutMs", 0);
  const int default_connect = unified_timeout > 0 ? unified_timeout : 12000;
  const int default_read = unified_timeout > 0 ? unified_timeout : 20000;
  const int connect_timeout_ms =
      ClampInt(ReadOptInt(opts, "connectTimeoutMs", default_connect), 1000,
               60000);
  const int read_timeout_ms =
      ClampInt(ReadOptInt(opts, "readTimeoutMs", default_read), 1000, 120000);

  // Collect custom headers & check special headers.
  std::vector<std::pair<std::string, std::string>> headers;
  bool has_content_type = false;
  bool wants_identity_encoding = false;
  std::string custom_user_agent;
  auto strip_crlf = [](std::string s) {
    s.erase(std::remove_if(s.begin(), s.end(),
                           [](char c) { return c == '\r' || c == '\n'; }),
            s.end());
    return s;
  };

  if (const JsonValue* hdrs = opts.Find("headers");
      hdrs != nullptr && hdrs->type == JsonValue::Type::Object) {
    for (const auto& kv : hdrs->obj_val) {
      if (kv.second.type == JsonValue::Type::Null) {
        continue;
      }
      const std::string key_clean = strip_crlf(kv.first);
      if (key_clean.empty()) {
        continue;
      }
      const std::string val = strip_crlf(
          (kv.second.type == JsonValue::Type::String)
              ? kv.second.str_val
              : SerializeJsonValue(kv.second));
      if (EqualsIgnoreCaseAscii(key_clean, "content-type")) {
        has_content_type = true;
      } else if (EqualsIgnoreCaseAscii(key_clean, "user-agent")) {
        custom_user_agent = val;
      } else if (EqualsIgnoreCaseAscii(key_clean, "accept-encoding")) {
        if (ToLowerAscii(TrimAscii(val)) == "identity") {
          wants_identity_encoding = true;
        }
        // Let WinHTTP manage gzip/deflate automatically unless identity requested.
        continue;
      }
      headers.emplace_back(key_clean, val);
    }
  }
  if (wants_identity_encoding) {
    headers.emplace_back("Accept-Encoding", "identity");
  }

  // Prepare request body bytes for non-GET/HEAD methods.
  std::vector<uint8_t> body_bytes;
  const bool send_body = (method != "GET" && method != "HEAD");
  if (send_body) {
    if (const JsonValue* bv = opts.Find("body");
        bv != nullptr && bv->type != JsonValue::Type::Null) {
      const std::string raw_body = (bv->type == JsonValue::Type::String)
                                       ? bv->str_val
                                       : SerializeJsonValue(*bv);
      if (body_encoding == "base64") {
        if (!Base64Decode(raw_body, &body_bytes)) {
          return make_error("Invalid base64 request body");
        }
      } else {
        body_bytes.assign(raw_body.begin(), raw_body.end());
      }
    }
    if (!has_content_type) {
      headers.emplace_back(
          "Content-Type",
          body_encoding == "base64" ? "application/octet-stream"
                                    : "application/json; charset=utf-8");
    }
  }

  const std::wstring ua_wide = custom_user_agent.empty()
                                   ? std::wstring(L"MELUNE/3.0")
                                   : Utf16FromUtf8(custom_user_agent);
  const std::wstring method_wide = Utf16FromUtf8(method);

  auto run_once = [&](std::string* out_json, DWORD* out_err) -> bool {
    *out_err = 0;

    ScopedWinHttpHandle session(WinHttpOpen(
        ua_wide.c_str(), WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
        WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0));
    if (!session) {
      session.Reset(WinHttpOpen(
          ua_wide.c_str(), WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
          WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0));
    }
    if (!session) {
      *out_err = GetLastError();
      return false;
    }

    // Prefer TLS 1.2 + TLS 1.3; fall back cleanly to TLS 1.2 if TLS 1.3 is unsupported.
    DWORD secure_protos =
        WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2 |
        WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3;
    if (!WinHttpSetOption(session.get(), WINHTTP_OPTION_SECURE_PROTOCOLS,
                          &secure_protos, sizeof(secure_protos))) {
      secure_protos = WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2;
      WinHttpSetOption(session.get(), WINHTTP_OPTION_SECURE_PROTOCOLS,
                       &secure_protos, sizeof(secure_protos));
    }

    ScopedWinHttpHandle conn(WinHttpConnect(session.get(),
                                            parsed_url.host.c_str(),
                                            parsed_url.port, 0));
    if (!conn) {
      *out_err = GetLastError();
      return false;
    }

    const DWORD flags = parsed_url.is_https ? WINHTTP_FLAG_SECURE : 0;
    ScopedWinHttpHandle req(WinHttpOpenRequest(
        conn.get(), method_wide.c_str(), parsed_url.path_and_query.c_str(),
        nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, flags));
    if (!req) {
      *out_err = GetLastError();
      return false;
    }

    WinHttpSetTimeouts(req.get(), connect_timeout_ms, connect_timeout_ms, 15000,
                       read_timeout_ms);

    // Disable automatic WinHTTP cookie jar so plugins control cookies verbatim (matching OkHttp).
    DWORD disable_cookies = WINHTTP_DISABLE_COOKIES;
    WinHttpSetOption(req.get(), WINHTTP_OPTION_DISABLE_FEATURE,
                     &disable_cookies, sizeof(disable_cookies));

    // Match OkHttp redirect policy (including HTTPS -> HTTP audio CDN redirects).
    DWORD redir_policy = follow_redirects ? WINHTTP_OPTION_REDIRECT_POLICY_ALWAYS
                                          : WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
    WinHttpSetOption(req.get(), WINHTTP_OPTION_REDIRECT_POLICY, &redir_policy,
                     sizeof(redir_policy));

    // Transparent gzip/deflate decompression unless caller requested identity.
    if (!wants_identity_encoding) {
      DWORD decomp =
          WINHTTP_DECOMPRESSION_FLAG_GZIP | WINHTTP_DECOMPRESSION_FLAG_DEFLATE;
      WinHttpSetOption(req.get(), WINHTTP_OPTION_DECOMPRESSION, &decomp,
                       sizeof(decomp));
    }

    for (const auto& kv : headers) {
      const std::wstring line =
          Utf16FromUtf8(kv.first + ": " + kv.second + "\r\n");
      if (!line.empty()) {
        WinHttpAddRequestHeaders(
            req.get(), line.c_str(), static_cast<DWORD>(line.size()),
            WINHTTP_ADDREQ_FLAG_ADD | WINHTTP_ADDREQ_FLAG_REPLACE);
      }
    }

    LPVOID send_ptr = (send_body && !body_bytes.empty())
                          ? static_cast<LPVOID>(body_bytes.data())
                          : WINHTTP_NO_REQUEST_DATA;
    const DWORD send_len =
        send_body ? static_cast<DWORD>(body_bytes.size()) : 0;

    if (!WinHttpSendRequest(req.get(), WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                            send_ptr, send_len, send_len, 0)) {
      *out_err = GetLastError();
      return false;
    }

    if (!WinHttpReceiveResponse(req.get(), nullptr)) {
      *out_err = GetLastError();
      return false;
    }

    // HTTP status code.
    DWORD status_code = 0;
    DWORD status_size = sizeof(status_code);
    WinHttpQueryHeaders(
        req.get(), WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
        WINHTTP_HEADER_NAME_BY_INDEX, &status_code, &status_size,
        WINHTTP_NO_HEADER_INDEX);

    // Final URL after redirects.
    std::string final_url = url;
    DWORD url_bytes = 0;
    WinHttpQueryOption(req.get(), WINHTTP_OPTION_URL, nullptr, &url_bytes);
    if (url_bytes > sizeof(wchar_t)) {
      std::wstring wurl(url_bytes / sizeof(wchar_t), L'\0');
      if (WinHttpQueryOption(req.get(), WINHTTP_OPTION_URL, wurl.data(),
                             &url_bytes)) {
        size_t chars = url_bytes / sizeof(wchar_t);
        while (chars > 0 && wurl[chars - 1] == L'\0') {
          --chars;
        }
        if (chars > 0) {
          final_url = Utf8FromUtf16(wurl.data(), chars);
        }
      }
    }

    // Parse all response headers and preserve multiple Set-Cookie entries.
    JsonValue resp_headers = JsonValue::MakeObject();
    JsonValue set_cookies = JsonValue::MakeArray();
    DWORD raw_hdr_bytes = 0;
    WinHttpQueryHeaders(req.get(), WINHTTP_QUERY_RAW_HEADERS_CRLF,
                        WINHTTP_HEADER_NAME_BY_INDEX, nullptr, &raw_hdr_bytes,
                        WINHTTP_NO_HEADER_INDEX);
    if (raw_hdr_bytes > sizeof(wchar_t)) {
      std::wstring raw_hdrs(raw_hdr_bytes / sizeof(wchar_t), L'\0');
      if (WinHttpQueryHeaders(req.get(), WINHTTP_QUERY_RAW_HEADERS_CRLF,
                              WINHTTP_HEADER_NAME_BY_INDEX, raw_hdrs.data(),
                              &raw_hdr_bytes, WINHTTP_NO_HEADER_INDEX)) {
        const std::string utf8_hdrs =
            Utf8FromUtf16(raw_hdrs.data(), raw_hdr_bytes / sizeof(wchar_t));
        size_t pos = 0;
        bool first_line = true;
        while (pos < utf8_hdrs.size()) {
          size_t eol = utf8_hdrs.find("\r\n", pos);
          if (eol == std::string::npos) {
            eol = utf8_hdrs.size();
          }
          const std::string line = utf8_hdrs.substr(pos, eol - pos);
          pos = (eol < utf8_hdrs.size()) ? (eol + 2) : utf8_hdrs.size();
          if (first_line) {
            first_line = false;
            continue;
          }
          if (line.empty()) {
            continue;
          }
          const size_t colon = line.find(':');
          if (colon == std::string::npos) {
            continue;
          }
          const std::string k = ToLowerAscii(TrimAscii(line.substr(0, colon)));
          const std::string v = TrimAscii(line.substr(colon + 1));
          if (k.empty()) {
            continue;
          }
          resp_headers.obj_val[k] = JsonValue::MakeString(v);
          if (k == "set-cookie") {
            set_cookies.arr_val.push_back(JsonValue::MakeString(v));
          }
        }
      }
    }

    // Check Content-Length against safety cap.
    const JsonValue* cl_val = resp_headers.Find("content-length");
    if (cl_val != nullptr && cl_val->type == JsonValue::Type::String) {
      int64_t cl_num = 0;
      const auto r = std::from_chars(
          cl_val->str_val.data(),
          cl_val->str_val.data() + cl_val->str_val.size(), cl_num);
      if (r.ec == std::errc() &&
          cl_num > static_cast<int64_t>(kMaxHttpResponseBytes)) {
        *out_json = make_error("Response exceeds 16 MB safety limit");
        return true;
      }
    }

    // Stream response body with strict 16 MB cap.
    std::vector<uint8_t> raw_body;
    for (;;) {
      DWORD avail = 0;
      if (!WinHttpQueryDataAvailable(req.get(), &avail)) {
        *out_err = GetLastError();
        return false;
      }
      if (avail == 0) {
        break;
      }
      const size_t chunk_cap = std::min<size_t>(avail, 64u * 1024u);
      if (raw_body.size() + chunk_cap > kMaxHttpResponseBytes) {
        *out_json = make_error("Response body exceeds 16 MB safety limit");
        return true;
      }
      const size_t offset = raw_body.size();
      raw_body.resize(offset + chunk_cap);
      DWORD bytes_read = 0;
      if (!WinHttpReadData(req.get(), raw_body.data() + offset,
                           static_cast<DWORD>(chunk_cap), &bytes_read)) {
        *out_err = GetLastError();
        return false;
      }
      raw_body.resize(offset + bytes_read);
      if (bytes_read == 0) {
        break;
      }
    }

    JsonValue reply = JsonValue::MakeObject();
    reply.obj_val["status"] =
        JsonValue::MakeInt(static_cast<int64_t>(status_code));
    reply.obj_val["ok"] =
        JsonValue::MakeBool(status_code >= 200 && status_code <= 299);
    reply.obj_val["url"] = JsonValue::MakeString(final_url);
    reply.obj_val["headers"] = std::move(resp_headers);
    reply.obj_val["setCookies"] = std::move(set_cookies);

    if (response_type == "base64") {
      const std::string b64 = Base64Encode(raw_body.data(), raw_body.size());
      reply.obj_val["body"] = JsonValue::MakeString(b64);
      reply.obj_val["text"] = JsonValue::MakeString(b64);
      reply.obj_val["bodyEncoding"] = JsonValue::MakeString("base64");
    } else {
      const std::string text(reinterpret_cast<const char*>(raw_body.data()),
                             raw_body.size());
      reply.obj_val["body"] = JsonValue::MakeString(text);
      reply.obj_val["text"] = JsonValue::MakeString(text);
      reply.obj_val["bodyEncoding"] = JsonValue::MakeString("utf8");

      const std::string trimmed = TrimAscii(text);
      JsonValue parsed_data;
      if (!trimmed.empty() && (trimmed[0] == '{' || trimmed[0] == '[') &&
          ParseJson(trimmed, &parsed_data)) {
        reply.obj_val["data"] = std::move(parsed_data);
      } else {
        reply.obj_val["data"] = JsonValue::MakeString(text);
      }
    }

    *out_json = SerializeJsonValue(reply);
    return true;
  };

  std::string out_json;
  DWORD err = 0;
  if (!run_once(&out_json, &err)) {
    if (IsTransientWinHttpError(err)) {
      if (!run_once(&out_json, &err)) {
        return make_error(FormatWinHttpError(err));
      }
    } else {
      return make_error(FormatWinHttpError(err));
    }
  }
  return out_json;
}

// ============================================================================
// Section 6: Embedded Web Polyfills & `melune-ext/v1` Bootstrap JS
// (Chunked cleanly under 12 KB per literal to avoid MSVC C2026!)
// ============================================================================

constexpr char kJsPolyfillsCore[] = R"MELUNE_JS(
(function() {
  if (globalThis.__melunePolyfillsBooted) return;
  globalThis.__melunePolyfillsBooted = true;
  globalThis.window = globalThis;
  globalThis.self = globalThis;
  globalThis.global = globalThis;

  function formatArg(a) {
    if (typeof a === 'string') return a;
    if (a === null) return 'null';
    if (a === undefined) return 'undefined';
    if (a instanceof Error) return a.stack || a.message || String(a);
    try { return JSON.stringify(a); } catch (_) { return String(a); }
  }

  globalThis.console = {
    log: function() { __meluneNative.consoleLog('info', Array.prototype.map.call(arguments, formatArg).join(' ')); },
    info: function() { __meluneNative.consoleLog('info', Array.prototype.map.call(arguments, formatArg).join(' ')); },
    debug: function() { __meluneNative.consoleLog('debug', Array.prototype.map.call(arguments, formatArg).join(' ')); },
    warn: function() { __meluneNative.consoleLog('warn', Array.prototype.map.call(arguments, formatArg).join(' ')); },
    error: function() { __meluneNative.consoleLog('error', Array.prototype.map.call(arguments, formatArg).join(' ')); },
    trace: function() { __meluneNative.consoleLog('debug', Array.prototype.map.call(arguments, formatArg).join(' ')); },
  };

  var nextTimerId = 1;
  var timerMap = new Map();

  globalThis.__meluneFireTimer = function(id) {
    var rec = timerMap.get(id);
    if (!rec) return;
    if (!rec.interval) {
      timerMap.delete(id);
    }
    try {
      rec.fn.apply(globalThis, rec.args);
    } catch (e) {
      __meluneNative.consoleLog('error', 'Timer error: ' + formatArg(e));
    }
  };

  globalThis.setTimeout = function(fn, delay) {
    if (typeof fn !== 'function') return 0;
    var id = nextTimerId++;
    var ms = Number(delay);
    if (!isFinite(ms) || ms < 0) ms = 0;
    var extra = Array.prototype.slice.call(arguments, 2);
    timerMap.set(id, { fn: fn, args: extra, interval: false });
    __meluneNative.setTimer(id, ms, false);
    return id;
  };

  globalThis.clearTimeout = function(id) {
    var n = Number(id) | 0;
    if (n <= 0) return;
    timerMap.delete(n);
    __meluneNative.clearTimer(n);
  };

  globalThis.setInterval = function(fn, delay) {
    if (typeof fn !== 'function') return 0;
    var id = nextTimerId++;
    var ms = Number(delay);
    if (!isFinite(ms) || ms < 1) ms = 1;
    var extra = Array.prototype.slice.call(arguments, 2);
    timerMap.set(id, { fn: fn, args: extra, interval: true });
    __meluneNative.setTimer(id, ms, true);
    return id;
  };

  globalThis.clearInterval = function(id) {
    globalThis.clearTimeout(id);
  };

  globalThis.queueMicrotask = function(fn) {
    if (typeof fn === 'function') {
      Promise.resolve().then(fn);
    }
  };

  globalThis.performance = {
    now: function() { return __meluneNative.nowMs(); },
  };

  var b64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var b64Lookup = new Int16Array(256);
  for (var i = 0; i < 256; i++) b64Lookup[i] = -1;
  for (var j = 0; j < b64Chars.length; j++) b64Lookup[b64Chars.charCodeAt(j)] = j;

  globalThis.btoa = function(input) {
    var str = String(input);
    var out = '';
    for (var k = 0; k < str.length; k += 3) {
      var c1 = str.charCodeAt(k);
      var c2 = k + 1 < str.length ? str.charCodeAt(k + 1) : -1;
      var c3 = k + 2 < str.length ? str.charCodeAt(k + 2) : -1;
      if (c1 > 255 || c2 > 255 || c3 > 255) {
        throw new Error('InvalidCharacterError: btoa input contains characters outside Latin1 range');
      }
      var n = (c1 << 16) | ((c2 >= 0 ? c2 : 0) << 8) | (c3 >= 0 ? c3 : 0);
      out += b64Chars[(n >> 18) & 63];
      out += b64Chars[(n >> 12) & 63];
      out += c2 >= 0 ? b64Chars[(n >> 6) & 63] : '=';
      out += c3 >= 0 ? b64Chars[n & 63] : '=';
    }
    return out;
  };

  globalThis.atob = function(input) {
    var str = String(input).replace(/[\t\n\f\r ]+/g, '');
    if (str.length % 4 === 1) {
      throw new Error('InvalidCharacterError: invalid base64 length');
    }
    str = str.replace(/=+$/, '');
    var out = '';
    var buf = 0;
    var bits = 0;
    for (var k = 0; k < str.length; k++) {
      var ch = str.charCodeAt(k);
      var v = ch < 256 ? b64Lookup[ch] : -1;
      if (v < 0) {
        throw new Error('InvalidCharacterError: invalid base64 character');
      }
      buf = (buf << 6) | v;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out += String.fromCharCode((buf >> bits) & 255);
      }
    }
    return out;
  };
})();
)MELUNE_JS";

constexpr char kJsPolyfillsEncoding[] = R"MELUNE_JS(
(function() {
  if (typeof globalThis.TextEncoder !== 'function') {
    function TextEncoder() {}
    Object.defineProperty(TextEncoder.prototype, 'encoding', { value: 'utf-8', enumerable: true });
    TextEncoder.prototype.encode = function(str) {
      var s = str === undefined ? '' : String(str);
      var bytes = [];
      for (var i = 0; i < s.length; i++) {
        var cp = s.charCodeAt(i);
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < s.length) {
          var low = s.charCodeAt(i + 1);
          if (low >= 0xDC00 && low <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
            i++;
          } else {
            cp = 0xFFFD;
          }
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
          cp = 0xFFFD;
        }
        if (cp <= 0x7F) {
          bytes.push(cp);
        } else if (cp <= 0x7FF) {
          bytes.push(0xC0 | (cp >> 6), 0x80 | (cp & 0x3F));
        } else if (cp <= 0xFFFF) {
          bytes.push(0xE0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F));
        } else {
          bytes.push(
            0xF0 | (cp >> 18),
            0x80 | ((cp >> 12) & 0x3F),
            0x80 | ((cp >> 6) & 0x3F),
            0x80 | (cp & 0x3F)
          );
        }
      }
      return new Uint8Array(bytes);
    };
    TextEncoder.prototype.encodeInto = function(str, dest) {
      var enc = this.encode(str);
      var n = Math.min(enc.length, dest.length);
      dest.set(enc.subarray(0, n));
      return { read: String(str || '').length, written: n };
    };
    globalThis.TextEncoder = TextEncoder;
  }

  if (typeof globalThis.TextDecoder !== 'function') {
    function TextDecoder(label, opts) {
      var enc = String(label || 'utf-8').trim().toLowerCase();
      if (enc === 'utf8') enc = 'utf-8';
      this.encoding = enc;
      this.fatal = Boolean(opts && opts.fatal);
      this.ignoreBOM = Boolean(opts && opts.ignoreBOM);
    }
    TextDecoder.prototype.decode = function(input) {
      if (!input) return '';
      var u8;
      if (input instanceof Uint8Array) {
        u8 = input;
      } else if (ArrayBuffer.isView(input)) {
        u8 = new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
      } else if (input instanceof ArrayBuffer) {
        u8 = new Uint8Array(input);
      } else {
        u8 = new Uint8Array(input);
      }
      if (this.encoding === 'latin1' || this.encoding === 'iso-8859-1' || this.encoding === 'windows-1252' || this.encoding === 'ascii') {
        var latin = '';
        for (var k = 0; k < u8.length; k++) latin += String.fromCharCode(u8[k]);
        return latin;
      }
      var i = 0;
      if (!this.ignoreBOM && u8.length >= 3 && u8[0] === 0xEF && u8[1] === 0xBB && u8[2] === 0xBF) {
        i = 3;
      }
      var out = '';
      while (i < u8.length) {
        var b0 = u8[i++];
        if (b0 < 0x80) {
          out += String.fromCharCode(b0);
        } else if ((b0 & 0xE0) === 0xC0 && i < u8.length) {
          var b1 = u8[i++];
          out += String.fromCharCode(((b0 & 0x1F) << 6) | (b1 & 0x3F));
        } else if ((b0 & 0xF0) === 0xE0 && i + 1 < u8.length) {
          var b2 = u8[i++];
          var b3 = u8[i++];
          out += String.fromCharCode(((b0 & 0x0F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F));
        } else if ((b0 & 0xF8) === 0xF0 && i + 2 < u8.length) {
          var c1 = u8[i++];
          var c2 = u8[i++];
          var c3 = u8[i++];
          var cp = ((b0 & 0x07) << 18) | ((c1 & 0x3F) << 12) | ((c2 & 0x3F) << 6) | (c3 & 0x3F);
          cp -= 0x10000;
          out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
        } else {
          out += '\uFFFD';
        }
      }
      return out;
    };
    globalThis.TextDecoder = TextDecoder;
  }
})();
)MELUNE_JS";

constexpr char kJsPolyfillsUrl[] = R"MELUNE_JS(
(function() {
  if (typeof globalThis.URLSearchParams !== 'function') {
    function decodeParam(s) {
      try { return decodeURIComponent(String(s).replace(/\+/g, ' ')); } catch (_) { return String(s); }
    }
    function encodeParam(s) {
      return encodeURIComponent(String(s))
        .replace(/%20/g, '+')
        .replace(/[!'()*~]/g, function(ch) { return '%' + ch.charCodeAt(0).toString(16).toUpperCase(); });
    }
    function URLSearchParams(init, onMutate) {
      this._pairs = [];
      this._onMutate = typeof onMutate === 'function' ? onMutate : null;
      if (init instanceof URLSearchParams) {
        for (var i = 0; i < init._pairs.length; i++) {
          this._pairs.push([init._pairs[i][0], init._pairs[i][1]]);
        }
      } else if (typeof init === 'string') {
        this._parseString(init);
      } else if (Array.isArray(init)) {
        for (var a = 0; a < init.length; a++) {
          if (Array.isArray(init[a]) && init[a].length >= 2) {
            this._pairs.push([String(init[a][0]), String(init[a][1])]);
          }
        }
      } else if (init && typeof init === 'object') {
        var keys = Object.keys(init);
        for (var k = 0; k < keys.length; k++) {
          this._pairs.push([keys[k], String(init[keys[k]])]);
        }
      }
    }
    URLSearchParams.prototype._parseString = function(str) {
      this._pairs = [];
      var s = String(str || '');
      if (s.charAt(0) === '?') s = s.slice(1);
      if (!s) return;
      var parts = s.split('&');
      for (var i = 0; i < parts.length; i++) {
        var p = parts[i];
        if (!p) continue;
        var eq = p.indexOf('=');
        if (eq >= 0) {
          this._pairs.push([decodeParam(p.slice(0, eq)), decodeParam(p.slice(eq + 1))]);
        } else {
          this._pairs.push([decodeParam(p), '']);
        }
      }
    };
    URLSearchParams.prototype._notify = function() {
      if (this._onMutate) this._onMutate();
    };
    Object.defineProperty(URLSearchParams.prototype, 'size', {
      get: function() { return this._pairs.length; }
    });
    URLSearchParams.prototype.append = function(k, v) {
      this._pairs.push([String(k), String(v)]);
      this._notify();
    };
    URLSearchParams.prototype.delete = function(k, v) {
      var ks = String(k);
      var hasVal = arguments.length > 1 && v !== undefined;
      var vs = hasVal ? String(v) : '';
      this._pairs = this._pairs.filter(function(p) {
        return p[0] !== ks || (hasVal && p[1] !== vs);
      });
      this._notify();
    };
    URLSearchParams.prototype.get = function(k) {
      var ks = String(k);
      for (var i = 0; i < this._pairs.length; i++) {
        if (this._pairs[i][0] === ks) return this._pairs[i][1];
      }
      return null;
    };
    URLSearchParams.prototype.getAll = function(k) {
      var ks = String(k);
      var res = [];
      for (var i = 0; i < this._pairs.length; i++) {
        if (this._pairs[i][0] === ks) res.push(this._pairs[i][1]);
      }
      return res;
    };
    URLSearchParams.prototype.has = function(k, v) {
      var ks = String(k);
      var hasVal = arguments.length > 1 && v !== undefined;
      var vs = hasVal ? String(v) : '';
      for (var i = 0; i < this._pairs.length; i++) {
        if (this._pairs[i][0] === ks && (!hasVal || this._pairs[i][1] === vs)) return true;
      }
      return false;
    };
    URLSearchParams.prototype.set = function(k, v) {
      var ks = String(k);
      var vs = String(v);
      var found = false;
      var next = [];
      for (var i = 0; i < this._pairs.length; i++) {
        if (this._pairs[i][0] === ks) {
          if (!found) { next.push([ks, vs]); found = true; }
        } else {
          next.push(this._pairs[i]);
        }
      }
      if (!found) next.push([ks, vs]);
      this._pairs = next;
      this._notify();
    };
    URLSearchParams.prototype.sort = function() {
      this._pairs.sort(function(a, b) { return a[0] < b[0] ? -1 : (a[0] > b[0] ? 1 : 0); });
      this._notify();
    };
    URLSearchParams.prototype.entries = function() { return this._pairs.slice()[Symbol.iterator](); };
    URLSearchParams.prototype.keys = function() { return this._pairs.map(function(p) { return p[0]; })[Symbol.iterator](); };
    URLSearchParams.prototype.values = function() { return this._pairs.map(function(p) { return p[1]; })[Symbol.iterator](); };
    URLSearchParams.prototype[Symbol.iterator] = URLSearchParams.prototype.entries;
    URLSearchParams.prototype.forEach = function(cb, thisArg) {
      for (var i = 0; i < this._pairs.length; i++) {
        cb.call(thisArg, this._pairs[i][1], this._pairs[i][0], this);
      }
    };
    URLSearchParams.prototype.toString = function() {
      return this._pairs.map(function(p) { return encodeParam(p[0]) + '=' + encodeParam(p[1]); }).join('&');
    };
    globalThis.URLSearchParams = URLSearchParams;
  }

  if (typeof globalThis.URL !== 'function') {
    function parseAbsoluteUrl(raw) {
      var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/(?:([^:@\/?#]*)(?::([^@\/?#]*))?@)?(\[[^\]]+\]|[^:\/?#]*)(?::(\d+))?([^?#]*)(\?[^#]*)?(#.*)?$/.exec(raw);
      if (!m) return null;
      var proto = m[1].toLowerCase();
      var port = m[5] || '';
      if ((proto === 'http:' && port === '80') || (proto === 'https:' && port === '443')) port = '';
      var hostname = (m[4] || '').toLowerCase();
      return {
        protocol: proto,
        username: m[2] || '',
        password: m[3] || '',
        hostname: hostname,
        port: port,
        pathname: m[6] || '/',
        search: m[7] || '',
        hash: m[8] || '',
      };
    }
    function resolveRelative(input, base) {
      var s = String(input || '');
      if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(s)) return s;
      if (!base) throw new TypeError('Invalid URL: ' + s);
      var b = base instanceof URL ? base : new URL(String(base));
      if (s.indexOf('//') === 0) return b.protocol + s;
      if (!s) return b.href;
      if (s.charAt(0) === '#') return b.origin + b.pathname + b.search + s;
      if (s.charAt(0) === '?') return b.origin + b.pathname + s;
      if (s.charAt(0) === '/') return b.origin + s;
      var dir = b.pathname.slice(0, b.pathname.lastIndexOf('/') + 1);
      return b.origin + dir + s;
    }
    function URL(input, base) {
      var full = resolveRelative(input, base);
      var parsed = parseAbsoluteUrl(full);
      if (!parsed) throw new TypeError('Invalid URL: ' + full);
      this.protocol = parsed.protocol;
      this.username = parsed.username;
      this.password = parsed.password;
      this.hostname = parsed.hostname;
      this.port = parsed.port;
      this.pathname = parsed.pathname || '/';
      this._search = parsed.search || '';
      this.hash = parsed.hash || '';
      var self = this;
      this.searchParams = new globalThis.URLSearchParams(this._search, function() {
        var qs = self.searchParams.toString();
        self._search = qs ? ('?' + qs) : '';
      });
    }
    Object.defineProperty(URL.prototype, 'host', {
      get: function() { return this.port ? (this.hostname + ':' + this.port) : this.hostname; },
      set: function(v) {
        var s = String(v || '');
        var idx = s.lastIndexOf(':');
        if (idx >= 0 && s.indexOf(']') < idx) {
          this.hostname = s.slice(0, idx).toLowerCase();
          this.port = s.slice(idx + 1);
        } else {
          this.hostname = s.toLowerCase();
          this.port = '';
        }
      }
    });
    Object.defineProperty(URL.prototype, 'origin', {
      get: function() { return this.protocol + '//' + this.host; }
    });
    Object.defineProperty(URL.prototype, 'search', {
      get: function() { return this._search; },
      set: function(v) {
        var s = String(v || '');
        this._search = s ? (s.charAt(0) === '?' ? s : ('?' + s)) : '';
        this.searchParams._parseString(this._search);
      }
    });
    Object.defineProperty(URL.prototype, 'href', {
      get: function() {
        var auth = this.username ? (this.username + (this.password ? (':' + this.password) : '') + '@') : '';
        return this.protocol + '//' + auth + this.host + this.pathname + this._search + this.hash;
      },
      set: function(v) {
        var p = parseAbsoluteUrl(String(v || ''));
        if (!p) throw new TypeError('Invalid URL: ' + v);
        this.protocol = p.protocol;
        this.username = p.username;
        this.password = p.password;
        this.hostname = p.hostname;
        this.port = p.port;
        this.pathname = p.pathname || '/';
        this._search = p.search || '';
        this.hash = p.hash || '';
        this.searchParams._parseString(this._search);
      }
    });
    URL.prototype.toString = function() { return this.href; };
    URL.prototype.toJSON = function() { return this.href; };
    globalThis.URL = URL;
  }

  if (typeof globalThis.AbortController !== 'function') {
    function AbortSignal() {
      this.aborted = false;
      this.reason = undefined;
      this._listeners = [];
    }
    AbortSignal.prototype.addEventListener = function(type, fn) {
      if (type === 'abort' && typeof fn === 'function') this._listeners.push(fn);
    };
    AbortSignal.prototype.removeEventListener = function(type, fn) {
      if (type === 'abort') this._listeners = this._listeners.filter(function(f) { return f !== fn; });
    };
    function AbortController() {
      this.signal = new AbortSignal();
    }
    AbortController.prototype.abort = function(reason) {
      if (this.signal.aborted) return;
      this.signal.aborted = true;
      this.signal.reason = reason !== undefined ? reason : new Error('AbortError');
      var list = this.signal._listeners.slice();
      for (var i = 0; i < list.length; i++) {
        try { list[i]({ type: 'abort' }); } catch (_) {}
      }
    };
    globalThis.AbortSignal = AbortSignal;
    globalThis.AbortController = AbortController;
  }
})();
)MELUNE_JS";

constexpr char kJsBootstrapCore[] = R"MELUNE_JS(
(function() {
  if (window.__meluneBooted) return;
  window.__meluneBooted = true;
  const plugins = new Map();
  const hostCallbacks = new Map();
  let hostSeq = 1;
  let crossPluginResolveDepth = 0;

  window.__meluneResolveHost = function(id, payload) {
    const entry = hostCallbacks.get(id);
    if (!entry) return;
    hostCallbacks.delete(id);
    if (payload && typeof payload === 'object' && payload.__error) {
      entry.reject(new Error(String(payload.__error)));
    } else {
      entry.resolve(payload);
    }
  };
  window.__meluneHttpComplete = window.__meluneResolveHost;

  function callHost(pluginId, method, args) {
    return new Promise((resolve, reject) => {
      const id = hostSeq++;
      hostCallbacks.set(id, { resolve, reject });
      __meluneNative.hostInvoke(id, pluginId, method, JSON.stringify(args === undefined ? {} : args));
    });
  }

  function callHttp(options) {
    return new Promise((resolve, reject) => {
      const id = hostSeq++;
      hostCallbacks.set(id, { resolve, reject });
      __meluneNative.httpRequest(id, JSON.stringify(options || {}));
    });
  }

  function withTimeout(promise, ms) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('\u626b\u63cf\u8d85\u65f6')), ms);
      Promise.resolve(promise).then(
        (v) => { clearTimeout(timer); resolve(v); },
        (e) => { clearTimeout(timer); reject(e); }
      );
    });
  }

  async function invokeSingleAudioResolver(resolver, song, quality) {
    if (!resolver) return null;
    if (typeof resolver.resolveFallback === 'function') {
      return await resolver.resolveFallback(song, quality);
    }
    if (typeof resolver.resolve === 'function') {
      return await resolver.resolve(song, { quality });
    }
    if (typeof resolver === 'function') {
      return await resolver(song, { quality });
    }
    return null;
  }

  async function resolveFromOtherAudioPlugins(callerPluginId, song, quality) {
    if (crossPluginResolveDepth >= 1) return null;
    crossPluginResolveDepth += 1;
    try {
      for (const [otherId, rec] of plugins.entries()) {
        if (otherId === callerPluginId || !rec.audioResolvers.length) continue;
        for (const resolver of rec.audioResolvers) {
          try {
            const res = await invokeSingleAudioResolver(resolver, song, quality);
            if (res && res.url && /^https?:\/\//i.test(res.url)) {
              return Object.assign({ pluginId: otherId }, res);
            }
          } catch {}
        }
      }
      return null;
    } finally {
      crossPluginResolveDepth = Math.max(0, crossPluginResolveDepth - 1);
    }
  }

  window.defineMelunePlugin = function(def) { return def; };
)MELUNE_JS";

constexpr char kJsBootstrapContextPart1[] = R"MELUNE_JS(
  function buildContext(pluginId, manifest, record) {
    const logFn = function(level, message) {
      const entry = { ts: Date.now(), level: String(level || 'info'), message: String(message || '') };
      record.logs.push(entry);
      if (record.logs.length > 30) record.logs.shift();
    };
    logFn.info = (...a) => logFn('info', a.join(' '));
    logFn.warn = (...a) => logFn('warn', a.join(' '));
    logFn.error = (...a) => logFn('error', a.join(' '));

    const httpApi = {
      request: (opts) => callHttp(opts),
      get: (url, opts) => callHttp(Object.assign({}, opts || {}, { url, method: 'GET' })),
      post: (url, body, opts) => callHttp(Object.assign({}, opts || {}, { url, method: 'POST', body })),
      async getText(url, headers, timeoutMs) {
        try {
          const r = await callHttp({
            url,
            method: 'GET',
            headers: headers || {},
            connectTimeoutMs: 4200,
            readTimeoutMs: timeoutMs || 6000,
          });
          if (r && r.status >= 200 && r.status < 300) {
            return {
              status: r.status,
              url: r.url || url,
              body: r.body !== undefined ? r.body : (r.text || ''),
              headers: r.headers || {},
            };
          }
        } catch {}
        return null;
      },
      async getJson(url, headers, timeoutMs) {
        const t = await httpApi.getText(url, headers, timeoutMs);
        if (!t || !t.body) return null;
        try { return JSON.parse(t.body); } catch { return null; }
      },
      async postJson(url, body, headers, timeoutMs) {
        const hdrs = Object.assign(
          { 'Content-Type': 'application/json', Accept: 'application/json' },
          headers || {}
        );
        const r = await callHttp({
          url,
          method: 'POST',
          headers: hdrs,
          body: typeof body === 'string' ? body : JSON.stringify(body == null ? {} : body),
          connectTimeoutMs: 4500,
          readTimeoutMs: timeoutMs || 7000,
        });
        const rawBody = r && r.body !== undefined ? r.body : (r && r.text ? r.text : '');
        let parsed = null;
        try { parsed = rawBody ? JSON.parse(rawBody) : null; } catch {}
        return { status: (r && r.status) || 0, json: parsed, body: rawBody };
      },
    };

    const permissionsList = Object.freeze(
      Array.isArray(manifest && manifest.permissions) ? manifest.permissions.slice() : []
    );

    const ctx = {
      pluginId,
      manifest,
      platform: 'windows',
      appVersion: window.__meluneAppVersion || '3.0.0',
      env: Object.freeze({ platform: 'windows', os: 'windows', isDesktop: true }),
      permissions: permissionsList,
      storage: {
        async get(key, fallback) {
          const raw = __meluneNative.storageGet(pluginId, String(key));
          if (raw === null || raw === undefined) return fallback;
          try { return JSON.parse(raw); } catch { return raw; }
        },
        async set(key, val) {
          __meluneNative.storageSet(pluginId, String(key), JSON.stringify(val));
        },
        async remove(key) {
          __meluneNative.storageRemove(pluginId, String(key));
        },
        async keys() {
          return __meluneNative.storageKeys(pluginId);
        },
      },
      http: httpApi,
      auth: {
        isWebLoginSupported: () => false,
        openWebLogin: (opts) => callHost(pluginId, 'auth.openWebLogin', opts || {}),
      },
      crypto: {
        md5Hex: (text) => __meluneNative.md5HexSync(String(text == null ? '' : text)),
        sha256Hex: (text) => __meluneNative.sha256HexSync(String(text == null ? '' : text)),
        aes128EcbHex: (plainText, key) => __meluneNative.aes128EcbHexSync(
          String(plainText == null ? '' : plainText),
          String(key == null ? '' : key)
        ),
        aesEncrypt: (plainText, key, mode, iv, outputEncoding) => __meluneNative.aesEncryptSync(
          String(plainText == null ? '' : plainText),
          String(key == null ? '' : key),
          String(mode == null ? 'aes-128-ecb' : mode),
          String(iv == null ? '' : iv),
          String(outputEncoding == null ? 'hex' : outputEncoding)
        ),
        aesDecrypt: (cipherText, key, mode, iv, inputEncoding) => __meluneNative.aesDecryptSync(
          String(cipherText == null ? '' : cipherText),
          String(key == null ? '' : key),
          String(mode == null ? 'aes-128-ecb' : mode),
          String(iv == null ? '' : iv),
          String(inputEncoding == null ? 'hex' : inputEncoding)
        ),
        base64Encode: (text) => __meluneNative.base64EncodeSync(String(text == null ? '' : text)),
        base64Decode: (b64) => __meluneNative.base64DecodeSync(String(b64 == null ? '' : b64)),
      },
      ui: {
        showToast: (msg, dur) => callHost(pluginId, 'showToast', { message: String(msg || ''), durationMs: dur || 2200 }),
        toast: (msg, dur) => callHost(pluginId, 'showToast', { message: String(msg || ''), durationMs: dur || 2200 }),
        haptic: (style) => callHost(pluginId, 'haptic', { style: style || 'light' }),
        copy: (text) => callHost(pluginId, 'ui.copy', { text: String(text || '') }),
        refreshPanel: () => callHost(pluginId, 'ui.refreshPanel', {}),
        setBadge: (badge) => { record.badge = badge || null; callHost(pluginId, 'setBadge', { badge: record.badge }); },
        registerPanel: (provider) => { record.panelProvider = provider; },
        registerPlayerFooterAction: (action) => { if (action) record.footerActions.push(action); },
        openSelfPanel: () => callHost(pluginId, 'ui.openPanel', { pluginId }),
        openPanel: (targetPluginId) => callHost(pluginId, 'ui.openPanel', { pluginId: targetPluginId || pluginId }),
        openPlaylist: (opts) => callHost(
          pluginId,
          'ui.openPlaylist',
          (opts && typeof opts === 'object') ? opts : { playlistId: String(opts || '') }
        ),
        openHostWorkbench: (name, opts) => callHost(
          pluginId,
          'ui.openHostWorkbench',
          Object.assign({ target: name, name: name }, opts || {})
        ),
        getLyricStyle: () => 'karaoke',
        setLyricStyle: (styleId) => callHost(pluginId, 'ui.setLyricStyle', { styleId }),
        getLandscapeStage: () => 'studio',
        setLandscapeStage: (stageId) => callHost(pluginId, 'ui.setLandscapeStage', { stageId }),
        previewLandscapeStage: (stageId) => callHost(pluginId, 'ui.previewLandscapeStage', { stageId }),
        openPortraitCoverWall: (tab) => callHost(pluginId, 'ui.openPortraitCoverWall', { tab: tab || 'albums' }),
        getPlayerShortcutVisible: () => true,
        setPlayerShortcutVisible: (visible) => callHost(pluginId, 'ui.setPlayerShortcutVisible', { visible: Boolean(visible) }),
      },
      kugou: {
        callRoute: (route, params, opts) => callHost(pluginId, 'kugou.callRoute', {
          route,
          params: params || {},
          userid: opts && opts.userid,
          options: opts || {},
        }),
        searchSongs: (kw, page, pageSize) => callHost(pluginId, 'kugou.searchSongs', {
          keyword: kw,
          page: page || 1,
          pagesize: pageSize || 15,
          pageSize: pageSize || 15,
        }),
        listUserPlaylists: () => callHost(pluginId, 'kugou.listUserPlaylists', {}),
        createPlaylist: (name, opts) => callHost(
          pluginId,
          'kugou.createPlaylist',
          (opts && typeof opts === 'object') ? Object.assign({ name }, opts) : { name, isPrivate: Boolean(opts) }
        ),
        addTracksToPlaylist: (listId, songs) => callHost(pluginId, 'kugou.addTracksToPlaylist', {
          listId,
          tracks: songs || [],
          songs: songs || [],
        }),
        refreshPlaylists: () => callHost(pluginId, 'kugou.refreshPlaylists', {}),
        getPlaylistTracks: (optsOrListId, gcid) => callHost(
          pluginId,
          'kugou.getPlaylistTracks',
          (optsOrListId && typeof optsOrListId === 'object')
            ? optsOrListId
            : { listId: optsOrListId, globalCollectionId: gcid }
        ),
        getSongUrl: (songOrHash, quality, opts) => {
          const payload = (songOrHash && typeof songOrHash === 'object')
            ? Object.assign({ song: songOrHash, hash: songOrHash.hash || '', quality: quality || '320' }, opts || {})
            : Object.assign({ hash: String(songOrHash || ''), quality: quality || '320' }, opts || {});
          return callHost(pluginId, 'kugou.getSongUrl', payload);
        },
        resolveTrackDownload: (song, quality, enablePluginFallback) => callHost(pluginId, 'kugou.resolveTrackDownload', {
          song,
          quality: quality || '320',
          enablePluginFallback: enablePluginFallback !== false,
        }),
        fetchFormattedLyrics: (song, preferBilingual) => callHost(pluginId, 'kugou.fetchFormattedLyrics', {
          song,
          preferBilingual: preferBilingual !== false,
        }),
        resolveSongEffectUrl: (song, effectId) => callHost(pluginId, 'kugou.resolveSongEffectUrl', { song, effectId }),
        getActiveAccount: () => {
          try { return JSON.parse(__meluneNative.getActiveAccountJsonSync() || 'null'); } catch { return null; }
        },
        listAccounts: () => {
          try {
            const arr = JSON.parse(__meluneNative.listAccountsJsonSync() || '[]');
            return Array.isArray(arr) ? arr : [];
          } catch {
            return [];
          }
        },
        refreshAccount: (userid) => callHost(pluginId, 'kugou.refreshAccount', { userid }),
        claimDayVip: (receiveDay, userid) => callHost(pluginId, 'kugou.claimDayVip', { receiveDay, userid }),
        upgradeDayVip: (userid) => callHost(pluginId, 'kugou.upgradeDayVip', { userid }),
        claimConceptAd: (userid) => callHost(pluginId, 'kugou.claimConceptAd', { userid }),
        user: {
          getVipMonthRecord: (opts) => callHost(pluginId, 'kugou.callRoute', {
            route: '/youth/month/vip/record',
            params: (opts && typeof opts === 'object') ? opts : {},
            userid: opts && opts.userid,
          }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
          getVipDetail: (opts) => callHost(pluginId, 'kugou.callRoute', {
            route: '/user/vip/detail',
            params: (opts && typeof opts === 'object') ? opts : {},
            userid: opts && opts.userid,
          }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
          claimDayVip: (receiveDay, opts) => callHost(pluginId, 'kugou.claimDayVip', {
            receiveDay: receiveDay || '',
            userid: (opts && typeof opts === 'object') ? opts.userid : opts,
          }),
          upgradeDayVip: (opts) => callHost(pluginId, 'kugou.upgradeDayVip', {
            userid: (opts && typeof opts === 'object') ? opts.userid : opts,
          }),
          claimConceptAd: (opts) => callHost(pluginId, 'kugou.claimConceptAd', {
            userid: (opts && typeof opts === 'object') ? opts.userid : opts,
          }),
          reportListenTime: (payload) => callHost(pluginId, 'kugou.callRoute', {
            route: '/user/grade/info',
            params: (payload && typeof payload === 'object') ? payload : {},
          }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
          reportListeningEvent: (payload) => callHost(pluginId, 'kugou.callRoute', {
            route: '/user/listen/report',
            params: (payload && typeof payload === 'object') ? payload : {},
          }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
          uploadPlayHistory: (mixsongid) => callHost(pluginId, 'kugou.callRoute', {
            route: '/playhistory/upload',
            params: (mixsongid && typeof mixsongid === 'object') ? mixsongid : { mixsongid },
          }).then((r) => (r && typeof r === 'object' && r.body && typeof r.body === 'object') ? r.body : r),
        },
        request: (route, params, opts) => callHost(pluginId, 'kugou.callRoute', {
          route,
          params: params || {},
          userid: opts && opts.userid,
        }),
      },
)MELUNE_JS";

constexpr char kJsBootstrapContextPart2[] = R"MELUNE_JS(
      localPlaylists: {
        list: () => callHost(pluginId, 'localPlaylists.list', {}),
        create: (name, opts) => callHost(
          pluginId,
          'localPlaylists.create',
          (opts && typeof opts === 'object') ? Object.assign({ name }, opts) : { name, description: String(opts || '') }
        ),
        addTracks: (id, songs) => callHost(pluginId, 'localPlaylists.addTracks', {
          id,
          listId: id,
          songs: songs || [],
          tracks: songs || [],
        }),
        removeTrack: (id, key) => callHost(pluginId, 'localPlaylists.removeTrack', {
          id,
          listId: id,
          key,
          trackKey: key,
        }),
        getTracks: (id) => callHost(pluginId, 'localPlaylists.getTracks', { id, listId: id }),
      },
      player: {
        getCurrentTrack: () => {
          try { return JSON.parse(__meluneNative.getCurrentTrackJsonSync() || 'null'); } catch { return null; }
        },
        isPlaying: () => Boolean(__meluneNative.isPlayingSync()),
        playTracks: (songs, idx) => callHost(pluginId, 'player.playTracks', {
          tracks: songs || [],
          songs: songs || [],
          startIndex: idx || 0,
        }),
        pause: () => callHost(pluginId, 'player.pause', {}),
        favoriteTrack: (song) => callHost(pluginId, 'player.favoriteTrack', { song }),
        setArtworkOverride: (url) => callHost(pluginId, 'player.setArtworkOverride', { url: String(url || '') }),
        setEqBands: (bands, presetId) => callHost(
          pluginId,
          'audio.setEqBands',
          (bands && !Array.isArray(bands) && typeof bands === 'object')
            ? bands
            : { bands, presetId }
        ),
        onTrackChange: (cb) => { if (typeof cb === 'function') record.onTrackChangeHandlers.push(cb); },
      },
      audio: {
        registerResolver: (resolver) => { if (resolver) record.audioResolvers.push(resolver); },
        listOtherSourceIds: () => {
          const out = [];
          for (const [otherId, otherRec] of plugins.entries()) {
            if (otherId !== pluginId && otherRec.audioResolvers.length > 0) {
              out.push(otherId);
            }
          }
          return out;
        },
        resolveFromInstalledSources: (song, quality) => resolveFromOtherAudioPlugins(pluginId, song, quality),
        setVocalRemoval: (cfg) => callHost(pluginId, 'audio.setVocalRemoval', cfg || {}),
        getVocalRemoval: () => ({ enabled: false, strength: 1 }),
        swapTrackVariant: (opts) => callHost(pluginId, 'audio.swapTrackVariant', opts || {}),
        selectVariantAudioTrack: (audioTrackIndex, variantId) => callHost(pluginId, 'audio.selectVariantAudioTrack', { audioTrackIndex, variantId }),
        restoreOriginalTrack: () => callHost(pluginId, 'audio.restoreOriginalTrack', {}),
        getTrackVariantStatus: () => callHost(pluginId, 'audio.getTrackVariantStatus', {}),
        setEqBands: (bands, presetId) => callHost(
          pluginId,
          'audio.setEqBands',
          (bands && !Array.isArray(bands) && typeof bands === 'object')
            ? bands
            : { bands, presetId }
        ),
        getEqState: () => callHost(pluginId, 'audio.getEqState', {}),
        resetEq: () => callHost(pluginId, 'audio.resetEq', {}),
      },
      lyrics: {
        registerFilter: (filter) => { if (typeof filter === 'function') record.lyricFilters.push(filter); },
        registerProvider: (provider) => { if (provider && typeof provider.getLyrics === 'function') record.lyricProviders.push(provider); },
        reloadCurrent: () => callHost(pluginId, 'lyrics.reloadCurrent', {}),
      },
      media: {
        checkPermission: () => callHost(pluginId, 'media.checkPermission', {}),
        requestPermission: () => callHost(pluginId, 'media.requestPermission', {}),
        pickFolder: () => callHost(pluginId, 'media.pickFolder', {}),
        scanLocalAudio: (opts) => callHost(pluginId, 'media.scanLocalAudio', opts || {}),
        openFolder: (path) => callHost(pluginId, 'media.openFolder', { path: path || '' }),
        downloadAudioFile: (opts) => callHost(pluginId, 'media.downloadAudioFile', opts || {}),
        cancelAudioDownload: (taskId) => callHost(pluginId, 'media.cancelAudioDownload', { taskId: String(taskId || '') }),
        onDownloadProgress: async (cb) => {
          if (typeof cb !== 'function') return () => {};
          record.downloadProgressHandlers.push(cb);
          return () => {
            const idx = record.downloadProgressHandlers.indexOf(cb);
            if (idx >= 0) record.downloadProgressHandlers.splice(idx, 1);
          };
        },
      },
      connect: {
        activate: () => callHost(pluginId, 'connect.activate', {}),
        deactivate: () => callHost(pluginId, 'connect.deactivate', {}),
        openWorkbench: () => callHost(pluginId, 'ui.openHostWorkbench', { target: 'connect', name: 'connect' }),
        getStatus: () => {
          try { return JSON.parse(__meluneNative.getConnectStatusJsonSync() || '{}'); } catch {
            return { running: false, hostIp: '127.0.0.1', port: 43828, pin: '', connectedCount: 0, discoveredCount: 0, activeRemoteName: '', webdavEnabled: false, lastSyncSummary: '' };
          }
        },
        syncLanStatsNow: () => callHost(pluginId, 'connect.syncLanStatsNow', {}),
        syncLanPluginsNow: (includeConfigs) => callHost(pluginId, 'connect.syncLanPluginsNow', { includeConfigs: Boolean(includeConfigs) }),
        syncWebDavFullNow: () => callHost(pluginId, 'connect.syncWebDavFullNow', {}),
        scanQrCode: () => callHost(pluginId, 'connect.scanQrCode', {}),
      },
      listenTogether: {
        openWorkbench: () => callHost(pluginId, 'ui.openHostWorkbench', { target: 'listen-together', name: 'listen-together' }),
        getStatus: () => {
          try { return JSON.parse(__meluneNative.getListenTogetherStatusJsonSync() || '{}'); } catch {
            return { joined: false, roomId: '', roomName: '', memberCount: 0, isOwner: false, currentSongTitle: '' };
          }
        },
        joinRoomById: (roomId) => callHost(pluginId, 'listenTogether.joinRoomById', { roomId }),
        leaveRoom: () => callHost(pluginId, 'listenTogether.leaveRoom', {}),
      },
      lifecycle: {
        onLaunch: (fn) => { if (typeof fn === 'function') record.onAppLaunchHandlers.push(fn); },
      },
      log: logFn,
      registerPanel: (provider) => { record.panelProvider = provider; },
      registerAudioResolver: (resolver) => { if (resolver) record.audioResolvers.push(resolver); },
      registerSearchProvider: (provider) => {
        if (provider && typeof provider.search === 'function') record.searchProviders.push(provider);
      },
      registerSourceWorkspaceProvider: (provider) => {
        if (provider && typeof provider.listWorkspaces === 'function') record.sourceWorkspaceProviders.push(provider);
      },
      registerAudioEffect: (handler) => { record.audioEffect = handler; },
      registerLyricFilter: (filter) => { if (typeof filter === 'function') record.lyricFilters.push(filter); },
      registerLyricProvider: (provider) => {
        if (provider && typeof provider.getLyrics === 'function') record.lyricProviders.push(provider);
      },
      registerLyricStyle: (preset) => {
        if (!preset || !preset.id) return;
        const idx = record.lyricStyles.findIndex((s) => s.id === preset.id);
        if (idx >= 0) record.lyricStyles[idx] = preset; else record.lyricStyles.push(preset);
      },
      registerLandscapeStage: (preset) => {
        if (!preset || !preset.id) return;
        const idx = record.landscapeStages.findIndex((s) => s.id === preset.id);
        if (idx >= 0) record.landscapeStages[idx] = preset; else record.landscapeStages.push(preset);
      },
      clearLandscapeStages: () => { record.landscapeStages = []; },
      registerMediaDownloader: (h) => { if (h) record.mediaDownloaders.push(h); },
      registerDeviceConnect: (h) => { record.deviceConnect = h || {}; },
      registerListenTogether: (h) => { record.listenTogether = h || {}; },
      registerPlayerAction: (action) => { if (action) record.footerActions.push(action); },
      onAppLaunch: (fn) => { if (typeof fn === 'function') record.onAppLaunchHandlers.push(fn); },
      onAuthLogin: (fn) => { if (typeof fn === 'function') record.onAuthLoginHandlers.push(fn); },
    };
    return ctx;
  }
)MELUNE_JS";

constexpr char kJsBootstrapHandlersPart1[] = R"MELUNE_JS(
  function normalizeCode(raw) {
    let s = String(raw || '');
    s = s.replace(/^\s*export\s+default\s+/m, 'module.exports = ');
    s = s.replace(/\bexport\s+function\s+/g, 'function ');
    s = s.replace(/\bexport\s+const\s+/g, 'const ');
    return s;
  }

  function summarizeCapabilities(rec) {
    let badge = rec.badge || null;
    if (!badge && rec.panelProvider && typeof rec.panelProvider.getBadge === 'function') {
      try { badge = rec.panelProvider.getBadge() || null; } catch {}
    }
    return {
      id: rec.id,
      loaded: true,
      hasPanel: Boolean(rec.panelProvider),
      hasAudioResolver: rec.audioResolvers.length > 0,
      hasLyricFilter: rec.lyricFilters.length > 0,
      hasLyricProvider: rec.lyricProviders.length > 0,
      hasSearchProvider: rec.searchProviders.length > 0,
      hasSourceWorkspace: rec.sourceWorkspaceProviders.length > 0,
      hasMediaDownloader: rec.mediaDownloaders.length > 0,
      hasLandscapeStage: rec.landscapeStages.length > 0,
      hasLyricStyle: rec.lyricStyles.length > 0,
      hasDeviceConnect: Boolean(rec.deviceConnect),
      hasListenTogether: Boolean(rec.listenTogether),
      hasAudioEffect: Boolean(rec.audioEffect),
      hasLaunchHook: rec.onAppLaunchHandlers.length > 0 || rec.onAuthLoginHandlers.length > 0,
      searchProviders: rec.searchProviders.map((sp) => ({
        id: String(sp.id || rec.id),
        pluginId: rec.id,
        label: String(sp.label || (rec.manifest && rec.manifest.name) || rec.id),
        badge: sp.badge || null,
      })),
      landscapeStages: rec.landscapeStages.slice(),
      lyricStyles: rec.lyricStyles.slice(),
      badge: badge,
    };
  }

  const handlers = {
    async loadPlugin({ id, code, manifest }) {
      if (plugins.has(id)) {
        const prev = plugins.get(id);
        try { if (prev.teardown) await prev.teardown(); } catch {}
        plugins.delete(id);
      }
      const mod = { exports: {} };
      const definePlugin = (def) => def;
      const fn = new Function(
        'module',
        'exports',
        'defineMelunePlugin',
        '"use strict";\n' + normalizeCode(code) + '\nreturn module.exports;'
      );
      const ret = fn(mod, mod.exports, definePlugin);
      const rawExp = (ret !== undefined && ret !== mod.exports) ? ret : mod.exports;
      const def = (rawExp && rawExp.default) ? rawExp.default : rawExp;
      const record = {
        id,
        manifest: manifest || {},
        def,
        panelProvider: null,
        audioResolvers: [],
        lyricFilters: [],
        lyricProviders: [],
        searchProviders: [],
        sourceWorkspaceProviders: [],
        mediaDownloaders: [],
        landscapeStages: [],
        lyricStyles: [],
        audioEffect: null,
        deviceConnect: null,
        listenTogether: null,
        footerActions: [],
        onAppLaunchHandlers: [],
        onAuthLoginHandlers: [],
        onTrackChangeHandlers: [],
        downloadProgressHandlers: [],
        badge: null,
        logs: [],
        teardown: null,
      };
      const ctx = buildContext(id, record.manifest, record);
      if (def && typeof def.setup === 'function') {
        const res = await def.setup(ctx);
        if (typeof res === 'function') record.teardown = res;
        else if (typeof def.teardown === 'function') record.teardown = () => def.teardown();
      } else if (typeof def === 'function') {
        const res = await def(ctx);
        if (typeof res === 'function') record.teardown = res;
      }
      plugins.set(id, record);
      return summarizeCapabilities(record);
    },

    async unloadPlugin({ id }) {
      const rec = plugins.get(id);
      if (rec) {
        try { if (rec.teardown) await rec.teardown(); } catch {}
        plugins.delete(id);
      }
      return { unloaded: true };
    },

    async renderPanel({ id }) {
      const rec = plugins.get(id);
      if (!rec || !rec.panelProvider) return null;
      if (typeof rec.panelProvider === 'function') return await rec.panelProvider();
      if (typeof rec.panelProvider.render === 'function') return await rec.panelProvider.render();
      return null;
    },

    async invokePanelAction({ id, action, payload }) {
      const rec = plugins.get(id);
      if (!rec || !rec.panelProvider || typeof rec.panelProvider.onAction !== 'function') return { ok: false };
      const out = await rec.panelProvider.onAction(action, payload || {});
      return out === undefined ? { ok: true } : out;
    },

    async getPanelBadge({ id }) {
      const rec = plugins.get(id);
      if (!rec) return null;
      if (rec.panelProvider && typeof rec.panelProvider.getBadge === 'function') {
        try {
          const b = rec.panelProvider.getBadge();
          if (b && b.text) return { text: String(b.text).slice(0, 24), tone: b.tone || 'muted' };
        } catch {}
      }
      return rec.badge || null;
    },

    async getPluginCapabilities({ id }) {
      if (id) {
        const rec = plugins.get(id);
        return rec ? summarizeCapabilities(rec) : { id, loaded: false };
      }
      const list = [];
      const allSearchProviders = [];
      const allLandscapeStages = [];
      const allLyricStyles = [];
      for (const rec of plugins.values()) {
        const cap = summarizeCapabilities(rec);
        list.push(cap);
        for (const sp of cap.searchProviders) allSearchProviders.push(sp);
        for (const st of cap.landscapeStages) allLandscapeStages.push(Object.assign({ pluginId: rec.id }, st));
        for (const ls of cap.lyricStyles) allLyricStyles.push(Object.assign({ pluginId: rec.id }, ls));
      }
      return {
        plugins: list,
        searchProviders: allSearchProviders,
        landscapeStages: allLandscapeStages,
        lyricStyles: allLyricStyles,
      };
    },

    async resolveAudio({ pluginId, song, quality, priorityOrder, excludePluginIds }) {
      const excluded = new Set(Array.isArray(excludePluginIds) ? excludePluginIds.filter(Boolean) : []);
      let targetRecs = [];
      if (pluginId) {
        const rec = plugins.get(pluginId);
        if (rec && !excluded.has(rec.id)) targetRecs.push(rec);
      } else {
        targetRecs = Array.from(plugins.values()).filter((r) => !excluded.has(r.id) && r.audioResolvers.length > 0);
        if (Array.isArray(priorityOrder) && priorityOrder.length) {
          const rank = new Map();
          priorityOrder.forEach((pid, idx) => rank.set(pid, idx));
          targetRecs.sort((a, b) => (rank.has(a.id) ? rank.get(a.id) : 9999) - (rank.has(b.id) ? rank.get(b.id) : 9999));
        }
      }
      for (const rec of targetRecs) {
        for (const resolver of rec.audioResolvers) {
          try {
            const res = await invokeSingleAudioResolver(resolver, song, quality);
            if (res && res.url && /^https?:\/\//i.test(res.url)) {
              return Object.assign({ pluginId: rec.id }, res);
            }
          } catch {}
        }
      }
      return null;
    },
)MELUNE_JS";

constexpr char kJsBootstrapHandlersPart2[] = R"MELUNE_JS(
    async searchAudioCandidates({ pluginId, song, quality }) {
      const targets = [];
      if (pluginId) {
        const rec = plugins.get(pluginId);
        if (rec && rec.audioResolvers.length) targets.push(rec);
      } else {
        for (const rec of plugins.values()) {
          if (rec.audioResolvers.length) targets.push(rec);
        }
      }
      if (!targets.length) return { candidates: [], diagnostics: [] };

      const settled = await Promise.all(targets.map(async (rec) => {
        const found = [];
        let hadErr = '';
        for (const r of rec.audioResolvers) {
          if (typeof r.searchCandidates !== 'function') continue;
          try {
            const list = await withTimeout(r.searchCandidates(song, quality), 8500);
            if (Array.isArray(list)) {
              for (const c of list) {
                if (c) found.push(Object.assign({ pluginId: rec.id }, c));
              }
            }
          } catch (e) {
            hadErr = String((e && e.message) || '\u626b\u63cf\u5931\u8d25');
          }
        }
        const status = found.length > 0 ? 'matched' : (hadErr ? 'error' : 'empty');
        return {
          found,
          diag: {
            pluginId: rec.id,
            pluginName: (rec.manifest && rec.manifest.name) || rec.id,
            count: found.length,
            status,
            hint: hadErr || undefined,
          },
        };
      }));

      const merged = [];
      const diagnostics = [];
      for (const row of settled) {
        for (const item of row.found) merged.push(item);
        diagnostics.push(row.diag);
      }
      merged.sort((a, b) => (Number(b.score) || 0) - (Number(a.score) || 0));
      return { candidates: merged.slice(0, 20), diagnostics };
    },

    async resolveAudioCandidate({ pluginId, candidate, quality, expectedDurationSec }) {
      const targets = [];
      const preferredId = pluginId || (candidate && candidate.pluginId) || '';
      if (preferredId && plugins.has(preferredId)) {
        targets.push(plugins.get(preferredId));
      }
      for (const rec of plugins.values()) {
        if (rec.id !== preferredId && rec.audioResolvers.length) targets.push(rec);
      }
      for (const rec of targets) {
        for (const r of rec.audioResolvers) {
          if (typeof r.resolveCandidate !== 'function') continue;
          try {
            const res = await r.resolveCandidate(candidate, quality, expectedDurationSec || 0);
            if (res && res.url && /^https?:\/\//i.test(res.url)) {
              return Object.assign({ pluginId: rec.id }, res);
            }
          } catch {}
        }
      }
      return null;
    },

    async searchPluginTracks({ pluginId, providerId, query, page, pageSize }) {
      const kw = String(query || '').trim();
      if (!kw) return { songs: [], total: 0 };
      const cleanTarget = String(providerId || pluginId || '').trim();
      for (const rec of plugins.values()) {
        if (!rec.searchProviders.length) continue;
        for (const sp of rec.searchProviders) {
          const spId = String(sp.id || rec.id).trim();
          if (cleanTarget && spId !== cleanTarget && rec.id !== cleanTarget) continue;
          try {
            const res = await sp.search(kw, page || 1, pageSize || 30);
            const rawSongs = Array.isArray(res && res.songs) ? res.songs : [];
            const songs = rawSongs.map((s) => Object.assign({}, s, { sourcePluginId: s.sourcePluginId || rec.id }));
            return { songs, total: Number((res && res.total) != null ? res.total : songs.length) || songs.length };
          } catch {
            return { songs: [], total: 0 };
          }
        }
      }
      return { songs: [], total: 0 };
    },

    async filterLyrics({ lyrics, song }) {
      if (!lyrics || !Array.isArray(lyrics.lines) || !lyrics.lines.length) return lyrics;
      let current = lyrics;
      for (const rec of plugins.values()) {
        for (const filter of rec.lyricFilters) {
          try {
            const next = await filter(current, song);
            if (next && Array.isArray(next.lines)) current = next;
          } catch {}
        }
      }
      return current;
    },

    async provideLyrics({ pluginId, song }) {
      if (!song) return null;
      const targets = pluginId ? (plugins.has(pluginId) ? [plugins.get(pluginId)] : []) : Array.from(plugins.values());
      for (const rec of targets) {
        for (const provider of rec.lyricProviders) {
          try {
            const res = await provider.getLyrics(song);
            if (res && (String(res.lyric || '').trim() || String(res.crlyric || '').trim())) {
              return Object.assign({ pluginId: rec.id }, res);
            }
          } catch {}
        }
      }
      return null;
    },

    async getSourceWorkspace({ pluginId, action, workspaceId, workspaceAction, payload, options }) {
      const mode = String(action || 'list').trim();
      if (mode === 'list') {
        const out = [];
        const targets = pluginId ? (plugins.has(pluginId) ? [plugins.get(pluginId)] : []) : Array.from(plugins.values());
        for (const rec of targets) {
          for (const provider of rec.sourceWorkspaceProviders) {
            try {
              const raw = await provider.listWorkspaces();
              if (!Array.isArray(raw)) continue;
              for (const ws of raw) {
                const wsId = String((ws && ws.id) || '').trim();
                const wsLabel = String((ws && ws.label) || '').trim();
                if (!wsId || !wsLabel) continue;
                out.push({
                  id: wsId,
                  key: rec.id + ':' + wsId,
                  pluginId: rec.id,
                  pluginName: (rec.manifest && rec.manifest.name) || rec.id,
                  label: wsLabel,
                  shortLabel: (ws.shortLabel && String(ws.shortLabel).trim()) || wsLabel,
                  badge: ws.badge || null,
                  accentColor: ws.accentColor || null,
                  icon: ws.icon || null,
                });
              }
            } catch {}
          }
        }
        return out;
      }
      const rec = plugins.get(pluginId);
      if (!rec || !rec.sourceWorkspaceProviders.length) return null;
      const provider = rec.sourceWorkspaceProviders[0];
      if (mode === 'homeFeed') {
        const feed = await provider.getHomeFeed(workspaceId, options || {});
        if (!feed || typeof feed !== 'object') return null;
        if (Array.isArray(feed.tracks)) {
          feed.tracks = feed.tracks.map((s) => Object.assign({}, s, {
            sourcePluginId: s.sourcePluginId || pluginId,
            sourcePlatform: s.sourcePlatform || (workspaceId !== 'omni' ? workspaceId : undefined),
          }));
        }
        return feed;
      }
      if (mode === 'profile') {
        return await provider.getProfile(workspaceId);
      }
      if (mode === 'action' || mode === 'dispatchAction') {
        const actName = workspaceAction || (payload && payload.action) || '';
        if (typeof provider.onAction === 'function') {
          await provider.onAction(workspaceId, actName, payload || {});
          return { ok: true };
        }
        if (rec.panelProvider && typeof rec.panelProvider.onAction === 'function') {
          await rec.panelProvider.onAction(actName, payload || {});
          return { ok: true };
        }
        return { ok: false };
      }
      return null;
    },

    async dispatchTrackChange({ track }) {
      for (const rec of plugins.values()) {
        for (const fn of rec.onTrackChangeHandlers) {
          try { fn(track || null); } catch {}
        }
      }
      return { ok: true };
    },

    async dispatchAuthLogin({ userid }) {
      for (const rec of plugins.values()) {
        for (const fn of rec.onAuthLoginHandlers) {
          try { await fn(String(userid || '')); } catch {}
        }
      }
      return { ok: true };
    },

    async dispatchDownloadProgress({ event }) {
      for (const rec of plugins.values()) {
        for (const fn of rec.downloadProgressHandlers) {
          try { fn(event || {}); } catch {}
        }
      }
      return { ok: true };
    },

    async enqueueMediaDownload({ songs, playlistName }) {
      const list = Array.isArray(songs) ? songs : [];
      if (!list.length) return { ok: false, error: '\u6ca1\u6709\u53ef\u4e0b\u8f7d\u66f2\u76ee' };
      for (const rec of plugins.values()) {
        for (const h of rec.mediaDownloaders) {
          try {
            if (h && typeof h.enqueueTracks === 'function') {
              await h.enqueueTracks(list, { playlistName: String(playlistName || '') });
              return { ok: true, pluginId: rec.id };
            }
            if (typeof h === 'function') {
              await h(list, { playlistName: String(playlistName || '') });
              return { ok: true, pluginId: rec.id };
            }
          } catch (e) {
            return { ok: false, error: String((e && e.message) || e || '\u63d2\u4ef6\u4e0b\u8f7d\u5931\u8d25') };
          }
        }
      }
      return { ok: false, error: '\u672a\u542f\u7528\u6b4c\u66f2\u4e0b\u8f7d\u63d2\u4ef6' };
    },

    async runLaunchHooks() {
      for (const rec of plugins.values()) {
        for (const fn of rec.onAppLaunchHandlers) {
          try { await fn(); } catch {}
        }
      }
      return { ok: true };
    },
  };

  window.__meluneDispatch = async function(callId, method, args) {
    try {
      const h = handlers[method];
      if (!h) throw new Error('Unknown sandbox method: ' + method);
      const out = await h(args || {});
      __meluneNative.onDispatchResult(callId, true, JSON.stringify(out === undefined ? null : out));
    } catch (e) {
      __meluneNative.onDispatchResult(callId, false, String((e && e.message) || e || 'Sandbox error'));
    }
  };
})();
)MELUNE_JS";

// ============================================================================
// Section 7: QuickJS Helpers & Runtime Snapshot / Shared Core
// ============================================================================

struct RuntimeSnapshot {
  std::string active_account_json = "null";
  std::string accounts_json = "[]";
  std::string current_track_json = "null";
  bool is_playing = false;
  std::string connect_status_json = kDefaultConnectStatusJson;
  std::string listen_together_status_json = kDefaultListenTogetherStatusJson;
};

struct TimerEntry {
  int32_t id = 0;
  std::chrono::steady_clock::time_point deadline;
  int64_t interval_ms = 0;
  bool is_interval = false;
};

std::string JsToStdString(JSContext* ctx, JSValueConst val) {
  size_t len = 0;
  const char* raw = JS_ToCStringLen(ctx, &len, val);
  if (raw == nullptr) {
    return std::string();
  }
  std::string out(raw, len);
  JS_FreeCString(ctx, raw);
  return out;
}

std::string ExtractJsException(JSContext* ctx) {
  JSValue exc = JS_GetException(ctx);
  if (JS_IsNull(exc) || JS_IsUndefined(exc)) {
    JS_FreeValue(ctx, exc);
    return "Unknown JS exception";
  }
  std::string msg = JsToStdString(ctx, exc);
  JSValue stack = JS_GetPropertyStr(ctx, exc, "stack");
  if (!JS_IsUndefined(stack) && !JS_IsNull(stack)) {
    const std::string stack_str = JsToStdString(ctx, stack);
    if (!stack_str.empty()) {
      msg += "\n" + stack_str;
    }
  }
  JS_FreeValue(ctx, stack);
  JS_FreeValue(ctx, exc);
  return msg;
}

void PumpPendingJobs(JSRuntime* rt, JSContext* ctx) {
  if (rt == nullptr) {
    return;
  }
  for (;;) {
    JSContext* job_ctx = nullptr;
    const int ret = JS_ExecutePendingJob(rt, &job_ctx);
    if (ret <= 0) {
      if (ret < 0) {
        const std::string err = ExtractJsException(job_ctx != nullptr ? job_ctx : ctx);
        DebugLog("Unhandled Promise rejection: " + err);
      }
      break;
    }
  }
}

struct SharedCore {
  explicit SharedCore(std::string version)
      : app_version(std::move(version)),
        start_time(std::chrono::steady_clock::now()) {}

  std::string app_version;
  std::chrono::steady_clock::time_point start_time;

  std::atomic<bool> stopping{false};
  std::atomic<int32_t> call_seq{1};

  // Runtime snapshot (mutex-protected for synchronous JS reads).
  std::mutex snapshot_mu;
  RuntimeSnapshot snapshot;

  // Persistent atomic KV store.
  PluginKvStore kv_store;

  // QuickJS worker thread task queue.
  std::mutex worker_mu;
  std::condition_variable worker_cv;
  std::deque<std::function<void(JSContext*)>> worker_tasks;

  // QuickJS worker thread-confined timers (no mutex needed; touched only on worker thread).
  std::unordered_map<int32_t, TimerEntry> timers;

  // UI thread task queue & message-only window.
  std::mutex ui_mu;
  HWND ui_hwnd = nullptr;
  std::deque<std::function<void()>> ui_tasks;

  // UI-thread-owned Flutter MethodChannel & pending MethodResults.
  std::mutex pending_mu;
  std::unordered_map<
      int32_t,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>>
      pending_results;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;

  void PostWorkerTask(std::function<void(JSContext*)> task) {
    {
      std::lock_guard<std::mutex> lock(worker_mu);
      if (stopping.load()) {
        return;
      }
      worker_tasks.push_back(std::move(task));
    }
    worker_cv.notify_one();
  }

  void PostUiTask(std::function<void()> task) {
    HWND target = nullptr;
    {
      std::lock_guard<std::mutex> lock(ui_mu);
      if (stopping.load() || ui_hwnd == nullptr) {
        return;
      }
      ui_tasks.push_back(std::move(task));
      target = ui_hwnd;
    }
    if (target != nullptr) {
      PostMessageW(target, kWmRunUiTasks, 0, 0);
    }
  }

  void DrainUiTasks() {
    std::deque<std::function<void()>> batch;
    {
      std::lock_guard<std::mutex> lock(ui_mu);
      batch.swap(ui_tasks);
    }
    while (!batch.empty()) {
      auto fn = std::move(batch.front());
      batch.pop_front();
      if (fn) {
        fn();
      }
    }
  }

  void CompleteDispatchResult(int32_t call_id,
                              bool ok,
                              const std::string& payload) {
    PostUiTask([this, call_id, ok, payload]() {
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> res;
      {
        std::lock_guard<std::mutex> lock(pending_mu);
        const auto it = pending_results.find(call_id);
        if (it == pending_results.end()) {
          return;
        }
        res = std::move(it->second);
        pending_results.erase(it);
      }
      if (!res) {
        return;
      }
      if (ok) {
        res->Success(flutter::EncodableValue(payload));
      } else {
        res->Error("PLUGIN_JS_ERROR", payload);
      }
    });
  }

  void DeliverHostResolutionToJs(int32_t req_id, const std::string& json_str) {
    PostWorkerTask([req_id, json_str](JSContext* ctx) {
      if (ctx == nullptr) {
        return;
      }
      JSValue global = JS_GetGlobalObject(ctx);
      JSValue fn = JS_GetPropertyStr(ctx, global, "__meluneResolveHost");
      if (JS_IsFunction(ctx, fn)) {
        JSValue parsed = JS_ParseJSON(ctx, json_str.c_str(), json_str.size(),
                                      "<host_reply>");
        if (JS_IsException(parsed)) {
          DebugLog("Failed parsing host reply JSON: " +
                   ExtractJsException(ctx));
          parsed = JS_NULL;
        }
        JSValue argv[2] = {JS_NewInt32(ctx, req_id), parsed};
        JSValue ret = JS_Call(ctx, fn, global, 2, argv);
        if (JS_IsException(ret)) {
          DebugLog("__meluneResolveHost error: " + ExtractJsException(ctx));
        }
        JS_FreeValue(ctx, ret);
        JS_FreeValue(ctx, argv[0]);
        JS_FreeValue(ctx, argv[1]);
      }
      JS_FreeValue(ctx, fn);
      JS_FreeValue(ctx, global);
    });
  }
};

// ============================================================================
// Section 8: QuickJS Native Host Bindings (`globalThis.__meluneNative`)
// ============================================================================

struct WorkerContextHolder {
  std::shared_ptr<SharedCore> core;
};

SharedCore* CoreFromJs(JSContext* ctx) {
  auto* holder = static_cast<WorkerContextHolder*>(JS_GetContextOpaque(ctx));
  return holder != nullptr ? holder->core.get() : nullptr;
}

std::shared_ptr<SharedCore> SharedCoreFromJs(JSContext* ctx) {
  auto* holder = static_cast<WorkerContextHolder*>(JS_GetContextOpaque(ctx));
  return holder != nullptr ? holder->core : nullptr;
}

JSValue JsNativeOnDispatchResult(JSContext* ctx,
                                 JSValueConst /*this_val*/,
                                 int argc,
                                 JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr || argc < 3) {
    return JS_UNDEFINED;
  }
  int32_t call_id = 0;
  if (JS_ToInt32(ctx, &call_id, argv[0]) != 0) {
    return JS_UNDEFINED;
  }
  const int ok_int = JS_ToBool(ctx, argv[1]);
  const std::string payload = JsToStdString(ctx, argv[2]);
  core->CompleteDispatchResult(call_id, ok_int > 0, payload);
  return JS_UNDEFINED;
}

JSValue JsNativeMd5HexSync(JSContext* ctx,
                           JSValueConst /*this_val*/,
                           int argc,
                           JSValueConst* argv) {
  const std::string text = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  const std::string hex = ComputeCngHashHex(BCRYPT_MD5_ALGORITHM, text);
  return JS_NewStringLen(ctx, hex.data(), hex.size());
}

JSValue JsNativeSha256HexSync(JSContext* ctx,
                              JSValueConst /*this_val*/,
                              int argc,
                              JSValueConst* argv) {
  const std::string text = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  const std::string hex = ComputeCngHashHex(BCRYPT_SHA256_ALGORITHM, text);
  return JS_NewStringLen(ctx, hex.data(), hex.size());
}

JSValue JsNativeAes128EcbHexSync(JSContext* ctx,
                                 JSValueConst /*this_val*/,
                                 int argc,
                                 JSValueConst* argv) {
  const std::string plain = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  const std::string key = argc >= 2 ? JsToStdString(ctx, argv[1]) : "";
  const std::string hex = Aes128EcbHex(plain, key);
  return JS_NewStringLen(ctx, hex.data(), hex.size());
}

JSValue JsNativeAesEncryptSync(JSContext* ctx,
                               JSValueConst /*this_val*/,
                               int argc,
                               JSValueConst* argv) {
  const std::string plain = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  const std::string key = argc >= 2 ? JsToStdString(ctx, argv[1]) : "";
  const std::string mode =
      argc >= 3 ? JsToStdString(ctx, argv[2]) : "aes-128-ecb";
  const std::string iv = argc >= 4 ? JsToStdString(ctx, argv[3]) : "";
  const std::string out_enc = argc >= 5 ? JsToStdString(ctx, argv[4]) : "hex";
  const std::string res = AesEncryptString(plain, key, mode, iv, out_enc);
  return JS_NewStringLen(ctx, res.data(), res.size());
}

JSValue JsNativeAesDecryptSync(JSContext* ctx,
                               JSValueConst /*this_val*/,
                               int argc,
                               JSValueConst* argv) {
  const std::string cipher = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  const std::string key = argc >= 2 ? JsToStdString(ctx, argv[1]) : "";
  const std::string mode =
      argc >= 3 ? JsToStdString(ctx, argv[2]) : "aes-128-ecb";
  const std::string iv = argc >= 4 ? JsToStdString(ctx, argv[3]) : "";
  const std::string in_enc = argc >= 5 ? JsToStdString(ctx, argv[4]) : "hex";
  const std::string res = AesDecryptString(cipher, key, mode, iv, in_enc);
  return JS_NewStringLen(ctx, res.data(), res.size());
}

JSValue JsNativeBase64EncodeSync(JSContext* ctx,
                                 JSValueConst /*this_val*/,
                                 int argc,
                                 JSValueConst* argv) {
  const std::string text = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  const std::string b64 = Base64Encode(
      reinterpret_cast<const uint8_t*>(text.data()), text.size());
  return JS_NewStringLen(ctx, b64.data(), b64.size());
}

JSValue JsNativeBase64DecodeSync(JSContext* ctx,
                                 JSValueConst /*this_val*/,
                                 int argc,
                                 JSValueConst* argv) {
  const std::string b64 = argc >= 1 ? JsToStdString(ctx, argv[0]) : "";
  std::vector<uint8_t> bytes;
  if (!Base64Decode(b64, &bytes)) {
    return JS_NewString(ctx, "");
  }
  return JS_NewStringLen(ctx, reinterpret_cast<const char*>(bytes.data()),
                         bytes.size());
}

JSValue JsNativeGetActiveAccountJsonSync(JSContext* ctx,
                                         JSValueConst /*this_val*/,
                                         int /*argc*/,
                                         JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) return JS_NewString(ctx, "null");
  std::lock_guard<std::mutex> lock(core->snapshot_mu);
  return JS_NewStringLen(ctx, core->snapshot.active_account_json.data(),
                         core->snapshot.active_account_json.size());
}

JSValue JsNativeListAccountsJsonSync(JSContext* ctx,
                                     JSValueConst /*this_val*/,
                                     int /*argc*/,
                                     JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) return JS_NewString(ctx, "[]");
  std::lock_guard<std::mutex> lock(core->snapshot_mu);
  return JS_NewStringLen(ctx, core->snapshot.accounts_json.data(),
                         core->snapshot.accounts_json.size());
}

JSValue JsNativeGetCurrentTrackJsonSync(JSContext* ctx,
                                        JSValueConst /*this_val*/,
                                        int /*argc*/,
                                        JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) return JS_NewString(ctx, "null");
  std::lock_guard<std::mutex> lock(core->snapshot_mu);
  return JS_NewStringLen(ctx, core->snapshot.current_track_json.data(),
                         core->snapshot.current_track_json.size());
}

JSValue JsNativeIsPlayingSync(JSContext* ctx,
                              JSValueConst /*this_val*/,
                              int /*argc*/,
                              JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) return JS_NewBool(ctx, false);
  std::lock_guard<std::mutex> lock(core->snapshot_mu);
  return JS_NewBool(ctx, core->snapshot.is_playing);
}

JSValue JsNativeGetConnectStatusJsonSync(JSContext* ctx,
                                         JSValueConst /*this_val*/,
                                         int /*argc*/,
                                         JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) return JS_NewString(ctx, kDefaultConnectStatusJson);
  std::lock_guard<std::mutex> lock(core->snapshot_mu);
  return JS_NewStringLen(ctx, core->snapshot.connect_status_json.data(),
                         core->snapshot.connect_status_json.size());
}

JSValue JsNativeGetListenTogetherStatusJsonSync(JSContext* ctx,
                                                JSValueConst /*this_val*/,
                                                int /*argc*/,
                                                JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) {
    return JS_NewString(ctx, kDefaultListenTogetherStatusJson);
  }
  std::lock_guard<std::mutex> lock(core->snapshot_mu);
  return JS_NewStringLen(ctx, core->snapshot.listen_together_status_json.data(),
                         core->snapshot.listen_together_status_json.size());
}

JSValue JsNativeStorageGet(JSContext* ctx,
                           JSValueConst /*this_val*/,
                           int argc,
                           JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr || argc < 2) {
    return JS_NULL;
  }
  const std::string plugin_id = JsToStdString(ctx, argv[0]);
  const std::string key = JsToStdString(ctx, argv[1]);
  const std::optional<std::string> val = core->kv_store.Get(plugin_id, key);
  if (!val.has_value()) {
    return JS_NULL;
  }
  return JS_NewStringLen(ctx, val->data(), val->size());
}

JSValue JsNativeStorageSet(JSContext* ctx,
                           JSValueConst /*this_val*/,
                           int argc,
                           JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr || argc < 3) {
    return JS_UNDEFINED;
  }
  const std::string plugin_id = JsToStdString(ctx, argv[0]);
  const std::string key = JsToStdString(ctx, argv[1]);
  const std::string value = JsToStdString(ctx, argv[2]);
  core->kv_store.Set(plugin_id, key, value);
  return JS_UNDEFINED;
}

JSValue JsNativeStorageRemove(JSContext* ctx,
                              JSValueConst /*this_val*/,
                              int argc,
                              JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr || argc < 2) {
    return JS_UNDEFINED;
  }
  const std::string plugin_id = JsToStdString(ctx, argv[0]);
  const std::string key = JsToStdString(ctx, argv[1]);
  core->kv_store.Remove(plugin_id, key);
  return JS_UNDEFINED;
}

JSValue JsNativeStorageKeys(JSContext* ctx,
                            JSValueConst /*this_val*/,
                            int argc,
                            JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  JSValue arr = JS_NewArray(ctx);
  if (core == nullptr || argc < 1) {
    return arr;
  }
  const std::string plugin_id = JsToStdString(ctx, argv[0]);
  const std::vector<std::string> keys = core->kv_store.Keys(plugin_id);
  for (uint32_t i = 0; i < static_cast<uint32_t>(keys.size()); ++i) {
    JS_SetPropertyUint32(
        ctx, arr, i,
        JS_NewStringLen(ctx, keys[i].data(), keys[i].size()));
  }
  return arr;
}

JSValue JsNativeHttpRequest(JSContext* ctx,
                            JSValueConst /*this_val*/,
                            int argc,
                            JSValueConst* argv) {
  std::shared_ptr<SharedCore> core = SharedCoreFromJs(ctx);
  if (!core || argc < 2) {
    return JS_UNDEFINED;
  }
  int32_t req_id = 0;
  if (JS_ToInt32(ctx, &req_id, argv[0]) != 0) {
    return JS_UNDEFINED;
  }
  const std::string options_json = JsToStdString(ctx, argv[1]);

  std::thread([core = std::move(core), req_id, options_json]() {
    if (core->stopping.load()) {
      return;
    }
    const std::string reply_json = ExecuteWinHttpRequest(options_json);
    if (core->stopping.load()) {
      return;
    }
    core->DeliverHostResolutionToJs(req_id, reply_json);
  }).detach();

  return JS_UNDEFINED;
}

JSValue JsNativeHostInvoke(JSContext* ctx,
                           JSValueConst /*this_val*/,
                           int argc,
                           JSValueConst* argv) {
  std::shared_ptr<SharedCore> core = SharedCoreFromJs(ctx);
  if (!core || argc < 4) {
    return JS_UNDEFINED;
  }
  int32_t req_id = 0;
  if (JS_ToInt32(ctx, &req_id, argv[0]) != 0) {
    return JS_UNDEFINED;
  }
  const std::string plugin_id = JsToStdString(ctx, argv[1]);
  const std::string method = JsToStdString(ctx, argv[2]);
  const std::string args_json = JsToStdString(ctx, argv[3]);

  core->PostUiTask([core, req_id, plugin_id, method, args_json]() {
    if (core->stopping.load() || core->channel == nullptr) {
      return;
    }
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("pluginId")] =
        flutter::EncodableValue(plugin_id);
    payload[flutter::EncodableValue("method")] =
        flutter::EncodableValue(method);
    payload[flutter::EncodableValue("argsJson")] =
        flutter::EncodableValue(args_json);

    std::weak_ptr<SharedCore> weak_core = core;
    auto callback = std::make_unique<
        flutter::MethodResultFunctions<flutter::EncodableValue>>(
        [weak_core, req_id](const flutter::EncodableValue* res) {
          if (auto locked = weak_core.lock(); locked && !locked->stopping.load()) {
            locked->DeliverHostResolutionToJs(req_id, EncodableValueToJson(res));
          }
        },
        [weak_core, req_id](const std::string& code,
                            const std::string& msg,
                            const flutter::EncodableValue* /*details*/) {
          if (auto locked = weak_core.lock(); locked && !locked->stopping.load()) {
            JsonValue err = JsonValue::MakeObject();
            err.obj_val["__error"] =
                JsonValue::MakeString(msg.empty() ? code : msg);
            locked->DeliverHostResolutionToJs(req_id, SerializeJsonValue(err));
          }
        },
        [weak_core, req_id]() {
          if (auto locked = weak_core.lock(); locked && !locked->stopping.load()) {
            locked->DeliverHostResolutionToJs(req_id, "null");
          }
        });

    core->channel->InvokeMethod(
        "hostBridgeCall",
        std::make_unique<flutter::EncodableValue>(std::move(payload)),
        std::move(callback));
  });

  return JS_UNDEFINED;
}

JSValue JsNativeEmitHostEvent(JSContext* ctx,
                              JSValueConst /*this_val*/,
                              int argc,
                              JSValueConst* argv) {
  std::shared_ptr<SharedCore> core = SharedCoreFromJs(ctx);
  if (!core || argc < 3) {
    return JS_UNDEFINED;
  }
  const std::string plugin_id = JsToStdString(ctx, argv[0]);
  const std::string method = JsToStdString(ctx, argv[1]);
  const std::string args_json = JsToStdString(ctx, argv[2]);

  core->PostUiTask([core, plugin_id, method, args_json]() {
    if (core->stopping.load() || core->channel == nullptr) {
      return;
    }
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("pluginId")] =
        flutter::EncodableValue(plugin_id);
    payload[flutter::EncodableValue("method")] =
        flutter::EncodableValue(method);
    payload[flutter::EncodableValue("argsJson")] =
        flutter::EncodableValue(args_json);
    core->channel->InvokeMethod(
        "hostBridgeCall",
        std::make_unique<flutter::EncodableValue>(std::move(payload)), nullptr);
  });

  return JS_UNDEFINED;
}

JSValue JsNativeSetTimer(JSContext* ctx,
                         JSValueConst /*this_val*/,
                         int argc,
                         JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr || argc < 3) {
    return JS_UNDEFINED;
  }
  int32_t timer_id = 0;
  double delay_ms = 0.0;
  if (JS_ToInt32(ctx, &timer_id, argv[0]) != 0 ||
      JS_ToFloat64(ctx, &delay_ms, argv[1]) != 0) {
    return JS_UNDEFINED;
  }
  const bool is_interval = JS_ToBool(ctx, argv[2]) > 0;
  if (!std::isfinite(delay_ms) || delay_ms < 0.0) {
    delay_ms = 0.0;
  }
  // Cap single delay to 30 days to avoid steady_clock overflow.
  constexpr double kMaxDelayMs = 30.0 * 24.0 * 3600.0 * 1000.0;
  if (delay_ms > kMaxDelayMs) {
    delay_ms = kMaxDelayMs;
  }
  const int64_t ms = static_cast<int64_t>(delay_ms);

  TimerEntry entry;
  entry.id = timer_id;
  entry.interval_ms = is_interval ? std::max<int64_t>(1, ms) : 0;
  entry.is_interval = is_interval;
  entry.deadline =
      std::chrono::steady_clock::now() + std::chrono::milliseconds(ms);
  core->timers[timer_id] = entry;
  return JS_UNDEFINED;
}

JSValue JsNativeClearTimer(JSContext* ctx,
                           JSValueConst /*this_val*/,
                           int argc,
                           JSValueConst* argv) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr || argc < 1) {
    return JS_UNDEFINED;
  }
  int32_t timer_id = 0;
  if (JS_ToInt32(ctx, &timer_id, argv[0]) == 0) {
    core->timers.erase(timer_id);
  }
  return JS_UNDEFINED;
}

JSValue JsNativeConsoleLog(JSContext* ctx,
                           JSValueConst /*this_val*/,
                           int argc,
                           JSValueConst* argv) {
  const std::string level = argc >= 1 ? JsToStdString(ctx, argv[0]) : "info";
  const std::string msg = argc >= 2 ? JsToStdString(ctx, argv[1]) : "";
  DebugLog("[" + level + "] " + msg);
  return JS_UNDEFINED;
}

JSValue JsNativeNowMs(JSContext* ctx,
                      JSValueConst /*this_val*/,
                      int /*argc*/,
                      JSValueConst* /*argv*/) {
  SharedCore* core = CoreFromJs(ctx);
  if (core == nullptr) {
    return JS_NewFloat64(ctx, 0.0);
  }
  const auto elapsed = std::chrono::steady_clock::now() - core->start_time;
  const double ms =
      std::chrono::duration<double, std::milli>(elapsed).count();
  return JS_NewFloat64(ctx, ms);
}

void InstallNativeBridge(JSContext* ctx) {
  JSValue global = JS_GetGlobalObject(ctx);
  JSValue bridge = JS_NewObject(ctx);

  auto bind = [&](const char* name, JSCFunction* fn, int argc) {
    JS_SetPropertyStr(ctx, bridge, name, JS_NewCFunction(ctx, fn, name, argc));
  };

  // Dispatch resolution (exact Android name + alias).
  bind("onDispatchResult", JsNativeOnDispatchResult, 3);
  bind("resolve", JsNativeOnDispatchResult, 3);

  // Synchronous CNG BCrypt crypto (exact Android names + extended aliases).
  bind("md5HexSync", JsNativeMd5HexSync, 1);
  bind("md5Hex", JsNativeMd5HexSync, 1);
  bind("sha256HexSync", JsNativeSha256HexSync, 1);
  bind("sha256Hex", JsNativeSha256HexSync, 1);
  bind("aes128EcbHexSync", JsNativeAes128EcbHexSync, 2);
  bind("aesEncryptSync", JsNativeAesEncryptSync, 5);
  bind("aesEncrypt", JsNativeAesEncryptSync, 5);
  bind("aesDecryptSync", JsNativeAesDecryptSync, 5);
  bind("aesDecrypt", JsNativeAesDecryptSync, 5);
  bind("base64EncodeSync", JsNativeBase64EncodeSync, 1);
  bind("base64Encode", JsNativeBase64EncodeSync, 1);
  bind("base64DecodeSync", JsNativeBase64DecodeSync, 1);
  bind("base64Decode", JsNativeBase64DecodeSync, 1);

  // Synchronous runtime snapshot accessors (exact Android names + aliases).
  bind("getActiveAccountJsonSync", JsNativeGetActiveAccountJsonSync, 0);
  bind("getActiveAccount", JsNativeGetActiveAccountJsonSync, 0);
  bind("listAccountsJsonSync", JsNativeListAccountsJsonSync, 0);
  bind("listAccounts", JsNativeListAccountsJsonSync, 0);
  bind("getCurrentTrackJsonSync", JsNativeGetCurrentTrackJsonSync, 0);
  bind("getCurrentTrack", JsNativeGetCurrentTrackJsonSync, 0);
  bind("isPlayingSync", JsNativeIsPlayingSync, 0);
  bind("isPlaying", JsNativeIsPlayingSync, 0);
  bind("getConnectStatusJsonSync", JsNativeGetConnectStatusJsonSync, 0);
  bind("getConnectStatus", JsNativeGetConnectStatusJsonSync, 0);
  bind("getListenTogetherStatusJsonSync",
       JsNativeGetListenTogetherStatusJsonSync, 0);
  bind("getListenTogetherStatus", JsNativeGetListenTogetherStatusJsonSync, 0);

  // Isolated plugin KV storage.
  bind("storageGet", JsNativeStorageGet, 2);
  bind("storageSet", JsNativeStorageSet, 3);
  bind("storageRemove", JsNativeStorageRemove, 2);
  bind("storageKeys", JsNativeStorageKeys, 1);

  // Async WinHTTP & Flutter host callbacks.
  bind("httpRequest", JsNativeHttpRequest, 2);
  bind("hostInvoke", JsNativeHostInvoke, 4);
  bind("postHostAction", JsNativeHostInvoke, 4);
  bind("emitHostEvent", JsNativeEmitHostEvent, 3);

  // Internal runtime support (timers, console, monotonic clock).
  bind("setTimer", JsNativeSetTimer, 3);
  bind("clearTimer", JsNativeClearTimer, 1);
  bind("consoleLog", JsNativeConsoleLog, 2);
  bind("nowMs", JsNativeNowMs, 0);

  JS_SetPropertyStr(ctx, global, "__meluneNative", bridge);
  JS_FreeValue(ctx, global);
}

int JsInterruptCallback(JSContext* /*ctx*/, void* opaque) {
  auto* core = static_cast<SharedCore*>(opaque);
  return (core != nullptr && core->stopping.load()) ? 1 : 0;
}

bool EvalChunk(JSContext* ctx,
               const char* code,
               size_t len,
               const char* filename,
               std::string* err_out) {
  JSValue val = JS_Eval(ctx, code, len, filename, JS_EVAL_TYPE_GLOBAL);
  if (JS_IsException(val)) {
    if (err_out != nullptr) {
      *err_out = ExtractJsException(ctx);
    }
    JS_FreeValue(ctx, val);
    return false;
  }
  JS_FreeValue(ctx, val);
  return true;
}

bool BootstrapQuickJsContext(JSContext* ctx,
                             const std::string& app_version,
                             std::string* err_out) {
  InstallNativeBridge(ctx);

  // Inject window.__meluneAppVersion before bootstrap runs.
  JSValue global = JS_GetGlobalObject(ctx);
  JS_SetPropertyStr(
      ctx, global, "__meluneAppVersion",
      JS_NewStringLen(ctx, app_version.data(), app_version.size()));
  JS_FreeValue(ctx, global);

  if (!EvalChunk(ctx, kJsPolyfillsCore, sizeof(kJsPolyfillsCore) - 1,
                 "<melune-polyfills-core>", err_out)) {
    return false;
  }
  if (!EvalChunk(ctx, kJsPolyfillsEncoding, sizeof(kJsPolyfillsEncoding) - 1,
                 "<melune-polyfills-encoding>", err_out)) {
    return false;
  }
  if (!EvalChunk(ctx, kJsPolyfillsUrl, sizeof(kJsPolyfillsUrl) - 1,
                 "<melune-polyfills-url>", err_out)) {
    return false;
  }

  std::string bootstrap_js;
  bootstrap_js.reserve((sizeof(kJsBootstrapCore) - 1) +
                       (sizeof(kJsBootstrapContextPart1) - 1) +
                       (sizeof(kJsBootstrapContextPart2) - 1) +
                       (sizeof(kJsBootstrapHandlersPart1) - 1) +
                       (sizeof(kJsBootstrapHandlersPart2) - 1) + 8);
  bootstrap_js.append(kJsBootstrapCore, sizeof(kJsBootstrapCore) - 1);
  bootstrap_js.push_back('\n');
  bootstrap_js.append(kJsBootstrapContextPart1,
                      sizeof(kJsBootstrapContextPart1) - 1);
  bootstrap_js.push_back('\n');
  bootstrap_js.append(kJsBootstrapContextPart2,
                      sizeof(kJsBootstrapContextPart2) - 1);
  bootstrap_js.push_back('\n');
  bootstrap_js.append(kJsBootstrapHandlersPart1,
                      sizeof(kJsBootstrapHandlersPart1) - 1);
  bootstrap_js.push_back('\n');
  bootstrap_js.append(kJsBootstrapHandlersPart2,
                      sizeof(kJsBootstrapHandlersPart2) - 1);

  return EvalChunk(ctx, bootstrap_js.data(), bootstrap_js.size(),
                   "<melune-bootstrap>", err_out);
}

void FireDueTimers(JSRuntime* rt, JSContext* ctx, SharedCore* core) {
  if (core->timers.empty()) {
    return;
  }
  const auto now = std::chrono::steady_clock::now();
  std::vector<std::pair<std::chrono::steady_clock::time_point, int32_t>> due;
  for (const auto& kv : core->timers) {
    if (kv.second.deadline <= now) {
      due.emplace_back(kv.second.deadline, kv.first);
    }
  }
  if (due.empty()) {
    return;
  }
  std::sort(due.begin(), due.end());

  JSValue global = JS_GetGlobalObject(ctx);
  JSValue fire_fn = JS_GetPropertyStr(ctx, global, "__meluneFireTimer");
  const bool callable = JS_IsFunction(ctx, fire_fn);

  for (const auto& item : due) {
    if (core->stopping.load()) {
      break;
    }
    const int32_t id = item.second;
    auto it = core->timers.find(id);
    if (it == core->timers.end()) {
      continue;  // Cleared by an earlier timer callback.
    }
    if (it->second.is_interval) {
      it->second.deadline = std::chrono::steady_clock::now() +
                            std::chrono::milliseconds(it->second.interval_ms);
    } else {
      core->timers.erase(it);
    }
    if (callable) {
      JSValue arg = JS_NewInt32(ctx, id);
      JSValue ret = JS_Call(ctx, fire_fn, global, 1, &arg);
      if (JS_IsException(ret)) {
        DebugLog("__meluneFireTimer exception: " + ExtractJsException(ctx));
      }
      JS_FreeValue(ctx, ret);
      JS_FreeValue(ctx, arg);
      PumpPendingJobs(rt, ctx);
    }
  }

  JS_FreeValue(ctx, fire_fn);
  JS_FreeValue(ctx, global);
}

unsigned __stdcall WorkerThreadEntry(void* param) {
  std::unique_ptr<WorkerContextHolder> holder(
      static_cast<WorkerContextHolder*>(param));
  if (!holder || !holder->core) {
    return 0;
  }
  SharedCore* core = holder->core.get();

  JSRuntime* rt = JS_NewRuntime();
  JSContext* ctx = nullptr;
  std::string boot_error;
  bool booted = false;

  if (rt != nullptr) {
    JS_SetMemoryLimit(rt, kJsMemoryLimitBytes);
    JS_SetMaxStackSize(rt, kJsMaxStackBytes);
    JS_SetInterruptHandler(rt, JsInterruptCallback, core);

    ctx = JS_NewContext(rt);
    if (ctx != nullptr) {
      JS_SetContextOpaque(ctx, holder.get());
      booted = BootstrapQuickJsContext(ctx, core->app_version, &boot_error);
      if (booted) {
        PumpPendingJobs(rt, ctx);
      } else {
        DebugLog("QuickJS bootstrap failed: " + boot_error);
      }
    } else {
      boot_error = "Failed to create QuickJS context";
    }
  } else {
    boot_error = "Failed to create QuickJS runtime";
  }

  // Event loop: pump tasks, pending Promise microtasks, and due timers.
  for (;;) {
    std::deque<std::function<void(JSContext*)>> batch;
    {
      std::unique_lock<std::mutex> lock(core->worker_mu);
      if (core->worker_tasks.empty() && !core->stopping.load()) {
        if (core->timers.empty()) {
          core->worker_cv.wait(lock, [core]() {
            return core->stopping.load() || !core->worker_tasks.empty();
          });
        } else {
          auto earliest = core->timers.begin()->second.deadline;
          for (const auto& kv : core->timers) {
            if (kv.second.deadline < earliest) {
              earliest = kv.second.deadline;
            }
          }
          core->worker_cv.wait_until(lock, earliest, [core]() {
            return core->stopping.load() || !core->worker_tasks.empty();
          });
        }
      }
      if (core->stopping.load()) {
        break;
      }
      batch.swap(core->worker_tasks);
    }

    if (rt != nullptr) {
      JS_UpdateStackTop(rt);
    }

    while (!batch.empty()) {
      auto task = std::move(batch.front());
      batch.pop_front();
      if (core->stopping.load()) {
        break;
      }
      if (task) {
        task(booted ? ctx : nullptr);
      }
      if (booted && rt != nullptr && ctx != nullptr) {
        PumpPendingJobs(rt, ctx);
      }
    }

    if (core->stopping.load()) {
      break;
    }

    if (booted && rt != nullptr && ctx != nullptr) {
      FireDueTimers(rt, ctx, core);
    }
  }

  core->timers.clear();
  if (ctx != nullptr) {
    JS_SetContextOpaque(ctx, nullptr);
    JS_FreeContext(ctx);
  }
  if (rt != nullptr) {
    JS_FreeRuntime(rt);
  }
  return 0;
}

LRESULT CALLBACK UiHostWndProc(HWND hwnd,
                               UINT msg,
                               WPARAM wparam,
                               LPARAM lparam) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return DefWindowProcW(hwnd, msg, wparam, lparam);
  }
  if (msg == kWmRunUiTasks) {
    auto* core =
        reinterpret_cast<SharedCore*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (core != nullptr && !core->stopping.load()) {
      core->DrainUiTasks();
    }
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

HWND CreateUiMessageWindow(SharedCore* core) {
  HINSTANCE hinst = GetModuleHandleW(nullptr);
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = UiHostWndProc;
  wc.hInstance = hinst;
  wc.lpszClassName = kUiWindowClassName;
  if (RegisterClassExW(&wc) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return nullptr;
  }
  return CreateWindowExW(0, kUiWindowClassName, L"", 0, 0, 0, 0, 0,
                         HWND_MESSAGE, nullptr, hinst, core);
}

}  // namespace

// ============================================================================
// Section 9: PluginJsEngine::Impl & MethodChannel Dispatch
// ============================================================================

struct PluginJsEngine::Impl {
  Impl(flutter::BinaryMessenger* messenger, std::string app_version)
      : core(std::make_shared<SharedCore>(
            app_version.empty() ? DefaultAppVersion()
                                : std::move(app_version))) {
    if (messenger == nullptr) {
      return;
    }

    {
      std::lock_guard<std::mutex> lock(core->ui_mu);
      core->ui_hwnd = CreateUiMessageWindow(core.get());
    }

    core->channel =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, kPluginJsChannelName,
            &flutter::StandardMethodCodec::GetInstance());

    core->channel->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) { HandleMethodCall(call, std::move(result)); });

    // Start dedicated 4 MB-stack QuickJS-ng worker thread.
    auto* holder = new WorkerContextHolder{core};
    const uintptr_t handle = _beginthreadex(
        nullptr, kWorkerThreadStackBytes, WorkerThreadEntry, holder,
        STACK_SIZE_PARAM_IS_A_RESERVATION, nullptr);
    if (handle != 0) {
      worker_thread = reinterpret_cast<HANDLE>(handle);
    } else {
      delete holder;
    }
  }

  ~Impl() {
    if (core && core->channel != nullptr) {
      core->channel->SetMethodCallHandler(nullptr);
    }

    if (core) {
      core->stopping.store(true);
      {
        std::lock_guard<std::mutex> lock(core->worker_mu);
        core->worker_tasks.clear();
      }
      core->worker_cv.notify_all();
    }

    if (worker_thread != nullptr) {
      WaitForSingleObject(worker_thread, 5000);
      CloseHandle(worker_thread);
      worker_thread = nullptr;
    }

    HWND hwnd_to_destroy = nullptr;
    if (core) {
      std::lock_guard<std::mutex> lock(core->ui_mu);
      hwnd_to_destroy = core->ui_hwnd;
      core->ui_hwnd = nullptr;
      core->ui_tasks.clear();
    }
    if (hwnd_to_destroy != nullptr) {
      SetWindowLongPtrW(hwnd_to_destroy, GWLP_USERDATA, 0);
      DestroyWindow(hwnd_to_destroy);
    }

    // Fail any pending Dart MethodResults cleanly so none are dropped on shutdown.
    if (core) {
      std::unordered_map<
          int32_t,
          std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>>
          leftover;
      {
        std::lock_guard<std::mutex> lock(core->pending_mu);
        leftover.swap(core->pending_results);
      }
      for (auto& kv : leftover) {
        if (kv.second) {
          kv.second->Error("ENGINE_DISPOSED",
                           "Plugin JS engine was disposed before completion");
        }
      }
      core->channel.reset();
    }
  }

  void CallSandboxAsync(
      const std::string& fn_name,
      std::string args_json,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    if (!core || core->stopping.load() || worker_thread == nullptr) {
      result->Error("NO_JS_ENGINE", "Headless JS runtime unavailable");
      return;
    }
    const int32_t call_id = core->call_seq.fetch_add(1);
    {
      std::lock_guard<std::mutex> lock(core->pending_mu);
      core->pending_results[call_id] = std::move(result);
    }

    std::shared_ptr<SharedCore> shared = core;
    core->PostWorkerTask([shared, call_id, fn_name,
                          args_json = std::move(args_json)](JSContext* ctx) {
      if (ctx == nullptr) {
        shared->CompleteDispatchResult(call_id, false,
                                       "QuickJS runtime failed to initialize");
        return;
      }
      JSValue global = JS_GetGlobalObject(ctx);
      JSValue dispatch_fn = JS_GetPropertyStr(ctx, global, "__meluneDispatch");
      if (!JS_IsFunction(ctx, dispatch_fn)) {
        JS_FreeValue(ctx, dispatch_fn);
        JS_FreeValue(ctx, global);
        shared->CompleteDispatchResult(
            call_id, false, "QuickJS __meluneDispatch is unavailable");
        return;
      }

      JSValue parsed_args =
          JS_ParseJSON(ctx, args_json.c_str(), args_json.size(), "<args>");
      if (JS_IsException(parsed_args)) {
        const std::string err = ExtractJsException(ctx);
        JS_FreeValue(ctx, dispatch_fn);
        JS_FreeValue(ctx, global);
        shared->CompleteDispatchResult(call_id, false,
                                       "Invalid dispatch JSON: " + err);
        return;
      }

      JSValue argv[3] = {
          JS_NewInt32(ctx, call_id),
          JS_NewStringLen(ctx, fn_name.data(), fn_name.size()),
          parsed_args,
      };
      JSValue ret = JS_Call(ctx, dispatch_fn, global, 3, argv);
      if (JS_IsException(ret)) {
        const std::string err = ExtractJsException(ctx);
        shared->CompleteDispatchResult(call_id, false, err);
      }
      JS_FreeValue(ctx, ret);
      JS_FreeValue(ctx, argv[0]);
      JS_FreeValue(ctx, argv[1]);
      JS_FreeValue(ctx, argv[2]);
      JS_FreeValue(ctx, dispatch_fn);
      JS_FreeValue(ctx, global);
    });
  }

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    const std::string& method = call.method_name();
    const flutter::EncodableMap* args = AsEncodableMap(call.arguments());

    if (method == "updateRuntimeSnapshot") {
      {
        std::lock_guard<std::mutex> lock(core->snapshot_mu);
        if (const auto* v = FindArg(args, "activeAccountJson")) {
          core->snapshot.active_account_json = EncodeSnapshotField(v, "null");
        }
        if (const auto* v = FindArg(args, "accountsJson")) {
          core->snapshot.accounts_json = EncodeSnapshotField(v, "[]");
        }
        if (const auto* v = FindArg(args, "currentTrackJson")) {
          core->snapshot.current_track_json = EncodeSnapshotField(v, "null");
        }
        if (FindArg(args, "isPlaying") != nullptr) {
          core->snapshot.is_playing = GetBoolArg(args, "isPlaying", false);
        }
        if (const auto* v = FindArg(args, "connectStatusJson")) {
          core->snapshot.connect_status_json =
              EncodeSnapshotField(v, core->snapshot.connect_status_json);
        }
        if (const auto* v = FindArg(args, "listenTogetherStatusJson")) {
          core->snapshot.listen_together_status_json =
              EncodeSnapshotField(v, core->snapshot.listen_together_status_json);
        }
      }
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (method == "loadPlugin") {
      JsonObjectBuilder jb;
      jb.AddString("id", GetStringArg(args, "id"));
      jb.AddString("code", GetStringArg(args, "code"));
      jb.AddEncodable("manifest", FindArg(args, "manifest"), "{}");
      CallSandboxAsync("loadPlugin", jb.Finish(), std::move(result));
      return;
    }

    if (method == "unloadPlugin") {
      JsonObjectBuilder jb;
      jb.AddString("id", GetStringArg(args, "id"));
      CallSandboxAsync("unloadPlugin", jb.Finish(), std::move(result));
      return;
    }

    if (method == "renderPanel") {
      JsonObjectBuilder jb;
      jb.AddString("id", GetStringArg(args, "id"));
      CallSandboxAsync("renderPanel", jb.Finish(), std::move(result));
      return;
    }

    if (method == "invokePanelAction") {
      JsonObjectBuilder jb;
      jb.AddString("id", GetStringArg(args, "id"));
      jb.AddString("action", GetStringArg(args, "action"));
      jb.AddEncodable("payload", FindArg(args, "payload"), "{}");
      CallSandboxAsync("invokePanelAction", jb.Finish(), std::move(result));
      return;
    }

    if (method == "resolveAudio") {
      JsonObjectBuilder jb;
      jb.AddString("pluginId", GetStringArg(args, "pluginId"));
      jb.AddEncodable("song", FindArg(args, "song"), "{}");
      jb.AddString("quality", GetStringArg(args, "quality", "flac"));
      jb.AddEncodable("priorityOrder", FindArg(args, "priorityOrder"), "[]");
      jb.AddEncodable("excludePluginIds", FindArg(args, "excludePluginIds"),
                      "[]");
      CallSandboxAsync("resolveAudio", jb.Finish(), std::move(result));
      return;
    }

    if (method == "searchAudioCandidates") {
      JsonObjectBuilder jb;
      jb.AddString("pluginId", GetStringArg(args, "pluginId"));
      jb.AddEncodable("song", FindArg(args, "song"), "{}");
      jb.AddString("quality", GetStringArg(args, "quality", "flac"));
      CallSandboxAsync("searchAudioCandidates", jb.Finish(), std::move(result));
      return;
    }

    if (method == "resolveAudioCandidate") {
      JsonObjectBuilder jb;
      jb.AddString("pluginId", GetStringArg(args, "pluginId"));
      jb.AddEncodable("candidate", FindArg(args, "candidate"), "{}");
      jb.AddString("quality", GetStringArg(args, "quality", "flac"));
      jb.AddDouble("expectedDurationSec",
                   GetDoubleArg(args, "expectedDurationSec", 0.0));
      CallSandboxAsync("resolveAudioCandidate", jb.Finish(), std::move(result));
      return;
    }

    if (method == "searchPluginTracks") {
      JsonObjectBuilder jb;
      jb.AddString("pluginId", GetStringArg(args, "pluginId"));
      jb.AddString("providerId", GetStringArg(args, "providerId"));
      jb.AddString("query", GetStringArg(args, "query"));
      jb.AddInt("page", GetIntArg(args, "page", 1));
      jb.AddInt("pageSize", GetIntArg(args, "pageSize", 30));
      CallSandboxAsync("searchPluginTracks", jb.Finish(), std::move(result));
      return;
    }

    if (method == "filterLyrics") {
      JsonObjectBuilder jb;
      jb.AddEncodable("lyrics", FindArg(args, "lyrics"), "{}");
      jb.AddEncodable("song", FindArg(args, "song"), "{}");
      CallSandboxAsync("filterLyrics", jb.Finish(), std::move(result));
      return;
    }

    if (method == "provideLyrics") {
      JsonObjectBuilder jb;
      jb.AddString("pluginId", GetStringArg(args, "pluginId"));
      jb.AddEncodable("song", FindArg(args, "song"), "{}");
      CallSandboxAsync("provideLyrics", jb.Finish(), std::move(result));
      return;
    }

    if (method == "getSourceWorkspace") {
      JsonObjectBuilder jb;
      jb.AddString("pluginId", GetStringArg(args, "pluginId"));
      jb.AddString("action", GetStringArg(args, "action", "list"));
      jb.AddString("workspaceId", GetStringArg(args, "workspaceId"));
      jb.AddString("workspaceAction", GetStringArg(args, "workspaceAction"));
      jb.AddEncodable("payload", FindArg(args, "payload"), "{}");
      jb.AddEncodable("options", FindArg(args, "options"), "{}");
      CallSandboxAsync("getSourceWorkspace", jb.Finish(), std::move(result));
      return;
    }

    if (method == "getPanelBadge") {
      JsonObjectBuilder jb;
      jb.AddString("id", GetStringArg(args, "id"));
      CallSandboxAsync("getPanelBadge", jb.Finish(), std::move(result));
      return;
    }

    if (method == "getPluginCapabilities") {
      JsonObjectBuilder jb;
      jb.AddString("id", GetStringArg(args, "id"));
      CallSandboxAsync("getPluginCapabilities", jb.Finish(), std::move(result));
      return;
    }

    if (method == "dispatchTrackChange") {
      JsonObjectBuilder jb;
      jb.AddEncodable("track", FindArg(args, "track"), "null");
      CallSandboxAsync("dispatchTrackChange", jb.Finish(), std::move(result));
      return;
    }

    if (method == "dispatchAuthLogin") {
      JsonObjectBuilder jb;
      jb.AddString("userid", GetStringArg(args, "userid"));
      CallSandboxAsync("dispatchAuthLogin", jb.Finish(), std::move(result));
      return;
    }

    if (method == "dispatchDownloadProgress") {
      const flutter::EncodableValue* ev = FindArg(args, "event");
      if (ev == nullptr) {
        ev = call.arguments();
      }
      JsonObjectBuilder jb;
      jb.AddEncodable("event", ev, "null");
      CallSandboxAsync("dispatchDownloadProgress", jb.Finish(),
                       std::move(result));
      return;
    }

    if (method == "enqueueMediaDownload") {
      JsonObjectBuilder jb;
      jb.AddEncodable("songs", FindArg(args, "songs"), "[]");
      jb.AddString("playlistName", GetStringArg(args, "playlistName"));
      CallSandboxAsync("enqueueMediaDownload", jb.Finish(), std::move(result));
      return;
    }

    if (method == "runLaunchHooks") {
      CallSandboxAsync("runLaunchHooks", "{}", std::move(result));
      return;
    }

    result->NotImplemented();
  }

  std::shared_ptr<SharedCore> core;
  HANDLE worker_thread = nullptr;
};

PluginJsEngine::PluginJsEngine(flutter::FlutterEngine* engine,
                               const std::string& app_version)
    : impl_(std::make_unique<Impl>(
          engine != nullptr ? engine->messenger() : nullptr,
          app_version)) {}

PluginJsEngine::PluginJsEngine(flutter::BinaryMessenger* messenger,
                               const std::wstring& app_version)
    : impl_(std::make_unique<Impl>(messenger, Utf8FromUtf16(app_version))) {}

PluginJsEngine::~PluginJsEngine() = default;
