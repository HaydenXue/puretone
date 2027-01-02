#include "napi/native_api.h"
#include "melune_audio.h"

#include <cstring>
#include <string>
#include <vector>

namespace {

struct CacheWork {
    std::string srcPath;
    std::string pcmCachePath;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    melune::CacheResult result;
};

struct FxWork {
    std::string srcPath;
    std::string dstPath;
    std::string irPath;
    std::string pcmCachePath;
    /** 整首 PCM 缓存：头段渲染时若已有完整缓存就直接用它，连解码都省掉 */
    std::string fullPcmPath;
    std::vector<double> bands;
    double wetMix = 1.0;
    /** 0 = 整首（processFile） / 1 = 头段（processHead） / 2 = 后台补齐（processRest） */
    int mode = 0;
    int64_t positionMs = 0;
    int64_t leadMs = 12000;
    /** 播放器给的原始时长（毫秒）：头段要按它撑满成品长度 */
    int64_t totalMs = 0;
    /** 头段渲染完后，native 是否已经自己接管了「后台补齐整首」 */
    bool autoFill = false;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    melune::ProcessResult result;
};

std::string ReadString(napi_env env, napi_value obj, const char* key) {
    napi_value value = nullptr;
    if (napi_get_named_property(env, obj, key, &value) != napi_ok || value == nullptr) {
        return std::string();
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_string) {
        return std::string();
    }
    size_t len = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &len);
    std::string out(len, '\0');
    napi_get_value_string_utf8(env, value, out.data(), len + 1, &len);
    out.resize(len);
    return out;
}

double ReadDouble(napi_env env, napi_value obj, const char* key, double fallback) {
    napi_value value = nullptr;
    if (napi_get_named_property(env, obj, key, &value) != napi_ok || value == nullptr) {
        return fallback;
    }
    double out = fallback;
    if (napi_get_value_double(env, value, &out) != napi_ok) {
        return fallback;
    }
    return out;
}

std::vector<double> ReadDoubleArray(napi_env env, napi_value obj, const char* key) {
    std::vector<double> out;
    napi_value arr = nullptr;
    if (napi_get_named_property(env, obj, key, &arr) != napi_ok || arr == nullptr) {
        return out;
    }
    bool isArray = false;
    napi_is_array(env, arr, &isArray);
    if (!isArray) {
        return out;
    }
    uint32_t len = 0;
    napi_get_array_length(env, arr, &len);
    for (uint32_t i = 0; i < len; ++i) {
        napi_value item = nullptr;
        double v = 0.0;
        if (napi_get_element(env, arr, i, &item) == napi_ok && item != nullptr &&
            napi_get_value_double(env, item, &v) == napi_ok) {
            out.push_back(v);
        } else {
            out.push_back(0.0);
        }
    }
    return out;
}

void ExecuteProcess(napi_env env, void* data) {
    (void)env;
    FxWork* work = static_cast<FxWork*>(data);
    if (work->mode == 1) {
        work->result = melune::ProcessHead(work->srcPath, work->dstPath, work->bands, work->wetMix,
                                           work->irPath, work->pcmCachePath, work->positionMs, work->leadMs,
                                           work->fullPcmPath, work->totalMs);
        // 头段只覆盖「当前位置 + leadMs」，剩下整首交给 native 自己的线程补齐。
        // 不能依赖 ArkTS 的 setTimeout：应用退到后台 / 锁屏时它会被冻结，
        // 补齐不跑，用户就会听到「播到十几秒后整首静音」。
        if (work->result.ok && (work->result.fromFrame > 0 || work->result.toFrame < work->result.totalFrames)) {
            melune::ScheduleFillRest(work->srcPath, work->dstPath, work->bands, work->wetMix,
                                     work->irPath, work->pcmCachePath, 400);
            work->autoFill = true;
        }
    } else if (work->mode == 2) {
        work->result = melune::ProcessRest(work->srcPath, work->dstPath, work->bands, work->wetMix,
                                           work->irPath, work->pcmCachePath);
    } else {
        work->result = melune::Process(work->srcPath, work->dstPath, work->bands, work->wetMix,
                                       work->irPath, work->pcmCachePath);
    }
}

void CompleteProcess(napi_env env, napi_status status, void* data) {
    FxWork* work = static_cast<FxWork*>(data);
    if (work == nullptr) {
        return;
    }
    napi_value result = nullptr;
    napi_create_object(env, &result);
    const bool ok = (status == napi_ok) && work->result.ok;
    napi_value okValue = nullptr;
    napi_get_boolean(env, ok, &okValue);
    napi_set_named_property(env, result, "ok", okValue);

    std::string message = work->result.error;
    if (status != napi_ok && message.empty()) {
        message = "音频后处理线程异常";
    }
    if (!ok && message.empty()) {
        message = "音频后处理失败";
    }
    napi_value msgValue = nullptr;
    napi_create_string_utf8(env, message.c_str(), message.size(), &msgValue);
    napi_set_named_property(env, result, "error", msgValue);

    napi_value rateValue = nullptr;
    napi_create_int32(env, work->result.sampleRate, &rateValue);
    napi_set_named_property(env, result, "sampleRate", rateValue);
    napi_value chValue = nullptr;
    napi_create_int32(env, work->result.channels, &chValue);
    napi_set_named_property(env, result, "channels", chValue);
    napi_value durValue = nullptr;
    napi_create_int64(env, work->result.durationMs, &durValue);
    napi_set_named_property(env, result, "durationMs", durValue);
    napi_value fromValue = nullptr;
    napi_create_int64(env, work->result.fromFrame, &fromValue);
    napi_set_named_property(env, result, "fromFrame", fromValue);
    napi_value toValue = nullptr;
    napi_create_int64(env, work->result.toFrame, &toValue);
    napi_set_named_property(env, result, "toFrame", toValue);
    napi_value totalValue = nullptr;
    napi_create_int64(env, work->result.totalFrames, &totalValue);
    napi_set_named_property(env, result, "totalFrames", totalValue);
    napi_value cancelledValue = nullptr;
    napi_get_boolean(env, work->result.cancelled, &cancelledValue);
    napi_set_named_property(env, result, "cancelled", cancelledValue);
    napi_value autoFillValue = nullptr;
    napi_get_boolean(env, work->autoFill, &autoFillValue);
    napi_set_named_property(env, result, "autoFill", autoFillValue);

    if (work->deferred != nullptr) {
        // 统一 resolve：失败信息放在 error 字段里，ArkTS 侧不用区分 reject 的负载类型
        napi_resolve_deferred(env, work->deferred, result);
    }
    napi_delete_async_work(env, work->work);
    delete work;
}

void ExecuteCache(napi_env env, void* data) {
    (void)env;
    CacheWork* work = static_cast<CacheWork*>(data);
    work->result = melune::PreparePcmCache(work->srcPath, work->pcmCachePath);
}

void CompleteCache(napi_env env, napi_status status, void* data) {
    CacheWork* work = static_cast<CacheWork*>(data);
    if (work == nullptr) {
        return;
    }
    napi_value result = nullptr;
    napi_create_object(env, &result);
    const bool ok = (status == napi_ok) && work->result.ok;
    napi_value okValue = nullptr;
    napi_get_boolean(env, ok, &okValue);
    napi_set_named_property(env, result, "ok", okValue);
    std::string message = work->result.error;
    if (status != napi_ok && message.empty()) {
        message = "音频解码线程异常";
    }
    napi_value msgValue = nullptr;
    napi_create_string_utf8(env, message.c_str(), message.size(), &msgValue);
    napi_set_named_property(env, result, "error", msgValue);
    napi_value rateValue = nullptr;
    napi_create_int32(env, work->result.sampleRate, &rateValue);
    napi_set_named_property(env, result, "sampleRate", rateValue);
    napi_value chValue = nullptr;
    napi_create_int32(env, work->result.channels, &chValue);
    napi_set_named_property(env, result, "channels", chValue);
    napi_value framesValue = nullptr;
    napi_create_int64(env, work->result.frames, &framesValue);
    napi_set_named_property(env, result, "frames", framesValue);
    if (work->deferred != nullptr) {
        napi_resolve_deferred(env, work->deferred, result);
    }
    napi_delete_async_work(env, work->work);
    delete work;
}

napi_value PrepareCacheFile(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) {
        napi_throw_error(env, nullptr, "需要一个参数对象");
        return nullptr;
    }
    CacheWork* work = new CacheWork();
    work->srcPath = ReadString(env, args[0], "srcPath");
    work->pcmCachePath = ReadString(env, args[0], "pcmCachePath");
    if (work->srcPath.empty() || work->pcmCachePath.empty()) {
        napi_value result = nullptr;
        napi_create_object(env, &result);
        napi_value okValue = nullptr;
        napi_get_boolean(env, false, &okValue);
        napi_set_named_property(env, result, "ok", okValue);
        napi_value msgValue = nullptr;
        const char* msg = "缺少源文件或缓存路径";
        napi_create_string_utf8(env, msg, std::strlen(msg), &msgValue);
        napi_set_named_property(env, result, "error", msgValue);
        delete work;
        return result;
    }
    napi_value promise = nullptr;
    napi_deferred deferred = nullptr;
    napi_create_promise(env, &deferred, &promise);
    work->deferred = deferred;
    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "meluneAudioPrepareCache", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_async_work(env, nullptr, resourceName, ExecuteCache, CompleteCache, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value RunFx(napi_env env, napi_callback_info info, int mode) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) {
        napi_throw_error(env, nullptr, "需要一个参数对象");
        return nullptr;
    }
    FxWork* work = new FxWork();
    work->mode = mode;
    work->srcPath = ReadString(env, args[0], "srcPath");
    work->dstPath = ReadString(env, args[0], "dstPath");
    work->irPath = ReadString(env, args[0], "irPath");
    work->pcmCachePath = ReadString(env, args[0], "pcmCachePath");
    work->fullPcmPath = ReadString(env, args[0], "fullPcmPath");
    work->bands = ReadDoubleArray(env, args[0], "bands");
    work->wetMix = ReadDouble(env, args[0], "wetMix", 1.0);
    work->positionMs = static_cast<int64_t>(ReadDouble(env, args[0], "positionMs", 0.0));
    work->leadMs = static_cast<int64_t>(ReadDouble(env, args[0], "leadMs", 12000.0));
    work->totalMs = static_cast<int64_t>(ReadDouble(env, args[0], "totalMs", 0.0));
    if (work->srcPath.empty() || work->dstPath.empty()) {
        napi_value result = nullptr;
        napi_create_object(env, &result);
        napi_value okValue = nullptr;
        napi_get_boolean(env, false, &okValue);
        napi_set_named_property(env, result, "ok", okValue);
        napi_value msgValue = nullptr;
        const char* msg = "缺少源文件或输出路径";
        napi_create_string_utf8(env, msg, std::strlen(msg), &msgValue);
        napi_set_named_property(env, result, "error", msgValue);
        delete work;
        return result;
    }

    napi_value promise = nullptr;
    napi_deferred deferred = nullptr;
    napi_create_promise(env, &deferred, &promise);
    work->deferred = deferred;

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "meluneAudioProcess", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_async_work(env, nullptr, resourceName, ExecuteProcess, CompleteProcess, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value ProcessFile(napi_env env, napi_callback_info info) {
    return RunFx(env, info, 0);
}

napi_value ProcessHeadFile(napi_env env, napi_callback_info info) {
    return RunFx(env, info, 1);
}

napi_value ProcessRestFile(napi_env env, napi_callback_info info) {
    return RunFx(env, info, 2);
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        { "processFile", nullptr, ProcessFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "processHead", nullptr, ProcessHeadFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "processRest", nullptr, ProcessRestFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "prepareCache", nullptr, PrepareCacheFile, nullptr, nullptr, nullptr, napi_default, nullptr },
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

napi_module g_module = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "melune_audio",
    .nm_priv = nullptr,
    .reserved = { 0 },
};

} // namespace

extern "C" __attribute__((constructor)) void RegisterMeluneAudioModule(void) {
    napi_module_register(&g_module);
}
