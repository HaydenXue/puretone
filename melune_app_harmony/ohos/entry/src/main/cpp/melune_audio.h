#ifndef MELUNE_AUDIO_H
#define MELUNE_AUDIO_H

#include <cstdint>
#include <string>
#include <vector>

namespace melune {

struct ProcessResult {
    bool ok = false;
    /** 被新一轮即时渲染打断（后台补齐常见）：不算失败，调用方直接丢掉结果即可 */
    bool cancelled = false;
    std::string error;
    int sampleRate = 0;
    int channels = 0;
    int64_t durationMs = 0;
    /** 本次真正写进成品的帧区间 [fromFrame, toFrame)，全是 44.1k 之类的采样点下标 */
    int64_t fromFrame = 0;
    int64_t toFrame = 0;
    /** 整首有多少帧（头段用解封装器给的时长估算，后台补齐后是精确值） */
    int64_t totalFrames = 0;
};

/**
 * 解码 srcPath 的音频，施加 10 段均衡（gainsDb，单位 dB，长度 10）与
 * 脉冲响应卷积（irPath 为空则不卷积，wetMix 为干湿比 0~1），
 * 结果写成 16bit WAV 到 dstPath。
 *
 * pcmCachePath 非空时用来缓存解好的 16bit PCM：同一首歌第二次调参数
 * 直接复用，省掉整首歌的解码时间。
 */
ProcessResult Process(const std::string& srcPath, const std::string& dstPath,
                      const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                      const std::string& pcmCachePath);

/**
 * 头段快渲染：只为「当前播放位置往后的 leadMs 毫秒」做处理，写进 dstPath 的对应偏移，
 * 让效果在一秒左右就能听出来。成品文件会先按估算总长度撑满（后面是静音），
 * 所以播放器换到这个文件不会在头段末尾断掉。
 *
 * 调用方拿到 ok 后立刻换源，再调 ProcessRest 在后台把整首补齐。
 */
ProcessResult ProcessHead(const std::string& srcPath, const std::string& dstPath,
                         const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                         const std::string& pcmCachePath, int64_t positionMs, int64_t leadMs,
                         const std::string& fullPcmPath, int64_t totalMs);

/**
 * 后台补齐：把整首（含头段之外的全部）按同一套参数写进 dstPath，并回填精确的 WAV 头。
 * 只写文件、不换源，播放中调用是安全的（写入内容与已播部分一致）。
 */
ProcessResult ProcessRest(const std::string& srcPath, const std::string& dstPath,
                         const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                         const std::string& pcmCachePath);

/**
 * 头段渲染成功后由 native 自己排队补齐整首（内部起 C++ 线程，不依赖 ArkTS 定时器）。
 *
 * 为什么必须放在 native：ArkTS 的 setTimeout 链在应用退到后台 / 锁屏 / 卡片场景
 * 会被系统冻结调度，补齐迟迟不跑，而头段成品只有前 leadMs 有声音，用户就会听到
 * 「播放一段之后整首没声音」（进度条照走）。C++ 线程不受 ArkTS 调度影响。
 *
 * delayMs 内若用户又调了参数 / 换了歌（epoch 变了）或成品文件已被清理，直接放弃。
 */
void ScheduleFillRest(const std::string& srcPath, const std::string& dstPath,
                      const std::vector<double>& gainsDb, double wetMix, const std::string& irPath,
                      const std::string& pcmCachePath, int64_t delayMs);

struct CacheResult {
    bool ok = false;
    std::string error;
    int sampleRate = 0;
    int channels = 0;
    int64_t frames = 0;
};

/**
 * 只做解码：把源文件解成 16bit PCM 写进 pcmCachePath（已有可持续用则直接返回）。
 * 播放器在换曲空闲时先调它，用户再调均衡 / 空间音效时就不必等解码。
 */
CacheResult PreparePcmCache(const std::string& srcPath, const std::string& pcmCachePath);

} // namespace melune

#endif // MELUNE_AUDIO_H
