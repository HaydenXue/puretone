# 弥音 · MELUNE 局域网 DLNA / UPnP 音频投放实施报告（Phase 0–3）

> 范围：Android 端局域网 UPnP/DLNA 音频投放从可行性验证到产品化收尾的完整实施记录（Phase 0 可行性验证、Phase 1 最小可用版本、Phase 2 队列与状态融合、Phase 3 体验打磨与稳定性修复）。
> 原则：纯端侧实现，不引入云端中转、遥测或第三方统计；仅投放在线直链音频，不绕过版权与 VIP 限制。

---

## 1. 总体结论

- **方案可行**：通过 vendored 的 UPnPCast 本地模块与自研 `DlnaCastController`，在 Android 端实现局域网 DLNA/UPnP 渲染设备的发现、投放、播放控制、队列同步、状态恢复与后台保活。
- **首期范围**：仅支持渲染器可直接访问的在线 HTTP(S) 音频直链（MP3 / AAC / M4A / FLAC）；本地音乐、离线缓存、需要特殊请求头或代理的音源暂不支持。
- **体验闭环**：投放成为与本地播放并列的一等播放目标；进度、歌词、通知栏、MediaSession、锁屏/蓝牙媒体键、队列自动续播均随远端同步；断开或失联后可回到本机当前曲目继续播放。
- **共存发布**：Android `applicationId` 使用独立标识 `io.github.heyiwf.puretone`，可与上游分发版本同时安装；内部 Kotlin 命名空间保持不变，避免无意义的全量改名。

---

## 2. 架构与代码落点

| 层级 | 主要文件 | 职责 |
| --- | --- | --- |
| 协议库（vendored） | `android/upnpcast/` | 本地维护的 UPnPCast 1.3.0（MIT）模块，包含 SSDP/SOAP 协议修复、单播 M-SEARCH 兜底、DIDL-Lite MIME 识别增强 |
| 原生控制器 | `android/app/src/main/java/com/xhd2005/puretone/player/DlnaCastController.kt` | 投放状态机、会话与轮询、近结尾判定、切歌、播放重试、网络中断退出 |
| 原生传输层 | `.../player/DlnaCastAndroid.kt` | 封装 UPnP 传输、实时进度/音量查询、直链 Range 探测与校验 |
| 原生桥接 | `.../plugins/DlnaCastPlugin.kt` | Capacitor 插件：设备搜索、投放/切歌、播放控制、音量、断开、状态事件 |
| 播放服务融合 | `.../player/EchoPlaybackService.kt` | `CastSessionPlayer`、MediaSession/元数据/封面映射、DSP 旁路、锁与网络监听、后台保活、退出后的本机恢复 |
| 前端桥接与状态 | `src/native/dlnaCast.ts`、`src/stores/player.ts` | 类型化调用、状态同步、队列自动前进/跳过、错误处理、本机回退与歌词时间插值 |
| 投放界面 | `src/components/DlnaCastSheet.vue`、`src/components/NowPlayingSheet.vue`、`src/components/AudioEffectSheet.vue` | 设备发现/手动 IP、投放状态与音量卡片、播放页投放徽标、旁路提示与禁用态 |
| 测试 | `tests/dlnaCast.test.ts`、`DlnaCastControllerTest.kt` | 前端行为/源码契约测试与 Kotlin 控制器状态机单测 |

---

## 3. Phase 0：可行性验证与协议修复

### 3.1 目标与结论

验证在 Android 端直接向局域网 DLNA 渲染器投放在线音频直链的可行性，包括发现、投放、控制、格式兼容与工程集成。

- UPnPCast 本地模块完成「发现 → `SetAVTransportURI` → `Play` → 暂停 / 继续 / Seek / 音量」全链路；
- 直链可行性探测表明，普通在线音频直链可被裸 HTTP 客户端以 Range 请求直接拉流，渲染器无需手机代理即可播放；直链带时效签名，必须在投放时刻重新解析；
- Android 15 以下系统兼容性审计确认：库源码未发现 API 24+ 硬性调用，可通过 `tools:overrideLibrary` 与运行时版本门禁保持 `minSdk 23`，不支持环境优雅降级。

### 3.2 发现并修复的协议兼容问题

| 问题 | 处理 |
| --- | --- |
| SSDP M-SEARCH 行尾使用 LF，严格渲染器忽略请求 | 生成 M-SEARCH 时统一使用 CRLF（`\r\n`） |
| SOAP Envelope 的 XML 声明前存在前导空白，严格 XML 解析失败 | 构造 SOAP 请求时对完整 envelope 执行 `.trim()`，确保 `<?xml ...?>` 位于字节 0 |
| 部分网络（AP 隔离、NAT 等）组播 SSDP 不可达 | 增加单播 M-SEARCH 目标参数 `setUnicastSearchTargets()`，支持 `ip` 或 `ip:port` 指定设备发现；投放面板同时提供手动输入 IP 入口 |
| `detectMimeType()` 对 FLAC / M4A / AAC 等扩展名识别不足 | 扩充 DIDL-Lite MIME 推断，并在投放时显式携带准确 `mimeType` |
| 部分 CDN 返回 `application/octet-stream` | 探测层接受非文本/非 JSON/非 XML 的音频响应，结合 DIDL 元数据与扩展名播放 |

### 3.3 安全与合规约束

- 为支持用户在任意局域网地址上的 DLNA 渲染器控制与直链拉流，Android Network Security Config 允许应用使用明文 HTTP（局域网渲染器地址无法在编译期按网段配置）；账号、更新与公网服务接口继续使用 HTTPS，不向明文端点发送凭据；
- 不收集、不上报设备信息、播放记录或凭据；不上传账号 Cookie/Token 到任何第三方服务；
- 仅调用公开 UPnP AVRenderingControl/AVTransport 接口，不包含绕过 DRM 或自动签到/解锁 VIP 的逻辑。

---

## 4. Phase 1：最小可用版本（MVP）

### 4.1 原生侧

- **控制器**：`DlnaCastController` 实现设备搜索、投放校验、连接与播放、暂停/继续、Seek、音量、断开；会话建立后按 1 秒周期轮询 `GetTransportInfo`/`GetPositionInfo`，连续 3 次失败以 `DEVICE_LOST` 退出。
- **投放校验与探测**：直链须为 `http://` 或 `https://`，拒绝 `content://`、`file://`、`blob:`、本地缓存域与含请求头的音源；使用 Range 探测确认可达与返回内容，支持 MP3/AAC/M4A/FLAC。
- **错误状态**：统一定义 `UNSUPPORTED_ANDROID`、`UNSUPPORTED_SOURCE`、`UNSUPPORTED_FORMAT`、`UNSUPPORTED_HEADERS`、`SOURCE_UNREACHABLE`、`CAST_FAILED`、`DEVICE_LOST`、`NETWORK_LOST` 等。
- **播放服务融合**：`EchoPlaybackService` 增加投放薄分支：进入投放时快照本机位置/播放态、暂停本机 ExoPlayer、释放本机音频焦点与临时锁、取消渐变/预加载任务；控制命令（播放/暂停/Seek/音量）与媒体键转发到投放控制器；通知栏、桌面组件与 `timeUpdate` 事件跟随远端状态。
- **桥接**：`DlnaCastPlugin` 暴露 `isSupported / getState / search / cast / switchTrack / control / setVolume / disconnect`，控制器状态变化通过 `castState` 事件下发前端。

### 4.2 前端与界面

- **状态管理**：`src/native/dlnaCast.ts` 提供类型化封装与 MIME/请求头/单播地址校验；`player.ts` 新增 `castTarget / castPhase / castVolume / isCasting`，投放前重新解析音源、解析失败给出 Toast，并处理状态同步与失败回滚。
- **设备发现面板**：`DlnaCastSheet.vue` 支持自动搜索、超时与空状态、重新搜索、设备列表、手动输入 IP 单播发现；投放中面板显示设备状态、设备音量与断开按钮。
- **播放页入口**：`NowPlayingSheet.vue` 提供投放入口与投放状态徽标；`ui.ts` 将播放入口纳入全局返回键/遮罩层管理。
- **兼容性**：界面继续遵循 Android WebView Chromium 80+ 约束（不使用 `oklch()/oklab()/:where()/@layer` 等新语法），不引入新的 UI 依赖。

---

## 5. Phase 2：队列与状态融合

### 5.1 自动切歌与播放模式

- **近结尾判定**：轮询中对 `duration > 0` 计算剩余时长：
  - `PLAYING` 且剩余 ≤ 700ms 触发；
  - 渲染器在曲末回落到 `PAUSED/STOPPED` 且上一拍仍为 `PLAYING`、剩余 ≤ 1500ms 触发；
  - 同一曲目只触发一次；`cast / switchTrack / seek / disconnect / 失联 / 网络中断` 均重置门闩。
- **队列联动**：`onNearEnd` 经桥接发送 `castAutoNext`，前端 `handleCastTrackEnded()` 按当前播放模式前进/循环/重播；`next()/previous()` 在投放态改走投放队列，不再要求先断开。
- **切歌实现**：`switchTrack()` 在原设备与会话内重新 `SetAVTransportURI + Play`，保持设备音量；切歌前即时重新解析直链并做格式/请求头校验；不可投放曲目自动跳过（最多 5 次），手动切歌失败回退当前曲目并提示；渲染器连接失败才以 `CAST_FAILED` 结束会话。
- **覆盖模式**：顺序、列表循环、随机（保留置顶/洗牌索引）、单曲循环（重启当前曲）、FM 末尾补歌与电台续播；自动前进跳过本地/离线缓存/请求头/不支持格式曲目。

### 5.2 MediaSession 与远端状态映射

- `PlaybackDeck` 使用命名 `CastSessionPlayer : ForwardingPlayer`，在投放态覆盖：
  - `getPlaybackState()`：`CONNECTING/BUFFERING → STATE_BUFFERING`，`PLAYING/PAUSED/STOPPED → STATE_READY`；
  - `getPlayWhenReady()`、`isPlaying()`、`getCurrentPosition()`、`getDuration()`、`getMediaMetadata()` 返回投放控制器状态与当前元数据/封面；
  - `isCurrentMediaItemSeekable()`、`hasNext/PreviousMediaItem()` 与可用命令返回远端队列语义；
  - `play/pause/setPlayWhenReady/seekTo` 及切歌命令委托投放控制器。
- 维护 MediaSession 注册的 `Player.Listener`，在进入/退出投放、相位变化、切歌元数据变化与异常位置跳变时合成回调并刷新通知/系统媒体控件。
- `syncCastMetadata()` 同步曲目、歌手、专辑、封面、时长与 `trackSeq`；封面优先命中内存缓存，缺失时异步加载后刷新通知。
- 远端 `PAUSED/PLAYING/STOPPED` 状态被实时感知并同步到面板、通知栏与 MediaSession；远端停止不会自动结束投放会话，便于用户继续播放。

### 5.3 DSP / EQ / 无缝播放旁路

- 投放期间对本地两路 Deck 调用 `setExclusiveBypass(true)`，取消本地淡化、重试、无缝预取、前瞻加载与 EOF 兜底任务；退出投放后恢复本地旁路状态。
- `AudioEffectSheet.vue` 在投放态显示旁路横幅并将控制项置灰禁用（`data-audio-cast-bypass` / `aes-cast-locked`），重置按钮不可用，避免用户误以为本机音效对远端生效。

### 5.4 后台保活与异常恢复

- **锁与保活**：投放期间服务 `isCurrentlyActive()` 返回 true，`onTaskRemoved` 保持服务存活；持有 `PARTIAL_WAKE_LOCK` 与高性能 `WifiLock`（退出或切回本机时按需释放）；前台通知通过 `CastSessionPlayer` 保持播放态。
- **网络中断**：`ConnectivityManager.registerDefaultNetworkCallback` 检测断网；丢失 WLAN/以太网传输时调用 `abortForNetworkLoss()` 停止传输并以 `NETWORK_LOST` 退出，前端清空投放目标、提示并回退本机。
- **设备失联**：轮询连续 3 次失败以 `DEVICE_LOST` 退出并回退本机。
- **进度与歌词**：轮询进度复用原生 `timeUpdate` 事件驱动进度条、桌面歌词与锁屏歌词；`syncLiveLyricLine(posMs, force)` 在投放暂停/Seek 时强制对齐歌词；切歌时重置歌词缓存并加载新歌词。

---

## 6. Phase 3：体验打磨、稳定性与发布共存

### 6.1 投放面板精简

- 激活投放面板移除歌曲标题/歌手、进度条与上一首/播放暂停/下一首按钮，播放控制统一由播放页接管。
- 设备状态、设备音量滑条与断开按钮合并为一张卡片；发现页简化文案，移除冗余提示；「找不到设备？」卡片保留手动输入设备 IP 进行单播发现。
- 播放页的「投放中 · 设备名」徽标移动到播放进度条上方并水平居中，与进度条的垂直间距和原有文字行一致；胶囊字体/尺寸/颜色/圆角与音质标签保持一致。

### 6.2 切歌与断开稳定性

- **切歌后自动播放**：部分渲染器在曲目切换与上一曲结束的竞态窗口内会丢弃紧随 `SetAVTransportURI` 的 `Play`，导致新曲停在暂停态。新增切歌后校验：轮询渲染器进度，若状态为暂停/停止/空闲则重发 `Play`（最多 5 次、间隔 300ms），直到确认新曲目已以新位置播放。
- **断开后恢复当前曲目**：服务记录投放起始 `trackSeq`、是否发生过切歌及最后投放位置；若投放中切过歌，退出投放时不恢复投放前的本地 Deck。前端标记 `castTrackSwitched`，在断开或异常退出时重新加载当前投放曲目，并按最后投放进度与播放态继续本机播放；若未切歌则直接恢复本机 Deck 至当前进度。睡眠定时「本曲后停」场景抑制自动续播。
- **歌词流畅度**：投放进度来自 1 秒轮询，而歌词时钟原有外推上限仅 450ms，导致每秒出现短暂冻结再跳变。将投放态歌词时间外推窗口扩大到 1800ms（覆盖轮询周期），使 Canvas 歌词逐帧平滑推进，不增加额外轮询请求。
- **进度同步与切歌竞态**：轮询改用实时进度与传输状态，并按状态版本号应用结果，避免慢轮询覆盖切歌后的新状态或乱序通知；进度与状态事件携带 `trackSeq`，播放服务忽略旧曲目的滞后事件。前端切歌在原生确认新直链后依次提交曲目索引，串行化连续切歌请求，切歌期间过滤旧事件与状态对齐；旧曲暂停或临近结尾时切歌前先重置渲染器，避免旧曲重启或新曲瞬间结束，并在切歌后短暂出现异常 EOF 时仅重启当前曲目一次。
- **回归测试**：控制器测试补充切歌竞态、旧曲暂停态不误发 `Play`、近结尾重置等场景；前端测试补充切歌失败回滚、切歌后异常 EOF 恢复与自动续播场景。

### 6.3 发布与共存

- Android `applicationId` 使用 `io.github.heyiwf.puretone`，与上游包名独立，可同时安装；`capacitor.config.ts` 与生成配置同步该应用标识。
- 现有 Kotlin 命名空间、原生包路径与存储键保持不变，避免大面积迁移和插件不兼容；应用内文案与设置迁移逻辑保持现有行为。
- 音频效果面板顶部选中音质标签不再被截断，优先保证标签完整显示、标题在空间不足时收缩。
- Phase 3 未再新增第三方依赖、遥测、统计或云端中转；vendored UPnPCast 保持 MIT 许可并在 `THIRD_PARTY_NOTICES.md` 中注明。

---

## 7. 验证与测试

### 7.1 自动化验证

| 检查项 | 结果 |
| --- | --- |
| 前端类型检查 `vue-tsc --noEmit` | 通过 |
| 前端单元测试 `vitest run` | 全部通过（含 DLNA 控制器交互、队列切歌/跳过、远端状态、断开恢复、UI/CSS 契约） |
| 前端构建 `vite build` | 通过 |
| Android 单元测试 `:app:testDebugUnitTest` | 全部通过（含 `DlnaCastControllerTest`：校验拒绝、投放/轮询/控制、切歌保持会话、切歌暂停重发 Play、近结尾判定、网络中断与失联等） |
| Android Debug APK 构建 `:app:assembleDebug` | 通过 |

### 7.2 端到端验证场景

在 Android 15 运行环境与局域网 DLNA 音频渲染器上完成以下流程验证：

1. **发现与投放**：自动搜索/手动输入 IP 单播发现设备 → 在线曲目投放 → 渲染器拉流播放；面板与播放页同步显示投放态。
2. **播放控制**：投放中暂停/继续、播放中 Seek、设备音量调节、断开投放；渲染器、通知栏与 MediaSession 状态同步。
3. **队列续播**：曲目近结尾时触发自动切歌；不可投放曲目自动跳过；单曲循环/手动上一首、下一首按预期工作；切歌后渲染器保持播放态。
4. **远端状态同步**：渲染器侧暂停/停止/恢复与 MediaSession 指令（播放/暂停）保持同步；远端停止不误结束会话。
5. **异常恢复**：断开投放后本机按当前曲目与最后进度继续播放；投放中网络中断触发 `NETWORK_LOST` 并退出投放回退本机；渲染器失联以 `DEVICE_LOST` 结束。
6. **后台与 UI**：投放中锁屏/切后台通知保持播放态；音效面板旁路提示与禁用态正确；投放徽标布局与字体样式与设计一致。

---

## 8. 已知限制与后续方向

| 项目 | 当前状态 / 说明 |
| --- | --- |
| 本地音乐、离线缓存、代理与特殊请求头音源 | 首期明确拒绝并提示；后续可评估端侧本地代理/缓存流方案 |
| 多音质回退 | 解析失败或格式不支持时提示，不自动降档重试 |
| 设备能力探测 | 未接入 `GetProtocolInfo` 能力矩阵，按保守白名单与协议兼容策略工作 |
| API 23 运行时 | 保留 `minSdk 23` 门禁与降级路径，未单独做低版本运行时验证 |
| 长时间后台稳定性 | 已实现网络监听、锁与前台保活；连续数小时 Doze/厂商冻结场景建议专项验证 |
| 第三方车机/厂商媒体控件 | 已通过标准 MediaSession 接口转发；个别 ROM 的自定义媒体面板适配需按机型验证 |
| 直链过期 | 投放与切歌时即时解析；超长单曲播放期间签名过期不自动续链 |

---

## 9. 合规声明

- 所有逻辑运行在设备本地，不包含遥测、广告、分析或外部上报；
- 不包含绕过 DRM、破解 VIP、自动签到/领取或批量抓取版权内容的代码；
- 第三方组件及许可记录于 `THIRD_PARTY_NOTICES.md` 与 `android/upnpcast/LICENSE`；
- 投放能力仅面向用户自行拥有或有权访问的局域网 DLNA 设备与音频直链。
