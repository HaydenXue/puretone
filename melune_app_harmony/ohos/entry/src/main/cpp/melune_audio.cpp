// MELUNE 弥音 · 鸿蒙端音频后处理内核
//
// 背景：播放走系统 AVPlayer，它没有向第三方开放均衡器 / 空间音效接口。
// 做法：不改播放链路，而是把「源文件」用系统解码器解成 PCM，在 C 里做
//   10 段参数均衡（biquad）+ 脉冲响应卷积（分块 FFT）+ 干湿混合，
// 重新写成 16bit WAV 交给 AVPlayer 播放。播放器的对外能力（后台、锁屏、
// 卡片、倍速、seek）全部原样保留，只在用户真的调了 EQ / 空间音效时才走这条路径。
//
// 生效速度：先只渲染「当前位置往后 30 秒」（ProcessHead）立刻换源，再后台
// 把整首补齐（ProcessRest），用户调完一两秒就能听到效果。

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <cstdint>
#include <atomic>
#include <algorithm>
#include <string>
#include <vector>
#include <thread>
#include <chrono>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>

#include "multimedia/player_framework/native_avsource.h"
#include "multimedia/player_framework/native_avdemuxer.h"
#include "multimedia/player_framework/native_avcodec_audiocodec.h"
#include "multimedia/player_framework/native_avformat.h"
#include "multimedia/player_framework/native_avbuffer.h"
#include "multimedia/player_framework/native_averrors.h"
#include "multimedia/player_framework/native_avcodec_base.h"
#include <hilog/log.h>
#include "melune_audio.h"

namespace melune {

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

constexpr int EQ_BANDS = 10;
static const double EQ_FREQS[EQ_BANDS] = { 31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0 };

// PCM 缓存：8 字节魔数 + 采样率 + 声道 + 帧数，后面就是交织的 int16
constexpr size_t PCM_HEADER_BYTES = 24;
constexpr size_t WAV_HEADER_BYTES = 44;
static const char PCM_MAGIC[8] = { 'M', 'P', 'C', 'M', '1', '\0', '\0', '\0' };

// OH_MD_KEY_AUDIO_SAMPLE_FORMAT 的取值
constexpr int32_t SAMPLE_S16LE = 1;
constexpr int32_t SAMPLE_F32LE = 4;

// ---------------------------------------------------------------- biquad EQ

/** RBJ 峰值滤波器：每段一个，串联起来就是 10 段图形均衡 */
struct Biquad {
    double b0 = 1.0;
    double b1 = 0.0;
    double b2 = 0.0;
    double a1 = 0.0;
    double a2 = 0.0;
    double z1 = 0.0;
    double z2 = 0.0;

    void setupPeaking(double fs, double f0, double gainDb, double q) {
        if (std::fabs(gainDb) < 0.01 || fs <= 0.0) {
            b0 = 1.0;
            b1 = 0.0;
            b2 = 0.0;
            a1 = 0.0;
            a2 = 0.0;
            return;
        }
        const double nyq = fs * 0.5;
        if (f0 > nyq * 0.9) {
            f0 = nyq * 0.9;
        }
        if (f0 < 10.0) {
            f0 = 10.0;
        }
        const double A = std::pow(10.0, gainDb / 40.0);
        const double w0 = 2.0 * M_PI * f0 / fs;
        const double cw = std::cos(w0);
        const double sw = std::sin(w0);
        const double alpha = sw / (2.0 * q);
        const double a0 = 1.0 + alpha / A;
        b0 = (1.0 + alpha * A) / a0;
        b1 = (-2.0 * cw) / a0;
        b2 = (1.0 - alpha * A) / a0;
        a1 = (-2.0 * cw) / a0;
        a2 = (1.0 - alpha / A) / a0;
    }

    inline float run(float x) {
        const double out = b0 * static_cast<double>(x) + z1;
        z1 = b1 * static_cast<double>(x) - a1 * out + z2;
        z2 = b2 * static_cast<double>(x) - a2 * out;
        return static_cast<float>(out);
    }
};

/** 一个声道的 10 段串联均衡 */
struct ChannelEq {
    Biquad bands[EQ_BANDS];

    void setup(double fs, const std::vector<double>& gains) {
        for (int i = 0; i < EQ_BANDS; ++i) {
            const double g = i < static_cast<int>(gains.size()) ? gains[static_cast<size_t>(i)] : 0.0;
            bands[i].setupPeaking(fs, EQ_FREQS[i], g, 1.0);
        }
    }

    inline float run(float x) {
        for (int i = 0; i < EQ_BANDS; ++i) {
            x = bands[i].run(x);
        }
        return x;
    }
};

// ------------------------------------------------------------- 分块 FFT 卷积

/** 迭代式 radix-2 复数 FFT（原地，长度必须是 2 的幂） */
static void fft(std::vector<double>& re, std::vector<double>& im, bool inverse) {
    const size_t n = re.size();
    if (n < 2 || (n & (n - 1)) != 0) {
        return;
    }
    for (size_t i = 1, j = 0; i < n; ++i) {
        size_t bit = n >> 1;
        for (; j & bit; bit >>= 1) {
            j ^= bit;
        }
        j ^= bit;
        if (i < j) {
            std::swap(re[i], re[j]);
            std::swap(im[i], im[j]);
        }
    }
    for (size_t len = 2; len <= n; len <<= 1) {
        const double ang = 2.0 * M_PI / static_cast<double>(len) * (inverse ? 1.0 : -1.0);
        const double wr = std::cos(ang);
        const double wi = std::sin(ang);
        for (size_t i = 0; i < n; i += len) {
            double cr = 1.0;
            double ci = 0.0;
            const size_t half = len >> 1;
            for (size_t k = 0; k < half; ++k) {
                const size_t a = i + k;
                const size_t b = a + half;
                const double tr = re[b] * cr - im[b] * ci;
                const double ti = re[b] * ci + im[b] * cr;
                re[b] = re[a] - tr;
                im[b] = im[a] - ti;
                re[a] += tr;
                im[a] += ti;
                const double nr = cr * wr - ci * wi;
                ci = cr * wi + ci * wr;
                cr = nr;
            }
        }
    }
    if (inverse) {
        for (size_t i = 0; i < n; ++i) {
            re[i] /= static_cast<double>(n);
            im[i] /= static_cast<double>(n);
        }
    }
}

/**
 * 均匀分块卷积：块长 1024，FFT 长度 2048，最多 12 块（约 0.28s 尾音）。
 * 输入按块进来，输出同一块长度；块与块之间用上一块补前半段（overlap-save）。
 */
class Convolver {
public:
    bool init(const std::vector<float>& ir, int sampleRate) {
        (void)sampleRate;
        P = 1024;
        N = P * 2;
        if (ir.empty()) {
            return false;
        }
        const size_t need = (ir.size() + P - 1) / P;
        parts = need > maxPartitions ? maxPartitions : need;
        if (parts == 0) {
            return false;
        }
        hRe.assign(parts, std::vector<double>(N, 0.0));
        hIm.assign(parts, std::vector<double>(N, 0.0));
        for (size_t p = 0; p < parts; ++p) {
            std::vector<double>& re = hRe[p];
            std::vector<double>& im = hIm[p];
            for (size_t i = 0; i < P; ++i) {
                const size_t src = p * P + i;
                if (src < ir.size()) {
                    re[i] = static_cast<double>(ir[src]);
                }
            }
            fft(re, im, false);
        }
        xHistRe.assign(parts, std::vector<double>(N, 0.0));
        xHistIm.assign(parts, std::vector<double>(N, 0.0));
        curRe.assign(N, 0.0);
        curIm.assign(N, 0.0);
        accRe.assign(N, 0.0);
        accIm.assign(N, 0.0);
        prev.assign(P, 0.0f);
        out.assign(P, 0.0f);
        histPos = 0;
        return true;
    }

    /**
     * 注意：返回内部缓冲的引用，不按值拷贝。
     * 前一版每块都 return out（1024 个 float 的拷贝 + 一次堆分配），
     * 一首 4 分钟的歌要跑一万多块、每块左右声道各一次，全是白给的 CPU 和内存抖动。
     * 调用方只在「本块渲染完、下一块开始前」读这块数据，所以引用是安全的。
     */
    const std::vector<float>& process(const float* in) {
        if (parts == 0) {
            out.assign(P, 0.0f);
            return out;
        }
        // 前半段是上一块的尾巴，后半段是这一块：等价于 overlap-save 的拼接
        for (size_t i = 0; i < P; ++i) {
            curRe[i] = static_cast<double>(prev[i]);
            curIm[i] = 0.0;
            curRe[P + i] = static_cast<double>(in[i]);
            curIm[P + i] = 0.0;
        }
        fft(curRe, curIm, false);
        std::copy(curRe.begin(), curRe.end(), xHistRe[histPos].begin());
        std::copy(curIm.begin(), curIm.end(), xHistIm[histPos].begin());
        std::fill(accRe.begin(), accRe.end(), 0.0);
        std::fill(accIm.begin(), accIm.end(), 0.0);
        for (size_t p = 0; p < parts; ++p) {
            const size_t slot = (histPos + parts - p) % parts;
            const std::vector<double>& hr = hRe[p];
            const std::vector<double>& hi = hIm[p];
            const std::vector<double>& xr = xHistRe[slot];
            const std::vector<double>& xi = xHistIm[slot];
            for (size_t k = 0; k < N; ++k) {
                accRe[k] += hr[k] * xr[k] - hi[k] * xi[k];
                accIm[k] += hr[k] * xi[k] + hi[k] * xr[k];
            }
        }
        fft(accRe, accIm, true);
        for (size_t i = 0; i < P; ++i) {
            out[i] = static_cast<float>(accRe[P + i]);
            prev[i] = in[i];
        }
        histPos = (histPos + 1) % parts;
        return out;
    }

    size_t blockSize() const {
        return P;
    }

private:
    static constexpr size_t maxPartitions = 12;
    size_t P = 1024;
    size_t N = 2048;
    size_t parts = 0;
    size_t histPos = 0;
    std::vector<std::vector<double>> hRe;
    std::vector<std::vector<double>> hIm;
    std::vector<std::vector<double>> xHistRe;
    std::vector<std::vector<double>> xHistIm;
    std::vector<double> curRe;
    std::vector<double> curIm;
    std::vector<double> accRe;
    std::vector<double> accIm;
    std::vector<float> prev;
    std::vector<float> out;
};

// ------------------------------------------------------------- 解封装 / 解码

struct TrackProbe {
    uint32_t index = 0;
    std::string mime;
    int sampleRate = 0;
    int channels = 0;
    int64_t durationMs = 0;
};

/** 解封装器会在整个读取期间持有 fd，必须等 source 销毁后再关 */
struct FdGuard {
    int fd = -1;
    ~FdGuard() {
        if (fd >= 0) {
            ::close(fd);
        }
    }
};

/** 找到第一条音频轨，顺手拿到 mime / 采样率 / 声道 / 时长 */
static bool probeAudioTrack(const std::string& path, TrackProbe& probe, std::string& err) {
    FdGuard guard;
    guard.fd = ::open(path.c_str(), O_RDONLY);
    if (guard.fd < 0) {
        err = "源文件打不开";
        return false;
    }
    struct stat st {};
    if (::fstat(guard.fd, &st) != 0 || st.st_size <= 0) {
        err = "源文件读取失败";
        return false;
    }
    OH_AVSource* source = OH_AVSource_CreateWithFD(guard.fd, 0, static_cast<int64_t>(st.st_size));
    if (source == nullptr) {
        err = "系统解封装器不认识这个文件";
        return false;
    }
    bool ok = false;
    OH_AVFormat* src = OH_AVSource_GetSourceFormat(source);
    int32_t trackCount = 0;
    if (src != nullptr) {
        OH_AVFormat_GetIntValue(src, OH_MD_KEY_TRACK_COUNT, &trackCount);
        OH_AVFormat_Destroy(src);
    }
    for (int32_t i = 0; i < trackCount; ++i) {
        OH_AVFormat* fmt = OH_AVSource_GetTrackFormat(source, i);
        if (fmt == nullptr) {
            continue;
        }
        int32_t type = -1;
        OH_AVFormat_GetIntValue(fmt, OH_MD_KEY_TRACK_TYPE, &type);
        if (type == static_cast<int32_t>(MEDIA_TYPE_AUD)) {
            int32_t rate = 0;
            int32_t ch = 0;
            int32_t durationMs = 0;
            OH_AVFormat_GetIntValue(fmt, OH_MD_KEY_AUD_SAMPLE_RATE, &rate);
            OH_AVFormat_GetIntValue(fmt, OH_MD_KEY_AUD_CHANNEL_COUNT, &ch);
            OH_AVFormat_GetIntValue(fmt, OH_MD_KEY_DURATION, &durationMs);
            const char* mime = nullptr;
            OH_AVFormat_GetStringValue(fmt, OH_MD_KEY_CODEC_MIME, &mime);
            probe.index = static_cast<uint32_t>(i);
            probe.mime = mime != nullptr ? std::string(mime) : std::string();
            probe.sampleRate = rate;
            probe.channels = ch;
            probe.durationMs = durationMs > 0 ? durationMs : 0;
            ok = true;
            OH_AVFormat_Destroy(fmt);
            break;
        }
        OH_AVFormat_Destroy(fmt);
    }
    OH_AVSource_Destroy(source);
    if (!ok) {
        err = "文件里没有音频轨道";
        return false;
    }
    if (probe.mime.empty()) {
        err = "音频轨道缺少编码格式信息";
        return false;
    }
    return true;
}

/** 建同步模式解码器：API 20 起不同步配置会直接 Configure 失败 */
static OH_AVCodec* openDecoder(const std::string& mime, int rate, int ch, OH_AVErrCode& code) {
    OH_AVCodec* codec = OH_AudioCodec_CreateByMime(mime.c_str(), false);
    code = AV_ERR_OK;
    if (codec == nullptr) {
        code = AV_ERR_UNKNOWN;
        return nullptr;
    }
    OH_AVFormat* fmt = OH_AVFormat_Create();
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_AUD_SAMPLE_RATE, rate > 0 ? rate : 44100);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_AUD_CHANNEL_COUNT, ch > 0 ? ch : 2);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_ENABLE_SYNC_MODE, 1);
    code = OH_AudioCodec_Configure(codec, fmt);
    OH_AVFormat_Destroy(fmt);
    if (code != AV_ERR_OK) {
        OH_AudioCodec_Destroy(codec);
        return nullptr;
    }
    return codec;
}

struct PcmInfo {
    int sampleRate = 0;
    int channels = 0;
    int64_t frames = 0;
};

/** 读 PCM 缓存头；帧数为 0 或魔数不对都当没缓存 */
static bool readPcmHeader(const std::string& path, PcmInfo& info) {
    if (path.empty()) {
        return false;
    }
    FILE* fp = std::fopen(path.c_str(), "rb");
    if (fp == nullptr) {
        return false;
    }
    char magic[8] = { 0 };
    int32_t rate = 0;
    int32_t ch = 0;
    int64_t frames = 0;
    const size_t got = std::fread(magic, 1, 8, fp);
    bool ok = got == 8 && std::memcmp(magic, PCM_MAGIC, 8) == 0;
    if (ok) {
        ok = std::fread(&rate, 4, 1, fp) == 1 && std::fread(&ch, 4, 1, fp) == 1 &&
             std::fread(&frames, 8, 1, fp) == 1;
    }
    std::fclose(fp);
    if (!ok || frames <= 0 || rate <= 0 || ch <= 0) {
        return false;
    }
    info.sampleRate = rate;
    info.channels = ch;
    info.frames = frames;
    return true;
}

/**
 * 解出 PCM 缓存。stopFrames > 0 时解够这么多帧就停（头段快渲染用），
 * 缓存文件头写的是「已经解了多少帧」，之后要整首再解一次补满。
 */
static bool decodeToPcm(const std::string& srcPath, const std::string& pcmPath, PcmInfo& info,
                        std::string& err, int64_t stopFrames = 0) {
    TrackProbe probe;
    if (!probeAudioTrack(srcPath, probe, err)) {
        return false;
    }
    FdGuard guard;
    guard.fd = ::open(srcPath.c_str(), O_RDONLY);
    if (guard.fd < 0) {
        err = "源文件打不开";
        return false;
    }
    struct stat st {};
    if (::fstat(guard.fd, &st) != 0) {
        err = "源文件读取失败";
        return false;
    }
    OH_AVSource* source = OH_AVSource_CreateWithFD(guard.fd, 0, static_cast<int64_t>(st.st_size));
    if (source == nullptr) {
        err = "系统解封装器不认识这个文件";
        return false;
    }
    OH_AVDemuxer* demuxer = OH_AVDemuxer_CreateWithSource(source);
    if (demuxer == nullptr) {
        OH_AVSource_Destroy(source);
        err = "解封装器创建失败";
        return false;
    }
    if (OH_AVDemuxer_SelectTrackByID(demuxer, probe.index) != AV_ERR_OK) {
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "轨道选择失败";
        return false;
    }
    OH_AVErrCode cfgCode = AV_ERR_OK;
    OH_AVCodec* codec = openDecoder(probe.mime, probe.sampleRate, probe.channels, cfgCode);
    if (codec == nullptr) {
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "解码器配置失败（" + probe.mime + " / " + std::to_string(probe.sampleRate) + "Hz / " +
              std::to_string(probe.channels) + "ch / 错误码 " + std::to_string(static_cast<int>(cfgCode)) + "）";
        return false;
    }
    const OH_AVErrCode prepCode = OH_AudioCodec_Prepare(codec);
    const OH_AVErrCode startCode = prepCode == AV_ERR_OK ? OH_AudioCodec_Start(codec) : prepCode;
    if (prepCode != AV_ERR_OK || startCode != AV_ERR_OK) {
        OH_AudioCodec_Destroy(codec);
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "解码器启动失败（错误码 " +
              std::to_string(static_cast<int>(prepCode == AV_ERR_OK ? startCode : prepCode)) + "）";
        return false;
    }

    FILE* out = std::fopen(pcmPath.c_str(), "wb+");
    if (out == nullptr) {
        OH_AudioCodec_Stop(codec);
        OH_AudioCodec_Destroy(codec);
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "写不出缓存文件";
        return false;
    }
    std::fwrite(PCM_MAGIC, 1, 8, out);
    const int32_t rateZero = 0;
    const int32_t chZero = 0;
    const int64_t framesZero = 0;
    std::fwrite(&rateZero, 4, 1, out);
    std::fwrite(&chZero, 4, 1, out);
    std::fwrite(&framesZero, 8, 1, out);

    int actualRate = probe.sampleRate > 0 ? probe.sampleRate : 44100;
    int actualCh = probe.channels > 0 ? probe.channels : 2;
    int64_t frames = 0;
    OH_AVBuffer* sample = OH_AVBuffer_Create(1 << 20);
    if (sample == nullptr) {
        std::fclose(out);
        OH_AudioCodec_Stop(codec);
        OH_AudioCodec_Destroy(codec);
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "解码缓冲区申请失败";
        return false;
    }
    std::vector<int16_t> conv;
    bool inputEos = false;
    bool outputEos = false;
    int64_t idleRounds = 0;
    while (!outputEos) {
        bool progress = false;
        int pushed = 0;
        while (!inputEos && pushed < 32) {
            uint32_t inIndex = 0;
            if (OH_AudioCodec_QueryInputBuffer(codec, &inIndex, 0) != AV_ERR_OK) {
                break;
            }
            OH_AVBuffer* ibuf = OH_AudioCodec_GetInputBuffer(codec, inIndex);
            if (ibuf == nullptr) {
                break;
            }
            OH_AVCodecBufferAttr sattr {};
            OH_AVCodecBufferAttr iattr {};
            const OH_AVErrCode r = OH_AVDemuxer_ReadSampleBuffer(demuxer, probe.index, sample);
            if (r == AV_ERR_OK) {
                OH_AVBuffer_GetBufferAttr(sample, &sattr);
            }
            uint8_t* dst = OH_AVBuffer_GetAddr(ibuf);
            const int32_t cap = OH_AVBuffer_GetCapacity(ibuf);
            if (r == AV_ERR_OK && sattr.size > 0 && dst != nullptr && sattr.size <= cap) {
                std::memcpy(dst, OH_AVBuffer_GetAddr(sample), static_cast<size_t>(sattr.size));
                iattr.size = sattr.size;
                iattr.offset = 0;
                iattr.pts = sattr.pts;
                iattr.flags = sattr.flags;
            } else {
                iattr.size = 0;
                iattr.offset = 0;
                iattr.pts = 0;
                iattr.flags = AVCODEC_BUFFER_FLAGS_EOS;
                inputEos = true;
            }
            OH_AVBuffer_SetBufferAttr(ibuf, &iattr);
            OH_AudioCodec_PushInputBuffer(codec, inIndex);
            ++pushed;
            progress = true;
        }
        uint32_t outIndex = 0;
        while (OH_AudioCodec_QueryOutputBuffer(codec, &outIndex, 0) == AV_ERR_OK) {
            OH_AVBuffer* obuf = OH_AudioCodec_GetOutputBuffer(codec, outIndex);
            if (obuf == nullptr) {
                break;
            }
            OH_AVCodecBufferAttr oattr {};
            OH_AVBuffer_GetBufferAttr(obuf, &oattr);
            int32_t fmt = SAMPLE_F32LE;
            int32_t chOut = actualCh;
            int32_t rateOut = actualRate;
            OH_AVFormat* desc = OH_AudioCodec_GetOutputDescription(codec);
            if (desc != nullptr) {
                OH_AVFormat_GetIntValue(desc, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &fmt);
                OH_AVFormat_GetIntValue(desc, OH_MD_KEY_AUD_CHANNEL_COUNT, &chOut);
                OH_AVFormat_GetIntValue(desc, OH_MD_KEY_AUD_SAMPLE_RATE, &rateOut);
                OH_AVFormat_Destroy(desc);
            }
            if (chOut > 0) {
                actualCh = chOut;
            }
            if (rateOut > 0) {
                actualRate = rateOut;
            }
            const uint8_t* addr = OH_AVBuffer_GetAddr(obuf);
            const int32_t size = oattr.size;
            if (addr != nullptr && size > 0) {
                if (fmt == SAMPLE_F32LE) {
                    const int32_t total = size / 4;
                    const float* src = reinterpret_cast<const float*>(addr);
                    conv.resize(static_cast<size_t>(total));
                    for (int32_t i = 0; i < total; ++i) {
                        float v = src[i];
                        if (v > 1.0f) {
                            v = 1.0f;
                        } else if (v < -1.0f) {
                            v = -1.0f;
                        }
                        conv[static_cast<size_t>(i)] = static_cast<int16_t>(std::lround(v * 32767.0f));
                    }
                    std::fwrite(conv.data(), 2, conv.size(), out);
                    frames += static_cast<int64_t>(conv.size()) / (actualCh > 0 ? actualCh : 1);
                } else {
                    const int32_t total = size / 2;
                    std::fwrite(addr, 2, static_cast<size_t>(total), out);
                    frames += static_cast<int64_t>(total) / (actualCh > 0 ? actualCh : 1);
                }
                if (stopFrames > 0 && frames >= stopFrames) {
                    // 够用了：后面不再喂输入，直接收尾
                    outputEos = true;
                    OH_AudioCodec_FreeOutputBuffer(codec, outIndex);
                    break;
                }
            }
            if ((oattr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
                outputEos = true;
            }
            OH_AudioCodec_FreeOutputBuffer(codec, outIndex);
            progress = true;
            if (outputEos) {
                break;
            }
        }
        if (outputEos) {
            break;
        }
        if (!progress) {
            if (inputEos && ++idleRounds > 6000) {
                break;
            }
            usleep(300);
        } else {
            idleRounds = 0;
        }
    }

    std::fseek(out, 0, SEEK_SET);
    std::fwrite(PCM_MAGIC, 1, 8, out);
    std::fwrite(&actualRate, 4, 1, out);
    std::fwrite(&actualCh, 4, 1, out);
    std::fwrite(&frames, 8, 1, out);
    std::fflush(out);
    std::fclose(out);

    OH_AVBuffer_Destroy(sample);
    OH_AudioCodec_Stop(codec);
    OH_AudioCodec_Destroy(codec);
    OH_AVDemuxer_Destroy(demuxer);
    OH_AVSource_Destroy(source);

    if (frames <= 0) {
        err = "解码出来没有音频数据";
        return false;
    }
    info.sampleRate = actualRate;
    info.channels = actualCh;
    info.frames = frames;
    return true;
}

/** 把任意音频文件解成「单声道 float」，只给脉冲响应文件用 */
static bool decodeToMonoFloat(const std::string& path, std::vector<float>& out, int& rate, int& channels,
                              std::string& err, int64_t maxFrames) {
    TrackProbe probe;
    if (!probeAudioTrack(path, probe, err)) {
        return false;
    }
    FdGuard guard;
    guard.fd = ::open(path.c_str(), O_RDONLY);
    if (guard.fd < 0) {
        err = "音效文件打不开";
        return false;
    }
    struct stat st {};
    if (::fstat(guard.fd, &st) != 0) {
        err = "音效文件读取失败";
        return false;
    }
    OH_AVSource* source = OH_AVSource_CreateWithFD(guard.fd, 0, static_cast<int64_t>(st.st_size));
    if (source == nullptr) {
        err = "音效文件解封装失败";
        return false;
    }
    OH_AVDemuxer* demuxer = OH_AVDemuxer_CreateWithSource(source);
    if (demuxer == nullptr) {
        OH_AVSource_Destroy(source);
        err = "音效解封装器创建失败";
        return false;
    }
    if (OH_AVDemuxer_SelectTrackByID(demuxer, probe.index) != AV_ERR_OK) {
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "音效轨道选择失败";
        return false;
    }
    OH_AVErrCode cfgCode = AV_ERR_OK;
    OH_AVCodec* codec = openDecoder(probe.mime, probe.sampleRate, probe.channels, cfgCode);
    if (codec == nullptr) {
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "音效解码器配置失败";
        return false;
    }
    if (OH_AudioCodec_Prepare(codec) != AV_ERR_OK || OH_AudioCodec_Start(codec) != AV_ERR_OK) {
        OH_AudioCodec_Destroy(codec);
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "音效解码器启动失败";
        return false;
    }
    OH_AVBuffer* sample = OH_AVBuffer_Create(1 << 20);
    if (sample == nullptr) {
        OH_AudioCodec_Stop(codec);
        OH_AudioCodec_Destroy(codec);
        OH_AVDemuxer_Destroy(demuxer);
        OH_AVSource_Destroy(source);
        err = "音效缓冲区申请失败";
        return false;
    }
    int actualRate = probe.sampleRate > 0 ? probe.sampleRate : 44100;
    int actualCh = probe.channels > 0 ? probe.channels : 2;
    out.clear();
    bool inputEos = false;
    bool outputEos = false;
    int64_t idleRounds = 0;
    while (!outputEos) {
        bool progress = false;
        int pushed = 0;
        while (!inputEos && pushed < 32) {
            uint32_t inIndex = 0;
            if (OH_AudioCodec_QueryInputBuffer(codec, &inIndex, 0) != AV_ERR_OK) {
                break;
            }
            OH_AVBuffer* ibuf = OH_AudioCodec_GetInputBuffer(codec, inIndex);
            if (ibuf == nullptr) {
                break;
            }
            OH_AVCodecBufferAttr sattr {};
            OH_AVCodecBufferAttr iattr {};
            const OH_AVErrCode r = OH_AVDemuxer_ReadSampleBuffer(demuxer, probe.index, sample);
            if (r == AV_ERR_OK) {
                OH_AVBuffer_GetBufferAttr(sample, &sattr);
            }
            uint8_t* dstAddr = OH_AVBuffer_GetAddr(ibuf);
            const int32_t cap = OH_AVBuffer_GetCapacity(ibuf);
            if (r == AV_ERR_OK && sattr.size > 0 && dstAddr != nullptr && sattr.size <= cap) {
                std::memcpy(dstAddr, OH_AVBuffer_GetAddr(sample), static_cast<size_t>(sattr.size));
                iattr.size = sattr.size;
                iattr.pts = sattr.pts;
                iattr.flags = sattr.flags;
            } else {
                iattr.size = 0;
                iattr.flags = AVCODEC_BUFFER_FLAGS_EOS;
                inputEos = true;
            }
            OH_AVBuffer_SetBufferAttr(ibuf, &iattr);
            OH_AudioCodec_PushInputBuffer(codec, inIndex);
            ++pushed;
            progress = true;
        }
        uint32_t outIndex = 0;
        while (OH_AudioCodec_QueryOutputBuffer(codec, &outIndex, 0) == AV_ERR_OK) {
            OH_AVBuffer* obuf = OH_AudioCodec_GetOutputBuffer(codec, outIndex);
            if (obuf == nullptr) {
                break;
            }
            OH_AVCodecBufferAttr oattr {};
            OH_AVBuffer_GetBufferAttr(obuf, &oattr);
            int32_t fmt = SAMPLE_F32LE;
            int32_t chOut = actualCh;
            int32_t rateOut = actualRate;
            OH_AVFormat* desc = OH_AudioCodec_GetOutputDescription(codec);
            if (desc != nullptr) {
                OH_AVFormat_GetIntValue(desc, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &fmt);
                OH_AVFormat_GetIntValue(desc, OH_MD_KEY_AUD_CHANNEL_COUNT, &chOut);
                OH_AVFormat_GetIntValue(desc, OH_MD_KEY_AUD_SAMPLE_RATE, &rateOut);
                OH_AVFormat_Destroy(desc);
            }
            if (chOut > 0) {
                actualCh = chOut;
            }
            if (rateOut > 0) {
                actualRate = rateOut;
            }
            const uint8_t* addr = OH_AVBuffer_GetAddr(obuf);
            const int32_t size = oattr.size;
            if (addr != nullptr && size > 0 && actualCh > 0) {
                if (fmt == SAMPLE_F32LE) {
                    const int32_t framesIn = size / 4 / actualCh;
                    const float* src = reinterpret_cast<const float*>(addr);
                    for (int32_t f = 0; f < framesIn; ++f) {
                        float sum = 0.0f;
                        for (int32_t c = 0; c < actualCh; ++c) {
                            sum += src[f * actualCh + c];
                        }
                        out.push_back(sum / static_cast<float>(actualCh));
                    }
                } else {
                    const int32_t framesIn = size / 2 / actualCh;
                    const int16_t* src = reinterpret_cast<const int16_t*>(addr);
                    for (int32_t f = 0; f < framesIn; ++f) {
                        float sum = 0.0f;
                        for (int32_t c = 0; c < actualCh; ++c) {
                            sum += static_cast<float>(src[f * actualCh + c]) / 32768.0f;
                        }
                        out.push_back(sum / static_cast<float>(actualCh));
                    }
                }
                if (maxFrames > 0 && static_cast<int64_t>(out.size()) >= maxFrames) {
                    outputEos = true;
                    OH_AudioCodec_FreeOutputBuffer(codec, outIndex);
                    break;
                }
            }
            if ((oattr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
                outputEos = true;
            }
            OH_AudioCodec_FreeOutputBuffer(codec, outIndex);
            progress = true;
            if (outputEos) {
                break;
            }
        }
        if (outputEos) {
            break;
        }
        if (!progress) {
            if (inputEos && ++idleRounds > 6000) {
                break;
            }
            usleep(300);
        } else {
            idleRounds = 0;
        }
    }
    OH_AVBuffer_Destroy(sample);
    OH_AudioCodec_Stop(codec);
    OH_AudioCodec_Destroy(codec);
    OH_AVDemuxer_Destroy(demuxer);
    OH_AVSource_Destroy(source);
    rate = actualRate;
    channels = actualCh;
    if (out.empty()) {
        err = "音效文件里没有可用的音频";
        return false;
    }
    return true;
}

/** 线性插值重采样：脉冲响应要按播放采样率送进卷积 */
static std::vector<float> resampleLinear(const std::vector<float>& in, int fromRate, int toRate) {
    if (in.empty()) {
        return in;
    }
    if (fromRate <= 0 || toRate <= 0 || fromRate == toRate) {
        return in;
    }
    const double ratio = static_cast<double>(fromRate) / static_cast<double>(toRate);
    const size_t outLen = static_cast<size_t>(std::floor(static_cast<double>(in.size()) / ratio));
    std::vector<float> out(outLen, 0.0f);
    for (size_t i = 0; i < outLen; ++i) {
        const double pos = static_cast<double>(i) * ratio;
        const size_t i0 = static_cast<size_t>(pos);
        const size_t i1 = i0 + 1 < in.size() ? i0 + 1 : i0;
        const double t = pos - static_cast<double>(i0);
        out[i] = static_cast<float>(in[i0] * (1.0 - t) + in[i1] * t);
    }
    return out;
}

/**
 * 直接读普通 WAV（PCM 16/24/32bit 或 float32）成单声道 float。
 * 空间音效文件绝大多数就是 wav，系统解码器不一定把它当「音频编码」认，
 * 所以解码失败时用这个兜底。
 */
static bool readWavMono(const std::string& path, std::vector<float>& out, int& rate) {
    FILE* fp = std::fopen(path.c_str(), "rb");
    if (fp == nullptr) {
        return false;
    }
    char riff[12] = { 0 };
    if (std::fread(riff, 1, 12, fp) != 12 || std::memcmp(riff, "RIFF", 4) != 0 ||
        std::memcmp(riff + 8, "WAVE", 4) != 0) {
        std::fclose(fp);
        return false;
    }
    int16_t audioFormat = 1;
    int16_t channels = 1;
    int32_t sampleRate = 0;
    int16_t bits = 16;
    bool haveFmt = false;
    long dataOffset = -1;
    long dataSize = 0;
    bool done = false;
    while (!done) {
        char id[4] = { 0 };
        int32_t size = 0;
        if (std::fread(id, 1, 4, fp) != 4 || std::fread(&size, 4, 1, fp) != 1) {
            break;
        }
        if (size < 0) {
            break;
        }
        if (std::memcmp(id, "fmt ", 4) == 0) {
            unsigned char fmt[40] = { 0 };
            const int32_t want = size < 40 ? size : 40;
            if (std::fread(fmt, 1, static_cast<size_t>(want), fp) != static_cast<size_t>(want)) {
                break;
            }
            std::memcpy(&audioFormat, fmt, 2);
            std::memcpy(&channels, fmt + 2, 2);
            std::memcpy(&sampleRate, fmt + 4, 4);
            std::memcpy(&bits, fmt + 14, 2);
            haveFmt = true;
            if (size > want) {
                std::fseek(fp, size - want, SEEK_CUR);
            }
        } else if (std::memcmp(id, "data", 4) == 0) {
            dataOffset = std::ftell(fp);
            dataSize = size;
            done = true;
            break;
        } else {
            std::fseek(fp, size, SEEK_CUR);
        }
        if (std::ftell(fp) % 2 != 0) {
            std::fseek(fp, 1, SEEK_CUR);
        }
    }
    if (!haveFmt || dataOffset < 0 || sampleRate <= 0 || channels <= 0 || dataSize <= 0) {
        std::fclose(fp);
        return false;
    }
    const size_t bytesPerSample = static_cast<size_t>(bits) / 8;
    if (bytesPerSample == 0) {
        std::fclose(fp);
        return false;
    }
    const int64_t frames = dataSize / (static_cast<int64_t>(bytesPerSample) * channels);
    if (frames <= 0) {
        std::fclose(fp);
        return false;
    }
    if (std::fseek(fp, dataOffset, SEEK_SET) != 0) {
        std::fclose(fp);
        return false;
    }
    std::vector<unsigned char> buf(static_cast<size_t>(dataSize));
    const size_t got = std::fread(buf.data(), 1, buf.size(), fp);
    std::fclose(fp);
    if (got < buf.size()) {
        buf.resize(got);
    }
    out.clear();
    out.reserve(static_cast<size_t>(frames));
    for (int64_t f = 0; f < frames; ++f) {
        float sum = 0.0f;
        for (int16_t c = 0; c < channels; ++c) {
            const size_t at = static_cast<size_t>((f * channels + c) * static_cast<int64_t>(bytesPerSample));
            if (at + bytesPerSample > buf.size()) {
                break;
            }
            if (bits == 16) {
                int16_t v = 0;
                std::memcpy(&v, buf.data() + at, 2);
                sum += static_cast<float>(v) / 32768.0f;
            } else if (bits == 24) {
                const int32_t v = static_cast<int32_t>(buf[at]) | (static_cast<int32_t>(buf[at + 1]) << 8) |
                                  (static_cast<int32_t>(buf[at + 2]) << 16);
                int32_t s = v;
                if ((s & 0x00800000) != 0) {
                    s |= ~0x00FFFFFF;
                }
                sum += static_cast<float>(s) / 8388608.0f;
            } else if (bits == 32) {
                if (audioFormat == 3) {
                    float v = 0.0f;
                    std::memcpy(&v, buf.data() + at, 4);
                    sum += v;
                } else {
                    int32_t v = 0;
                    std::memcpy(&v, buf.data() + at, 4);
                    sum += static_cast<float>(v) / 2147483648.0f;
                }
            } else if (bits == 8) {
                sum += (static_cast<float>(buf[at]) - 128.0f) / 128.0f;
            }
        }
        out.push_back(sum / static_cast<float>(channels));
    }
    rate = sampleRate;
    return !out.empty();
}

/** 读脉冲响应并整理成目标采样率、限定长度（最多 12 块 ≈ 0.28s） */
static bool buildImpulse(const std::string& irPath, int sampleRate, std::vector<float>& out, std::string& err) {
    const int64_t maxFrames = 1024 * 12;
    std::vector<float> raw;
    int rate = 0;
    int ch = 0;
    if (!decodeToMonoFloat(irPath, raw, rate, ch, err, rate > 0 ? rate * 3 : 44100 * 3)) {
        // 系统解码器不认（常见于普通 wav 音效），直接按 WAV 读
        std::string wavErr;
        if (!readWavMono(irPath, raw, rate)) {
            if (err.empty()) {
                err = "音效文件无法解析";
            }
            (void)wavErr;
            return false;
        }
    }
    std::vector<float> resampled = resampleLinear(raw, rate, sampleRate);
    if (resampled.empty()) {
        err = "音效文件重采样失败";
        return false;
    }
    if (static_cast<int64_t>(resampled.size()) > maxFrames) {
        resampled.resize(static_cast<size_t>(maxFrames));
    }
    // 尾部淡出一点，免得截断处有硬切口
    const size_t fade = resampled.size() / 8;
    if (fade > 1) {
        for (size_t i = 0; i < fade; ++i) {
            const double t = static_cast<double>(fade - i) / static_cast<double>(fade);
            resampled[resampled.size() - fade + i] = static_cast<float>(resampled[resampled.size() - fade + i] * t);
        }
    }
    // 按「单位能量」归一化：湿声 RMS 与干声相当，混音才不会一开空间音效就明显变响/破音
    double energy = 0.0;
    for (float v : resampled) {
        energy += static_cast<double>(v) * static_cast<double>(v);
    }
    if (energy > 1e-9) {
        const double scale = 1.0 / std::sqrt(energy);
        for (float& v : resampled) {
            v = static_cast<float>(v * scale);
        }
    }
    // 再兜一道：密集短脉冲的 IR 增益太高，压一下峰值和绝对值之和
    double peak = 0.0;
    double absSum = 0.0;
    for (float v : resampled) {
        peak = std::max(peak, static_cast<double>(std::fabs(v)));
        absSum += static_cast<double>(std::fabs(v));
    }
    if (peak > 1.2 || absSum > 4.0) {
        double scale = 1.0;
        if (peak > 1.2) {
            scale = std::min(scale, 1.2 / peak);
        }
        if (absSum > 4.0) {
            scale = std::min(scale, 4.0 / absSum);
        }
        for (float& v : resampled) {
            v = static_cast<float>(v * scale);
        }
    }
    out = resampled;
    return true;
}

// ------------------------------------------------------------- 分段并行处理

static void writeWavHeaderBytes(unsigned char* out, int rate, int ch, int64_t dataBytes) {
    const int32_t riffSize = static_cast<int32_t>(dataBytes + 36);
    const int32_t dataSize = static_cast<int32_t>(dataBytes);
    const int byteRate = rate * ch * 2;
    const int32_t fmtSize = 16;
    const int16_t audioFormat = 1;
    const int16_t chValue = static_cast<int16_t>(ch);
    const int16_t blockAlign = static_cast<int16_t>(ch * 2);
    const int16_t bitsPerSample = 16;
    std::memcpy(out, "RIFF", 4);
    std::memcpy(out + 4, &riffSize, 4);
    std::memcpy(out + 8, "WAVE", 4);
    std::memcpy(out + 12, "fmt ", 4);
    std::memcpy(out + 16, &fmtSize, 4);
    std::memcpy(out + 20, &audioFormat, 2);
    std::memcpy(out + 22, &chValue, 2);
    std::memcpy(out + 24, &rate, 4);
    std::memcpy(out + 28, &byteRate, 4);
    std::memcpy(out + 32, &blockAlign, 2);
    std::memcpy(out + 34, &bitsPerSample, 2);
    std::memcpy(out + 36, "data", 4);
    std::memcpy(out + 40, &dataSize, 4);
}

struct FxJob {
    std::string pcmPath;
    std::string dstPath;
    int sampleRate = 44100;
    int srcChannels = 2;
    int outChannels = 2;
    std::vector<double> gains;
    double wet = 1.0;
    double preamp = 1.0;
    bool useIr = false;
    std::vector<float> ir;
    int64_t totalFrames = 0;
    /** >= 0 时按这个代次检查取消：后台补齐一旦被新的即时渲染打断就立刻收手 */
    int64_t cancelEpoch = -1;
};

/** 即时渲染一开始就 +1，正在跑的整首补齐会自己停下，不跟用户等的那一次抢 CPU / IO */
static std::atomic<int64_t> g_cancelEpoch{0};

/** 处理 [startFrame, endFrame)：从缓存 PCM 读，直接 pwrite 到成品文件的对应偏移 */
static bool processSegment(const FxJob& job, int64_t startFrame, int64_t endFrame, std::string& err) {
    const size_t P = 1024;
    const int chIn = job.srcChannels;
    const int chOut = job.outChannels;
    if (endFrame <= startFrame) {
        return true;
    }
    FILE* in = std::fopen(job.pcmPath.c_str(), "rb");
    if (in == nullptr) {
        err = "缓存文件打不开";
        return false;
    }
    const int outFd = ::open(job.dstPath.c_str(), O_WRONLY);
    if (outFd < 0) {
        std::fclose(in);
        err = "成品文件打不开";
        return false;
    }
    ChannelEq eq[2];
    for (int c = 0; c < 2; ++c) {
        eq[c].setup(static_cast<double>(job.sampleRate), job.gains);
    }
    Convolver convL;
    Convolver convR;
    bool useIr = false;
    if (job.useIr) {
        useIr = convL.init(job.ir, job.sampleRate) && convR.init(job.ir, job.sampleRate);
    }
    // 让滤波器与卷积状态先「跑热」，段与段拼接处才不会有咔哒声
    const int64_t preroll = useIr ? static_cast<int64_t>(P) * 12 : static_cast<int64_t>(P) * 2;
    const int64_t from = startFrame > preroll ? startFrame - preroll : 0;
    const int64_t frameBytes = static_cast<int64_t>(chIn) * 2;
    if (std::fseek(in, static_cast<long>(PCM_HEADER_BYTES + from * frameBytes), SEEK_SET) != 0) {
        std::fclose(in);
        ::close(outFd);
        err = "缓存定位失败";
        return false;
    }
    std::vector<int16_t> raw(P * static_cast<size_t>(chIn), 0);
    std::vector<float> dryL(P, 0.0f);
    std::vector<float> dryR(P, 0.0f);
    std::vector<int16_t> outBuf(P * static_cast<size_t>(chOut), 0);
    bool failed = false;
    int64_t blockIndex = 0;
    for (int64_t f = from; f < endFrame; f += static_cast<int64_t>(P)) {
        if (job.cancelEpoch >= 0 && (blockIndex++ & 7) == 0 && g_cancelEpoch.load() != job.cancelEpoch) {
            err = "已取消";
            failed = true;
            break;
        }
        std::fill(raw.begin(), raw.end(), static_cast<int16_t>(0));
        size_t want = P;
        if (job.totalFrames - f < static_cast<int64_t>(P)) {
            const int64_t left = job.totalFrames - f;
            want = left > 0 ? static_cast<size_t>(left) : 0;
        }
        if (want > 0) {
            const size_t got = std::fread(raw.data(), static_cast<size_t>(2 * chIn), want, in);
            if (got < want) {
                for (size_t i = got * static_cast<size_t>(chIn); i < raw.size(); ++i) {
                    raw[i] = 0;
                }
            }
        }
        for (size_t i = 0; i < P; ++i) {
            const float l = static_cast<float>(raw[i * static_cast<size_t>(chIn)]) / 32768.0f;
            const float r = chIn >= 2
                ? static_cast<float>(raw[i * static_cast<size_t>(chIn) + 1]) / 32768.0f
                : l;
            dryL[i] = eq[0].run(l);
            dryR[i] = eq[1].run(r);
        }
        std::vector<float> mixL(P, 0.0f);
        std::vector<float> mixR(P, 0.0f);
        // 干湿混合就地算进 mixL/mixR，不再每块临时 new 两个 wet 向量
        if (useIr) {
            const std::vector<float>& wetL = convL.process(dryL.data());
            const std::vector<float>& wetR = convR.process(dryR.data());
            const float dryGain = static_cast<float>(1.0 - job.wet);
            const float wetGain = static_cast<float>(job.wet);
            for (size_t i = 0; i < P; ++i) {
                mixL[i] = static_cast<float>(dryL[i] * dryGain + wetL[i] * wetGain);
                mixR[i] = static_cast<float>(dryR[i] * dryGain + wetR[i] * wetGain);
            }
        } else {
            for (size_t i = 0; i < P; ++i) {
                mixL[i] = dryL[i];
                mixR[i] = dryR[i];
            }
        }
        for (size_t i = 0; i < P; ++i) {
            float l = static_cast<float>(mixL[i] * job.preamp);
            float r = static_cast<float>(mixR[i] * job.preamp);
            if (l > 1.0f) {
                l = 1.0f;
            } else if (l < -1.0f) {
                l = -1.0f;
            }
            if (r > 1.0f) {
                r = 1.0f;
            } else if (r < -1.0f) {
                r = -1.0f;
            }
            if (chOut >= 2) {
                outBuf[i * 2] = static_cast<int16_t>(std::lround(l * 32767.0f));
                outBuf[i * 2 + 1] = static_cast<int16_t>(std::lround(r * 32767.0f));
            } else {
                outBuf[i] = static_cast<int16_t>(std::lround((l + r) * 0.5f * 32767.0f));
            }
        }
        const int64_t writeFrom = std::max(f, startFrame);
        const int64_t writeTo = std::min(f + static_cast<int64_t>(P), endFrame);
        if (writeTo > writeFrom) {
            const size_t skip = static_cast<size_t>(writeFrom - f);
            const size_t count = static_cast<size_t>(writeTo - writeFrom);
            const off_t offset = static_cast<off_t>(WAV_HEADER_BYTES + writeFrom * chOut * 2);
            const ssize_t written = ::pwrite(outFd, outBuf.data() + skip * static_cast<size_t>(chOut),
                                             count * static_cast<size_t>(chOut) * 2, offset);
            if (written < 0) {
                failed = true;
                break;
            }
        }
    }
    std::fclose(in);
    ::close(outFd);
    if (failed) {
        err = "成品写入失败";
        return false;
    }
    return true;
}

CacheResult PreparePcmCache(const std::string& srcPath, const std::string& pcmCachePath) {
    CacheResult res;
    if (pcmCachePath.empty()) {
        res.error = "缺少 PCM 缓存路径";
        return res;
    }
    PcmInfo info;
    if (!readPcmHeader(pcmCachePath, info)) {
        if (!decodeToPcm(srcPath, pcmCachePath, info, res.error)) {
            return res;
        }
    }
    res.ok = true;
    res.sampleRate = info.sampleRate;
    res.channels = info.channels;
    res.frames = info.frames;
    return res;
}

// ------------------------------------------------- 头段快渲染 / 后台补齐 公共件

/** 按解封装器给的时长估算整首帧数：头段要把成品文件先撑到整首长度 */
static int64_t estimateTotalFrames(const TrackProbe& probe) {
    const int rate = probe.sampleRate > 0 ? probe.sampleRate : 44100;
    if (probe.durationMs <= 0) {
        return 0;
    }
    return probe.durationMs * rate / 1000;
}

/** 依 PCM 信息与参数把 FxJob 填好（含脉冲响应预处理）；返回失败原因 */
static bool prepareJob(FxJob& job, const PcmInfo& info, const std::string& dstPath,
                       const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                       const std::string& pcmPath, std::string& err) {
    job.pcmPath = pcmPath;
    job.dstPath = dstPath;
    job.sampleRate = info.sampleRate > 0 ? info.sampleRate : 44100;
    job.srcChannels = info.channels > 0 ? info.channels : 2;
    job.outChannels = job.srcChannels >= 2 ? 2 : 1;
    job.totalFrames = info.frames;
    job.gains = gainsDb;
    job.wet = std::max(0.0, std::min(1.0, wetMix));
    double maxGain = 0.0;
    for (double g : gainsDb) {
        maxGain = std::max(maxGain, g);
    }
    // 只补 60% 增益：全补的话提升听上去跟没调一样（整体变小声）
    job.preamp = maxGain > 0.0 ? std::pow(10.0, -maxGain * 0.6 / 20.0) : 1.0;
    if (!irPath.empty()) {
        if (!buildImpulse(irPath, job.sampleRate, job.ir, err)) {
            return false;
        }
        job.useIr = true;
    }
    return true;
}

/** 建成品文件：先写 WAV 头，再按整首长度撑满（没填的区域是静音） */
static bool createBakedFile(const std::string& dstPath, int rate, int ch, int64_t dataBytes) {
    const int fd = ::open(dstPath.c_str(), O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        return false;
    }
    unsigned char header[44] = { 0 };
    writeWavHeaderBytes(header, rate, ch, dataBytes);
    const ssize_t wrote = ::pwrite(fd, header, 44, 0);
    bool ok = wrote == static_cast<ssize_t>(44);
    if (ok) {
        ok = ::ftruncate(fd, static_cast<off_t>(44 + dataBytes)) == 0;
    }
    ::close(fd);
    return ok;
}

/** 回填精确的 WAV 头（帧数与实际文件长度一致） */
static void rewriteBakedHeader(const std::string& dstPath, int rate, int ch, int64_t dataBytes) {
    const int fd = ::open(dstPath.c_str(), O_RDWR);
    if (fd < 0) {
        return;
    }
    unsigned char header[44] = { 0 };
    writeWavHeaderBytes(header, rate, ch, dataBytes);
    ::pwrite(fd, header, 44, 0);
    ::ftruncate(fd, static_cast<off_t>(44 + dataBytes));
    ::close(fd);
}

/** 把 [fromFrame, toFrame) 切段丢给 2~4 个线程并行处理 */
static bool runParallel(FxJob& job, int64_t fromFrame, int64_t toFrame, std::string& err) {
    if (toFrame <= fromFrame) {
        return true;
    }
    const size_t P = 1024;
    const int64_t total = toFrame - fromFrame;
    unsigned hw = std::thread::hardware_concurrency();
    int threads = static_cast<int>(hw == 0 ? 2 : hw);
    // 后台补齐一首三分钟的歌只给 4 线程要跑 40 多秒，头段那段静音区就太长；
    // 放宽到 6 线程（补齐是一次性任务，跑完即停，播放本身占用很少）
    if (threads > 6) {
        threads = 6;
    }
    // 只做均衡（没有卷积）时没必要占满核，留给播放器和界面
    if (!job.useIr && threads > 2) {
        threads = 2;
    }
    if (threads < 2) {
        threads = 2;
    }
    const int64_t perThread = ((total / threads) / static_cast<int64_t>(P)) * static_cast<int64_t>(P);
    if (perThread <= 0) {
        threads = 1;
    }
    std::vector<std::string> errors(static_cast<size_t>(threads));
    std::vector<std::thread> workers;
    for (int t = 0; t < threads; ++t) {
        int64_t start = threads == 1 ? fromFrame : fromFrame + perThread * t;
        int64_t end = threads == 1 ? toFrame : fromFrame + perThread * (t + 1);
        if (t == threads - 1) {
            end = toFrame;
        }
        std::string* slot = &errors[static_cast<size_t>(t)];
        workers.emplace_back([&job, start, end, slot]() {
            std::string localErr;
            if (!processSegment(job, start, end, localErr)) {
                *slot = localErr;
            }
        });
    }
    for (std::thread& w : workers) {
        w.join();
    }
    bool ok = true;
    for (const std::string& e : errors) {
        if (!e.empty()) {
            ok = false;
            if (err.empty()) {
                err = e;
            }
        }
    }
    return ok;
}

ProcessResult Process(const std::string& srcPath, const std::string& dstPath,
                      const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                      const std::string& pcmCachePath) {
    ProcessResult res;
    std::string err;
    if (pcmCachePath.empty()) {
        res.error = "缺少 PCM 缓存路径";
        return res;
    }
    PcmInfo info;
    TrackProbe probe;
    int64_t est = 0;
    if (probeAudioTrack(srcPath, probe, err)) {
        est = estimateTotalFrames(probe);
    }
    err.clear();
    const bool haveCache = readPcmHeader(pcmCachePath, info);
    // 缓存里可能只是头段那几十秒：整首处理必须补成完整长度，
    // 否则成品文件会被截短，表现为「歌变短」
    const bool complete = haveCache && est > 0 && info.frames + 2048 >= est;
    if (!complete) {
        if (!decodeToPcm(srcPath, pcmCachePath, info, err)) {
            res.error = err;
            return res;
        }
    }
    FxJob job;
    if (!prepareJob(job, info, dstPath, gainsDb, wetMix, irPath, pcmCachePath, err)) {
        res.error = err;
        return res;
    }
    const int64_t dataBytes = job.totalFrames * job.outChannels * 2;
    if (!createBakedFile(dstPath, job.sampleRate, job.outChannels, dataBytes)) {
        res.error = "写不出输出文件";
        return res;
    }
    if (!runParallel(job, 0, job.totalFrames, err)) {
        res.error = err;
        return res;
    }
    rewriteBakedHeader(dstPath, job.sampleRate, job.outChannels, dataBytes);
    res.sampleRate = job.sampleRate;
    res.channels = job.outChannels;
    res.durationMs = job.sampleRate > 0 ? job.totalFrames * 1000 / job.sampleRate : 0;
    res.fromFrame = 0;
    res.toFrame = job.totalFrames;
    res.totalFrames = job.totalFrames;
    res.ok = job.totalFrames > 0;
    if (!res.ok) {
        res.error = "没有写出任何音频数据";
    }
    return res;
}

ProcessResult ProcessHead(const std::string& srcPath, const std::string& dstPath,
                          const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                          const std::string& pcmCachePath, int64_t positionMs, int64_t leadMs,
                          const std::string& fullPcmPath, int64_t totalMs) {
    ProcessResult res;
    std::string err;
    if (pcmCachePath.empty()) {
        res.error = "缺少 PCM 缓存路径";
        return res;
    }
    // 先掐掉可能正在跑的后台补齐：它会把整首歌解一遍并把所有核占满，
    // 用户这一下要等的是即时生效，不能让补齐挡在前面。
    g_cancelEpoch.fetch_add(1);
    TrackProbe probe;
    if (!probeAudioTrack(srcPath, probe, err)) {
        res.error = err;
        return res;
    }
    const int rate = probe.sampleRate > 0 ? probe.sampleRate : 44100;
    int64_t estTotal = estimateTotalFrames(probe);
    // 播放器给的时长比解封装器可靠：解封装器对不少本地文件给不出时长（返回 0），
    // 那样成品文件就只能撑到头段长度，用户就会看到「歌变短了」。
    if (totalMs > 0) {
        const int64_t byPlayer = totalMs * rate / 1000;
        if (byPlayer > estTotal) {
            estTotal = byPlayer;
        }
    }
    if (estTotal <= 0) {
        // 两条路都拿不到整首长度：不能用头段这套（长度会错），退回整首处理
        return Process(srcPath, dstPath, gainsDb, wetMix, irPath, pcmCachePath);
    }
    int64_t posFrame = positionMs > 0 ? positionMs * rate / 1000 : 0;
    if (leadMs <= 0) {
        leadMs = 12000;
    }
    int64_t needFrames = posFrame + leadMs * rate / 1000;

    PcmInfo info;
    std::string cachePath = pcmCachePath;
    // 整首 PCM 缓存已经存在（补齐跑完过、或预热填过）就直接用，连解码都省掉
    PcmInfo fullInfo;
    bool usingFull = false;
    if (!fullPcmPath.empty() && fullPcmPath != pcmCachePath && readPcmHeader(fullPcmPath, fullInfo) &&
        fullInfo.frames >= needFrames) {
        cachePath = fullPcmPath;
        info = fullInfo;
        usingFull = true;
    }
    if (!usingFull) {
        const bool cached = readPcmHeader(pcmCachePath, info);
        if (!cached || info.frames < needFrames) {
            // 只解到需要的长度：一首五分钟的歌，头段通常只需解前几十秒
            if (!decodeToPcm(srcPath, pcmCachePath, info, err, needFrames)) {
                res.error = err;
                return res;
            }
        }
    }
    if (posFrame >= info.frames) {
        posFrame = 0;
    }
    int64_t toFrame = needFrames < info.frames ? needFrames : info.frames;
    if (toFrame <= posFrame) {
        posFrame = 0;
        toFrame = info.frames;
    }

    FxJob job;
    if (!prepareJob(job, info, dstPath, gainsDb, wetMix, irPath, cachePath, err)) {
        res.error = err;
        return res;
    }
    // 撑满到整首长度，播放器的 fdSrc 才能覆盖全曲，不会播到头段末尾就结束。
    // 时长有播放器给的准值就只留 0.3 秒余量，纯靠解封装器估算时才多给 2 秒。
    const int64_t margin = totalMs > 0 ? static_cast<int64_t>(rate) * 3 / 10 : static_cast<int64_t>(rate) * 2;
    const int64_t headerFrames = estTotal > info.frames ? estTotal + margin : info.frames;
    const int64_t dataBytes = headerFrames * job.outChannels * 2;
    if (!createBakedFile(dstPath, job.sampleRate, job.outChannels, dataBytes)) {
        res.error = "写不出输出文件";
        return res;
    }
    if (!runParallel(job, posFrame, toFrame, err)) {
        res.error = err;
        return res;
    }
    res.sampleRate = job.sampleRate;
    res.channels = job.outChannels;
    res.durationMs = headerFrames * 1000 / (job.sampleRate > 0 ? job.sampleRate : 44100);
    res.fromFrame = posFrame;
    res.toFrame = toFrame;
    res.totalFrames = headerFrames;
    res.ok = toFrame > posFrame;
    if (!res.ok) {
        res.error = "头段没有写出音频数据";
    }
    return res;
}

ProcessResult ProcessRest(const std::string& srcPath, const std::string& dstPath,
                          const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                          const std::string& pcmCachePath) {
    ProcessResult res;
    std::string err;
    if (pcmCachePath.empty()) {
        res.error = "缺少 PCM 缓存路径";
        return res;
    }
    TrackProbe probe;
    int64_t estTotal = 0;
    if (probeAudioTrack(srcPath, probe, err)) {
        estTotal = estimateTotalFrames(probe);
    }
    PcmInfo info;
    const bool cached = readPcmHeader(pcmCachePath, info);
    // 头段可能只解了前几十秒，这里补齐整首。
    // 注意：解封装器给不出时长时不能认为「够长了」——否则会拿一段头段 PCM 当整首，
    // 补齐后还把成品文件截短，用户就会看到「歌变短」。
    const bool enough = cached && estTotal > 0 && info.frames + 2048 >= estTotal;
    if (!enough) {
        if (!decodeToPcm(srcPath, pcmCachePath, info, err, 0)) {
            res.error = err;
            return res;
        }
    }
    FxJob job;
    if (!prepareJob(job, info, dstPath, gainsDb, wetMix, irPath, pcmCachePath, err)) {
        res.error = err;
        return res;
    }
    // 记下代次：这期间用户又调了参数/换了歌，即时渲染会 +1，这里就提前收手
    job.cancelEpoch = g_cancelEpoch.load();
    if (!runParallel(job, 0, job.totalFrames, err)) {
        if (job.cancelEpoch >= 0 && g_cancelEpoch.load() != job.cancelEpoch) {
            res.cancelled = true;
            res.error = "已取消";
            // 解码已经做完了：把帧数报回去，调用方可以把这份 PCM 留作正式缓存，
            // 下一次调节就不用再解一遍
            res.sampleRate = job.sampleRate;
            res.channels = job.outChannels;
            res.totalFrames = job.totalFrames;
            return res;
        }
        res.error = err;
        return res;
    }
    const int64_t dataBytes = job.totalFrames * job.outChannels * 2;
    rewriteBakedHeader(dstPath, job.sampleRate, job.outChannels, dataBytes);
    res.sampleRate = job.sampleRate;
    res.channels = job.outChannels;
    res.durationMs = job.sampleRate > 0 ? job.totalFrames * 1000 / job.sampleRate : 0;
    res.fromFrame = 0;
    res.toFrame = job.totalFrames;
    res.totalFrames = job.totalFrames;
    res.ok = job.totalFrames > 0;
    if (!res.ok) {
        res.error = "补齐没有写出音频数据";
    }
    return res;
}

void ScheduleFillRest(const std::string& srcPath, const std::string& dstPath,
                      const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                      const std::string& pcmCachePath, int64_t delayMs) {
    // 记下当前代次：这段时间里用户又调参数 / 换歌，ProcessHead 会 +1，本次补齐就作废
    const int64_t epoch = g_cancelEpoch.load();
    const int64_t waitMs = delayMs > 0 ? delayMs : 400;
    std::string src = srcPath;
    std::string dst = dstPath;
    std::vector<double> gains = gainsDb;
    double wet = wetMix;
    std::string ir = irPath;
    std::string pcm = pcmCachePath;
    std::thread([epoch, waitMs, src, dst, gains, wet, ir, pcm]() {
        std::this_thread::sleep_for(std::chrono::milliseconds(waitMs));
        if (g_cancelEpoch.load() != epoch) {
            OH_LOG_Print(LOG_APP, LOG_INFO, 0xA0B1, "MeluneFx", "fill skip (superseded)");
            return;
        }
        // 成品已经被清理（切歌 / 关效果）就别再动它：不带 O_CREAT，文件没了自然写不进去
        if (::access(dst.c_str(), F_OK) != 0) {
            OH_LOG_Print(LOG_APP, LOG_INFO, 0xA0B1, "MeluneFx", "fill skip (file gone)");
            return;
        }
        const auto t0 = std::chrono::steady_clock::now();
        OH_LOG_Print(LOG_APP, LOG_INFO, 0xA0B1, "MeluneFx", "fill start");
        ProcessResult res = ProcessRest(src, dst, gains, wet, ir, pcm);
        const int64_t ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                               std::chrono::steady_clock::now() - t0).count();
        OH_LOG_Print(LOG_APP, LOG_INFO, 0xA0B1, "MeluneFx",
                     "fill end ok=%{public}d cancelled=%{public}d frames=%{public}lld cost=%{public}lldms",
                     res.ok ? 1 : 0, res.cancelled ? 1 : 0, static_cast<long long>(res.totalFrames),
                     static_cast<long long>(ms));
        // 跑完了给 ArkTS 留个戳：头段末端前它会看这个戳判断「整首是不是真的填满了」，
        // 没填满就得先换回原声，不能让用户一直听静音。
        const std::string stamp = dst + ".full";
        if (res.ok) {
            const int fd = ::open(stamp.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (fd >= 0) {
                const char one = '1';
                ::write(fd, &one, 1);
                ::close(fd);
            }
        } else if (!res.cancelled) {
            ::unlink(stamp.c_str());
        }
        (void)res;
    }).detach();
}

} // namespace melune
