# MELUNE 弥音 · HarmonyOS 工程

MELUNE（弥音）在鸿蒙手机端的移植工程。基于上游 `puretone-2.8.7-beta.8`（Vue 3 + Capacitor 7 + Kotlin/Media3，GPL-3.0）。

**架构**：ArkWeb 承载原版 Web 前端（一行未改），ArkTS 侧实现 Capacitor 的插件契约，两者通过 `window.meluneBridge` 通信。

**当前状态**：已在 DevEco Studio 26.0.1 上编译通过并签出可安装的 HAP（`out/melune-2.8.7-signed.hap`，4.3 MB）。完整评估见 [`docs/移植评估.md`](docs/移植评估.md)。

---

## 1. 本机环境（已实测）

| 项 | 实际情况 |
|---|---|
| DevEco Studio | 26.0.1.450，装在 `D:\Program Files\Huawei\DevEco Studio` |
| SDK | 26.0.1.130 / API 26（Release），随 IDE 安装在 `sdk\default` |
| hvigor | 6.26.22（`tools\hvigor`） |
| ohpm | 26.0.1.220 |
| JDK | IDE 内置 JBR（`jbr\bin\java.exe`） |
| 工程 SDK 配置 | `compileSdkVersion` / `targetSdkVersion` = `26.0.1`，`compatibleSdkVersion` = `5.0.0(12)` |

> 注意：工程原本写 26.0.0，因本机只装了 26.0.1 SDK，已统一改成 26.0.1。若换到只装 26.0.0 的机器，四处版本号要一起改回去。

## 2. 已有产物

| 文件 | 说明 |
|---|---|
| `out/melune-2.8.7-signed.hap` | **已签名**，4.3 MB / 330 条目，`verify-app` 校验通过 |
| `out/melune-2.8.7-unsigned.hap` | 未签名原始包 |
| `entry/src/main/resources/rawfile/web/` | Web 产物（319 文件 / 4.11 MB） |

HAP 内部结构（已核对）：

```
module.json  resources.index  ets/modules.abc  pack.info
resources/base/media/app_icon.png
resources/rawfile/web/index.html + 318 个 assets
```

## 3. 构建与签名

全部用 DevEco 自带的命令行工具，不依赖 IDE 界面：

```powershell
# 编译（等价于 IDE 的 Build > Build Hap(s)）
$deveco = 'D:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$deveco\sdk"
$env:PATH = "$deveco\tools\node;$deveco\tools\ohpm\bin;$deveco\jbr\bin;$env:PATH"
node "$deveco\tools\hvigor\bin\hvigorw.js" assembleHap --mode module -p product=default -p module=entry@default

# 签名 + 校验 + 归档到 out\（一条命令）
.\scripts\sign-hap.ps1

# 或者一步到位：先编译再签名
.\scripts\sign-hap.ps1 -Build
```

实测：编译 8.4 秒 / 34 个任务，签名 1.4 秒。

### 为什么不用 IDE 的 signingConfigs

在 `build-profile.json5` 里写明文密码会直接失败：

```
hvigor ERROR: 00303116 Configuration Error
The length of the storePassword or keyPassword field in the signature configuration is less than 32.
```

hvigor 只接受 DevEco 用本机密钥加密后的密文（≥32 位），命令行没法伪造。所以本工程的做法是：**hvigor 只负责出 unsigned HAP，签名交给 `hap-sign-tool` 单独做**，效果一致且可脚本化、可进 CI。

## 4. 签名材料

`signature/` 下的文件由 `scripts/sign-hap.ps1` 自动生成，全部来自 SDK 自带的 OpenHarmony 测试证书链：

| 文件 | 来源 |
|---|---|
| `app-release.cer` | `UnsgnedReleasedProfileTemplate.json` 内嵌的 leaf 证书 |
| `root-ca.cer` / `sub-ca.cer` | 从 `OpenHarmony.p12`（密码 123456）导出 |
| `app-release-chain.cer` | leaf + 二级 CA + 根 CA，`sign-app` 要求必须是链 |
| `melune-profile.json` | 基于官方 release 模板，改 bundleName / 版本 / 有效期 |
| `melune.p7b` | 用 `OpenHarmonyProfileRelease.pem` 签名的 Provision Profile |

签名链：`OpenHarmony Application Release` → `OpenHarmony Application CA` → `OpenHarmony Application Root CA`（根 CA 1024 位 EC，SHA384withECDSA）。

## 5. 这套签名能装到哪

| 目标 | 能否安装 | 说明 |
|---|---|---|
| OpenHarmony 开发板 / OpenHarmony 模拟器 | ✅ | 设备信任 OpenHarmony 根 CA |
| 华为商用鸿蒙手机（HarmonyOS NEXT / 6 / 7） | ❌ | 设备信任的是华为根 CA，会报签名校验失败 |
| 华为鸿蒙模拟器（DevEco 自带） | ❌ | 同上，模拟器用华为调试证书 |

**要装到华为手机，必须走 AGC 自动签名**（一次配置，之后一直可用）：

1. DevEco 里 `File > Project Structure > Signing Configs`
2. 勾选 `Automatically generate signature`
3. 登录华为开发者账号（需实名；没有就先去 developer.huawei.com 注册）
4. 点 `OK`，IDE 会自动申请调试证书和 profile，写回 `build-profile.json5`（密文形式）

之后再 `Build > Build Hap(s)` 出来的包就是华为设备认的。这一步涉及账号密码与可能的二次验证，必须你本人操作；配好之后命令行 `hvigorw assembleHap` 也会自动带上签名。

## 6. 目录结构

```
melune-harmony/
├── AppScope/
│   ├── app.json5                      # bundleName: com.melune.harmony
│   └── resources/base/media/app_icon.png
├── entry/src/main/
│   ├── ets/
│   │   ├── entryability/EntryAbility.ets        # 入口，预置深色底防白闪
│   │   ├── entrybackupability/
│   │   ├── pages/Index.ets                      # 全屏 ArkWeb + javaScriptProxy 注册
│   │   └── bridge/
│   │       ├── MeluneBridge.ets                 # Web 侧唯一入口 invoke(json)
│   │       ├── BridgeDispatcher.ets             # 插件路由 + 异步回写
│   │       ├── BridgeTypes.ets                  # 数据契约
│   │       ├── KvStore.ets                      # preferences 封装
│   │       ├── EchoSystemHandler.ets            # 系统能力
│   │       ├── EchoHttpHandler.ets              # 原生 HTTP
│   │       └── EchoPlayerHandler.ets            # AVPlayer 播放
│   ├── resources/base/                          # 字符串/颜色/图标/页面配置
│   └── resources/rawfile/web/                   # ← Web 产物（319 文件）
├── harmony-web/
│   ├── capacitor-core-shim.ts                   # @capacitor/core 的鸿蒙替身
│   └── vite.config.harmony.ts                   # 相对路径 + 别名替换
├── scripts/
│   ├── build-web.ps1                            # 重建 Web 产物并同步进 rawfile
│   └── sign-hap.ps1                             # 编译可选的签名 + 校验 + 归档
├── signature/                                   # 签名材料（脚本生成）
├── out/                                         # 最终 HAP
└── docs/移植评估.md
```

## 7. 桥接协议

Web 侧调用 `EchoSystem.kvGet({key})` 后的完整链路：

```
1. Web    shim 的 Proxy 捕获方法名
2. Web    window.meluneBridge.invoke('{"id":"c1","plugin":"EchoSystem","method":"kvGet","options":{...}}')
3. 原生    javaScriptProxy 同步进入 MeluneBridge.invoke
4. 原生    BridgeDispatcher 立即返回 {"ok":true}，同时把 Promise 派发给 EchoSystemHandler
5. 原生    preferences 异步读完，runJavaScript 执行 window.__meluneResolve("c1", true, '{"value":"..."}')
6. Web    shim 按 id 找回 Promise 并 resolve
```

事件（如 `EchoPlayer` 的 `timeUpdate`）走 `window.__meluneEmit(plugin, event, payload)`。

**为什么是两段式**：ArkWeb 的 `javaScriptProxy` 只支持同步返回，而 `preferences`/`http`/`AVPlayer` 都是异步的。

## 8. 已实现的方法

| 插件 | 已实现 |
|---|---|
| `EchoSystem` | `kvGet` `kvSet` `kvDelete` `kvKeys`、`getInsets`、`setStatusBarStyle`、`setKeepScreenOn`、`haptic`、`setHapticsEnabled`、`exitApp`、`moveToBackground`、`checkNotificationPermission`、`requestNotificationPermission`、缓存统计、`getLaunchFlags` |
| `EchoHttp` | `request`（GET/POST/PUT/DELETE/HEAD/OPTIONS、header、base64 请求体、arraybuffer 响应转 base64）、`cancel` |
| `EchoPlayer` | `load` `play` `pause` `stop` `seek` `setVolume` `setSpeed` `getState` + `stateChange`/`timeUpdate`/`playbackError` 事件 |
| `EchoWebAuth` | 未实现 |

未实现的方法统一返回 `{}`，保证前端 `await` 不会挂死。

## 9. 已知问题

1. **两条 ArkTS 弃用告警**（不影响出包）：`EchoSystemHandler.ets` 用 `px2vp`（建议改为 `display.getDefaultDisplaySync().densityPixels` 换算）、`Index.ets` 用 `getContext`（建议改为 `this.getUIContext().getHostContext()`）。
2. **`EchoPlayer` 的事件字段名需真机核对**——按 `src/native/echoPlayer.ts` 接口推断，对不上会导致进度条不动。
3. **后台播放缺失**：`AVPlayer` 单独使用切后台会停，需接 `AVSession` + `ContinuousTask`。
4. **本地音乐扫描未接**：`pickLocalAudioFiles`/`scanLocalAudio` 返回空集合，需接 `PhotoAccessHelper`。
5. **安全区数值需真机校准**：`getInsets` 目前用 `px2vp` 换算。

## 10. 安装到设备

```powershell
# 用 DevEco 自带 hdc（本机 D:\Program Files (x86)\HapKit\resources\toolchains\hdc.exe）
hdc list targets
hdc install "out\melune-2.8.7-signed.hap"
hdc shell aa start -a EntryAbility -b com.melune.harmony
```

当前 `hdc list targets` 返回空，说明没有设备连接。若要在华为真机上跑，先完成第 5 节的 AGC 签名。

## 11. 许可

上游为 GPL-3.0，本移植工程沿用 GPL-3.0。分发修改版需同样开源。

---

## 12. 华为商用机签名（2026-12-25 本机实操）

DevEco Studio 26.0.1 的"自动生成签名文件"不再写 `build-profile.json5` 的 `signingConfigs`，而是写到工程根目录的 `.sign/sign-config.json5`：

- `type: HarmonyOS`
- `keyAlias: debugKey`，算法 `SHA256withECDSA`
- 材料目录 `C:\Users\nx572\.ohos\config\default_melune-harmony_*.{p12,csr,cer,p7b}`
- 密码字段是 DevEco 本机加密串（32 位以上），只能由 hvigor 解密，不要手改

命令行编译时必须提供 JDK，否则 `PackageHap` 报 `spawn java ENOENT`：

```powershell
$env:DEVECO_SDK_HOME='D:\Program Files\Huawei\DevEco Studio\sdk'
$env:JAVA_HOME='D:\Program Files\Huawei\DevEco Studio\jbr'
$env:PATH="$env:JAVA_HOME\bin;$env:PATH"
node 'D:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js' assembleHap --mode module -p product=default -p module=entry@default --no-daemon
```

产物：`entry\build\default\outputs\default\entry-default-signed.hap`（4.50 MB），已归档为 `out\melune-2.8.7-huawei-debug.hap`。

校验结果：

| 项 | 值 |
|---|---|
| verify-app | Verify success，Digest verify true (SHA-256) |
| 证书链根 | `CN=Huawei CBG Root CA G2, OU=Huawei CBG, O=Huawei, C=CN` |
| profile 类型 | `debug`（development-certificate） |
| bundle-name | `com.melune.harmony` |
| developer-id | 260086000021329878 |
| device-ids | 空 |
| 有效期 | 约一年 |

**关键限制**：debug profile 只允许白名单设备安装，当前 `device-ids` 为空（签名时没有手机连接）。要装真机：

1. 手机开"开发者模式 + USB 调试"，用数据线连电脑，手机上点"允许调试"。
2. DevEco 识别到设备后，重新执行自动签名（Project Structure → 签名配置 → 确定，或直接点运行），DevEco 会把该机 UDID 注册进 profile 并重新生成 `.p7b`。
3. 再跑一次 `assembleHap`，用 `hdc install -r out\melune-2.8.7-huawei-debug.hap` 安装。

若要给任意华为手机安装（不受 UDID 限制），需要走 AGC 申请**发布证书 + 发布 Profile**，或在 AppGallery Connect 配置内部测试/公开测试分发。

---

## 13. 真机首启闪退 / 白屏的两个根因与修复（2026-12-25 实测）

### 13.1 点开就闪退 —— setWindowBackgroundColor 抛未捕获异常

日志（hilog）：

```
E C03F00/ArkCompiler: Error: This window state is abnormal.[window][setWindowBackgroundColor]
E C03F00/ArkCompiler:     at onWindowStageCreate entry (entry/src/main/ets/entryability/EntryAbility.ets:23:16)
E C01317/AppKit: com.melune.harmony is about to exit due to RuntimeError
E C01317/AppKit: Error code:1300002
```

原因：`onWindowStageCreate` 阶段主窗口还没进入可用状态，`setWindowBackgroundColor` 抛 1300002；
生命周期回调里未捕获的 JS 异常会直接把进程干掉（ExitReason: Js Error），表现就是闪退。

修复：`EntryAbility.onWindowStageCreate` 里包 try/catch，失败只记 warn，不影响 `loadContent`。

### 13.2 不闪退了但白屏 —— resource:// 源被 CORS 拦掉

日志：

```
A01194/ARKWEB-CONSOLE: [CONSOLE:1] "Access to script at 'resource://rawfile/web/assets/index-*.js'
 from origin 'null' has been blocked by CORS policy: Cross origin requests are only supported
 for protocol schemes: arkweb, arkweb-extension, chrome, chrome-extension, chrome-untrusted, data, http, https."
```

原因：`Web({ src: $rawfile('web/index.html') })` 跑在 `resource://rawfile/` 下，origin 为 `null`；
Vite 产物用的是 `<script type="module">` 和 `<link rel=stylesheet>`，这两类子资源走 CORS 检查，
`resource://` 不在允许的 scheme 白名单里，于是 JS 和 CSS 全部没加载 → 白屏。

修复：给页面一个虚拟 https 源 `https://melune.local/`，用 `onInterceptRequest` 拦截该源的所有请求，
用 `resourceManager.getRawFileContentSync` 从 `resources/rawfile/web/` 就地读出并返回，
按扩展名补 `Content-Type` 与 `Access-Control-Allow-Origin: *`。非 `melune.local` 的请求
（在线封面、音频直链等）返回 null 交给 ArkWeb 正常联网。

要点：

- `onInterceptRequest` 返回 null 表示"不拦截，继续走网络"，这个在 ArkTS 里可以直接 `return null`。
- `WebResourceResponse.setResponseData` 支持 `string | number | Resource | ArrayBuffer`，
  这里用新建 `ArrayBuffer` 承载 `Uint8Array`，避免 `Uint8Array.buffer` 的类型转换限制。
- 首屏兜底底色依然保留，但改成有异常兜底的 try/catch。

验证：`hdc install -r` 后 `aa start`，进程稳定存活，页面正常渲染出「个人中心 / 档案统计」界面，
无 JS_ERROR，无 is about to exit。截图见 `docs/真机首屏-20261225.jpeg`，产物见 `out/melune-2.8.7-r2.hap`。

---

## 14. "软件没有网络连接"的根因与修复（2026-12-25 实测）

症状：界面能打开，但所有在线数据加载不出来，日志里持续刷：

```
D nweb_handler_delegate.cc:5203 native proxy object not found, name:meluneBridge
```

（一次会话内 327 次）

原因：`javaScriptProxy` 注入的原生对象与页面里的 `window.meluneBridge` 生命周期不同步，
真机上页面拿到了 JS 对象，但原生侧查不到对应注册项，`invoke()` 永远不返回，
Web 侧的 `nativeHttpRequest` 全部悬挂，表现就是"没网"。

修复：主传输通道改成**同源 fetch + onInterceptRequest 就地受理**，彻底不依赖 `javaScriptProxy`。

- Web 侧（`harmony-web/capacitor-core-shim.ts`）：
  `invoke()` → `fetch('/__melune/bridge?p=<encodeURIComponent(payload)>')`，
  原生同步返回 ack，异步结果仍由 `window.__meluneResolve` 回写。
- 超大 payload（> 6000 字符，如批量请求体）：切成 3000 字符一片，
  按 `/__melune/chunk?id=&i=&n=&d=` 顺序发送，原生按 `id#序号` 暂存，齐了拼回原文再受理。
- 原生侧（`pages/Index.ets`）：`onInterceptRequest` 里加两个分支
  `__melune/bridge` 与 `__melune/chunk`，其余 `https://melune.local/` 请求读 rawfile，
  非本地域请求 `return null` 交回 ArkWeb 联网。
- 同时删除了 `Web` 上的 `.javaScriptProxy(...)` 属性，避免再引入同类竞态。

实测结果（18:01–18:03 一次会话）：

| 指标 | 数值 |
|---|---|
| EchoHttp 请求 | 34 |
| HTTP 200 | 34 |
| 失败 | 0 |
| `native proxy object not found` | 0 |
| 首页数据 | 每日精选 30 首、排行榜 TOP500、新歌速递、封面全部来自酷狗 CDN |
| 播放 | 点击后 `JsCreateAVPlayer`、`CreatePlaybackInfo uid=20020638`，`/v5/url` 取流成功 |

仍未实现（会刷 `unhandled method` 警告，不影响主流程）：`getLanHostInfo`、`getDiscoveredLanPeers`
等局域网互传相关方法。

---

## 15. 点击播放不出声 / 进度条不动（2026-12-25 修复）

真机上点播放后没有任何声音，进度条停在 0，但界面状态切成了"暂停"图标（前端以为在播）。

### 症状与证据

日志里 `EchoPlayer.load` 明明被调用了：

```
EchoPlayer: load seq=1 auto=true start=0 url=http://fs.youthandroid2.kugou.com/.../....flac
EchoPlayer: AVPlayer created
BridgeDispatcher: EchoPlayer.load failed: The current state is idle.
                  Prepare operation only supports stopped/initialized.
EchoPlayer: state -> initialized reason=1 seq=1     <-- 之后再无任何状态变化
```

### 根因（两个，叠加）

1. **`player.url = url` 的状态迁移是异步的。** 赋值后要等下一个事件循环才从 `idle` 迁到
   `initialized`，而 `prepare()` 只允许在 `initialized`/`stopped` 状态调用。原实现紧跟赋值后
   立刻 `await player.prepare()`，被系统直接拒绝（`The current state is idle`），
   异常被 Bridge 捕获后返回给前端，播放器就永远停在 `initialized`：
   既不出声，也没有 `timeUpdate` 事件，前端进度条自然不动。
2. **事件名不匹配。** 原生发 `playbackError`，Web 侧 `addListener` 监听的是 `playerError`，
   错误被静默丢弃，界面上看不到任何提示。`stateChange` 还缺 `isBuffering`/`ended` 字段，
   播完不会自动切下一首。

另外 `crossfadeToTrack` 落到 default 分支返回 `{}`，当前端走淡入淡出切歌时同样不会有声音。

### 修复

- `load()`：赋值 url 后先 `waitForState(player,'initialized',4000)`（30ms 轮询），
  确认到 `initialized` 再 `await player.prepare()`，随后 `waitForState(player,'prepared',3000)`；
  未到 `initialized` 直接抛错，让前端能感知失败。
- 事件名改为 `playerError`；`stateChange` 补 `isBuffering`、`ended`、`currentTimeMs`、`durationMs`。
- `crossfadeToTrack` 与 `load` 同路处理；`fadeOutAndPause` 等同 `pause`。
- 新增 `durationUpdate` 监听（时长以系统回报为准），`completed` 时置 `ended=true`。
- 补 `getPlaybackDiagnostics` / `getSleepTimerState` / `listLocalSpatialEffects` 的合法返回值，
  避免前端读嵌套字段时抛错。

### 真机验证（18:52 一轮，设备 5NC0225B10005856）

| 检查项 | 结果 |
|---|---|
| 桥接是否生效 | `EchoSystem`/`EchoHttp`/`EchoPlayer` 三个插件均被真实调用（`dispatch` 日志逐条可见） |
| 取流 | `gateway.kugou.com/v5/url?quality=flac` → 200，返回 CDN flac 地址 |
| 播放器状态 | `prepared seq=1 duration=237352` → `state -> playing` |
| 进度 | 播放页 0:25 → 0:33（间隔 7 秒），进度条与歌词同步前进 |
| 音质标识 | 界面显示"无损 FLAC" |

仍未接通（不影响听歌）：EQ/空间音效/人声消除等 DSP 链路、无缝预取 `prepareNext`、
睡眠定时、逐字歌词、后台播放（需 AVSession + ContinuousTask）。

---

## 16. 播放界面上下白边 → 边到边沉浸式（2026-12-25）

症状：首页与播放页的顶部状态栏区域、底部手势条区域各有一条白色横带，
页面内容被夹在中间，播放页的深色渐变无法延伸到屏幕边缘。

### 根因

1. 窗口默认不是全屏布局，`ArkWeb` 只占安全区，系统栏区域由系统按默认白色绘制。
2. 更关键的是：`onWindowStageCreate` 里那段窗口配置被一个异常整体跳过了。
   日志可见 `setWindowBackgroundColor skipped: 1300002 This window state is abnormal`——
   主窗口在该阶段尚未就绪，异常抛在同一个 `try` 块内，导致后面的
   `setWindowLayoutFullScreen` 与 `setWindowSystemBarProperties` 一行都没执行。

### 修复

- `EntryAbility`：把窗口配置从 `onWindowStageCreate` 移到 `loadContent` 回调里（此时窗口已就绪），
  并抽出 `applyImmersive()`，每项调用各自 try/catch，互不牵连；
  首帧后再延迟 600ms 补一次，防止部分机型首帧后重置系统栏。
  - `setWindowLayoutFullScreen(true)`
  - `setWindowSystemBarProperties({ statusBarColor:'#00000000', navigationBarColor:'#00000000',
    statusBarContentColor:'#FFFFFF', navigationBarContentColor:'#FFFFFF' })`
- `Index.ets`：`Stack` 与 `Web` 都加 `expandSafeArea([SafeAreaType.SYSTEM], [TOP, BOTTOM])`，
  让 ArkWeb 真正绘制到系统栏下方。
- 安全区由前端自己处理：`EchoSystem.getInsets` 返回真实状态栏/手势条像素，
  前端写入 `--safe-top` / `--safe-bottom`，内容不会被状态栏压住。
- `NowPlayingSheet.vue`：播放页打开时 `<html>` 会加 `np-dark-backdrop`，
  这里同时调用 `echoSystem.setStatusBarStyle(false)` 把状态栏图标切成白色，
  关闭时按当前主题恢复 —— 否则深色播放页上会是黑图标，几乎看不见。

### 真机验证

| 位置 | 修复前 | 修复后 |
|---|---|---|
| 播放页顶部 | 白色横带 + 黑图标 | 深色渐变直达屏幕顶部，图标白色 |
| 播放页底部 | 白色横带 | 渐变延伸到手势条下方，前排按钮不被遮挡 |
| 首页 | 上下白边 | 内容铺满整屏，状态栏/手势条浮在页面上 |
| 播放 | 正常 | `state -> playing`，0:08 → 0:13 正常推进，无损 FLAC |

注意：这套改动需要 Web 与原生同时重建（前端改了 `NowPlayingSheet.vue`），
只重编 HAP 不重灌 `rawfile/web` 不会生效。

---

## 17. UI 全面改造为 HarmonyOS 7.0 沉浸光感（Immersive Light Sense）

### 技术前提

官方沉浸光感（`uiMaterial.ImmersiveMaterial` / HDS `systemMaterialEffect`）是 **ArkUI 组件级材质**，
只对 ArkUI 原生控件生效。本工程 95% 的界面跑在 ArkWeb 里的 Vue 页面中，原生材质作用不到 Web 内容，
因此在 **Web 层按同一套光学模型用 CSS 复刻**，原生层只负责窗口级沉浸（第 16 节已完成）。

官方定义的四个特征，逐一落到了具体实现：

| 官方特征 | 本工程实现 |
|---|---|
| 通透材质（毛玻璃） | `backdrop-filter: blur() saturate() brightness()` 三层厚度档位 ULTRA_THIN/THIN/REGULAR/THICK |
| 折射 + 镜面高光 | 四边 inset 高光（`--hos-rim`）+ 顶部 1px 亮边 + 外发光阴影 |
| 按压弹性反馈 | `transform: scale(0.964)` + `cubic-bezier(0.2,1.28,0.34,1)` 回弹曲线 |
| 材质流光 | 沿表面扫动的斜向高光（`--hos-sheen` + `background-position` 动画，11s 循环） |
| 按压点光源 | 复用既有 `.lg-spotlight-surface` 的径向光斑，换成 HOS 高光曲线 |
| 空间化底色 | 全屏固定光场（三处径向光晕，34s 极慢漂移） |

### 落地文件

- 新增 `src/styles/harmony-immersive.css`（约 380 行），在 `src/main.ts` 第 7 行后 import，
  排在 `apple-music.css` / `apple-native-glass.css` 之后，保证覆盖顺序正确。
- `harmony-web/capacitor-core-shim.ts`：模块加载时给 `<html>` 加 `hos-immersive` 类
  （UA 命中 HarmonyOS 时再加 `is-harmony`），样式层据此启用整套材质。
- 同一份 CSS 备份在 `harmony-web/harmony-immersive.css`，与 shim 一样随构建同步。

### 关键改动点与踩坑

1. **光场被页面底色盖住**：各页根容器都用 `bg-[var(--bg-canvas)]` 铺满整屏，
   光场滤镜再漂亮也透不出来。处理：把该属性选择器命中的容器 `background-color: transparent`，
   同时 `#app` 置透明、`body::before` 承载光场、`#app` 抬到 `z-index:1`。
2. **白玻璃叠白底 = 看不见**：`backdrop-filter` 只折射身后内容，白底上必然是白的。
   所以先把画布改成冷调（`--bg-canvas: #eaeffa`）并加彩色光晕，玻璃才有东西可折射。
3. **底栏/胶囊在浅色页面上"糊掉"**：给 `.lg-tabbar` 单独提到 70% 不透明度，
   并补 `0 0 0 0.5px rgba(15,23,42,.07)` 的极细外圈，保证图标文字边界清晰。
4. **卡片透光但不加模糊**：`--bg-card` / `--rank-card-bg` 改为 74%~80% 半透明白，
   279 处 `bg-[var(--bg-card)]` 全部继承，但**没有**给每个卡片加 `backdrop-filter`，
   避免 ArkWeb 上大量模糊层拖慢滚动。
5. **面板类改成薄玻璃**：`.lg-sheet-panel`（30 处）从纯色改为 REGULAR 档材质（blur 32px），
   底层内容隐约透出；播放页 `NowPlayingSheet` 未使用该类，深色沉浸效果不受影响。
6. **尊重系统减弱动效**：`prefers-reduced-motion: reduce` 下关闭漂移、流光与按压形变。

### 真机验证（华为真机 1080×2444 / HarmonyOS 7.0 / API 26）

| 界面 | 结果 |
|---|---|
| 首页 | 冷调光场铺满整屏，卡片半透出底色，迷你播放器与胶囊导航为玻璃材质带镜面亮边 |
| 榜单页 | 光场随页面延续，主色调随歌曲调色板（深红）自动映到按钮与高亮 |
| 歌曲操作弹层 | 面板为薄玻璃，底层封面隐约透出，文字与控件可读 |
| 播放页 | 未受影响（该类页面自带流体背景，无 `lg-*` 依赖） |

未在真机验证：深色主题下的光感参数（token 已按 `html.hos-immersive.dark` 写全，但未逐屏截图比对）。

## 18. 应用图标（分层图标）

- 规范来源：图标资源必须**分层**、**1024×1024**、正方形、PNG，背景层不含透明像素、不自带圆角，
  系统自动生成遮罩。
- 素材：`image_gen` 生成发光音符前景（透明底）+ 程序化生成满版渐变背景（GDI+，
  避免 AI 出图自带圆角与透明角）。
- 生成脚本 `scripts/make-icon.ps1`：自动裁掉前景透明边距、按 66% 占比居中、合成 216px 单层兜底图，
  同时写入两个 media 目录（AppScope 与 entry）。
- 资源清单：`foreground.png`(1024) / `background.png`(1024) / `layered_image.json` /
  `app_icon.png`(216，兜底) / `startIcon.png`(216，启动页)。
- 配置：`AppScope/app.json5` 与 `entry/src/main/module.json5` 的 `icon` 均指向 `$media:layered_image`。
- 真机验证：桌面图标显示为深靛紫渐层 + 白色发光音符，系统圆角遮罩正常，无白边。

## 19. 玻璃材质 v2 + 跟随系统深浅色（2026-12-25 晚）

### 为什么要重做（v1 的真机问题）

用户用系统暗色截图反馈，v1 在深色下有三个硬伤：

| 现象 | 成因 |
|---|---|
| 底栏、迷你播放器有一圈**整圈白色描边**，像贴了白框 | v1 用四边 inset 高光当描边（`--hos-rim`），深色背景上四面白光全部可见 |
| 玻璃填充"奶白/暗块"，身后封面折射不出来 | 填充层不透明度过高（白 66%~80%），把折射层压掉了 |
| 选中态是一整块白，把外框撑破 | `lg-active-pill` 直接用 0.66 白色，深色下对比失控 |

### v2 的光学模型（四层）

1. **折射层**：`backdrop-filter: blur(56px) saturate(1.9~2) brightness(1.08~1.12)`
2. **染色层**：`--hos-fill` / `--hos-fill-strong`，上亮下沉的线性渐变（深色为冷灰烟灰 `rgba(74,84,114,.46) → rgba(11,13,20,.42)`）
3. **抛光层**：`border-color: transparent`，只保留**顶部**镜面亮边 `inset 0 1.5px 0`、底部反光 `inset 0 -1px 0`、内侧柔光
4. **投影层**：大范围柔和外阴影，深色 `0 24px 54px rgba(0,0,0,.56)`

配套：选中态改成薄高光块（深色 `rgba(255,255,255,.14)`）；暗色光场三处光晕提到 `.30/.22/.16`，
让纯黑画布上有可折射的环境光。

### 必须用 `!important` 的画布

`settings.ts` 的 `applyThemeClass()` 会往 `<html>` **内联**写 `backgroundColor = '#000000' / '#ffffff'`，
内联样式优先级高于样式表，v1 的 `--hos-canvas` 因此从未生效（这也是 v1 暗色偏"死黑"的另一半原因）。
v2 改为 `html.hos-immersive { background-color: var(--hos-canvas) !important }`。

### 跟随系统暗色

原前端逻辑：`isDark = appearance 强制值 → nativeSystemDarkOverride → matchMedia`。
但原生侧**没有** `getSystemAppearance` 实现，也不发 `systemAppearanceChange`，
所以只有冷启动时 ArkWeb 自己算的 `prefers-color-scheme` 生效，系统切主题后应用不跟随。

补齐链路（4 处）：

| 层 | 文件 | 改动 |
|---|---|---|
| 查询 | `entry/.../bridge/EchoSystemHandler.ets` | 新增 `case 'getSystemAppearance'` + `getSystemAppearance()`，读 `ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK` |
| 推送 | `entry/.../bridge/MeluneBridge.ets` | 新增 `notifyAppearance(isDark)` → `dispatcher.emit('EchoSystem','systemAppearanceChange', ...)` |
| 监听系统 | `entry/.../entryability/EntryAbility.ets` | 新增 `onConfigurationUpdate(newConfig)` → `context.eventHub.emit('melune.appearance', isDark)` |
| 转发 Web | `entry/.../pages/Index.ets` | `aboutToAppear` 订阅 `melune.appearance` → `bridge.notifyAppearance`；`aboutToDisappear` 解绑 |

事件终点是 shim 的 `listeners['EchoSystem:systemAppearanceChange']`，即 `settings.ts` 里
`onSystemAppearanceChange` 注册的回调（`Capacitor.getPlatform()==='android'` 分支会走到）。

### 真机验证

| 场景 | 方式 | 结果 |
|---|---|---|
| 系统浅色 | 直接启动 | 冷调光场 + 半透卡片 + 玻璃底栏，无白框（`docs/光感v2-浅色-首页-20261225.jpeg`） |
| 系统深色 | 临时把 `isDark` 强制 `true` 单独出包验证（验证后已还原源码） | 整圈白框消失，底栏/迷你播放器呈冷灰通透玻璃 + 顶部镜面高光，封面冷色透上来，选中态为薄灰高光（`docs/光感v2-暗色-首页-20261225.jpeg`） |

未验证：系统设置里手动切换深浅色时的**热切换**（`onConfigurationUpdate → eventHub → Web`）——
设备当前无法用 hdc 改 colorMode，该链路只做了代码级确认。

## 20. 侧滑返回改为"返回上一步" + 修复弥音接力（2026-12-25 深夜）

### 20.1 侧滑返回直接掉回桌面

**根因**：工程里只有 `@Entry` 页面，Ability 没有覆写 `onBackPress`，系统对返回手势走默认行为——
销毁 Ability，于是任何二级页面侧滑都直接回桌面。
更可惜的是**前端本来就实现了完整的分层返回**（`App.vue:942` 里 `echoSystem.onHardwareBack(...)`：
关导入审阅 → 关插件详情 → `ui.closeTopOverlay()` → `ui.dispatchShellBack()` → `router.back()` →
栈底才 `moveToBackground()`），它监听的是 `EchoSystem.hardwareBack` 事件，
而原生**从来没有发过这个事件**，所以那段逻辑等于死代码。

**修法**（3 行级改动，不搬逻辑）：

| 层 | 文件 | 改动 |
|---|---|---|
| 页面拦截 | `pages/Index.ets` | 新增 `onBackPress(): boolean`：页面就绪时 `bridge.notifyHardwareBack()` 并 `return true` 消费事件；未就绪则 `return false` 交系统默认 |
| 桥接推送 | `bridge/MeluneBridge.ets` | 新增 `notifyHardwareBack()` → `dispatcher.emit('EchoSystem','hardwareBack','{}')` |
| 终端处理 | 前端 `App.vue`（既有） | 关闭弹层 / 退回路由 / 栈底 `moveToBackground` |

关键点：原生**不要**自己 `terminateSelf()`，否则等于换了个方式掉桌面。

**真机验证（华为真机，pid 全程 34106 未重启）**：

| 场景 | 操作 | 结果 |
|---|---|---|
| 播放页 | 返回 | 回到主页，进程存活 |
| 接力弹层 | 返回 | 关闭弹层，停留主页 |
| 主页（栈底） | 返回 | 走 `EchoSystem.moveToBackground`，应用移入后台（日志可见 `dispatch EchoSystem.moveToBackground`），非进程销毁 |

### 20.2 弥音接力不可用

**根因**：接力在手机侧依赖四个原生能力，而 `EchoSystemHandler` 全都没实现，
落到 `default` 分支返回 `'{}'`：

| 方法 | 原状态 | 后果 |
|---|---|---|
| `startLanDiscovery` | 返回 `{}` | 没监听 UDP，永远发现不了电脑 |
| `getDiscoveredLanPeers` | 返回 `{}` | 前端 `res.peers` 为 undefined → `.filter` 抛错，列表空白 |
| `lanHttpRequest` | 返回 `{}` | `res.status` undefined → 配对/状态轮询全失败 |
| `scanQrCode` | 未实现 | 扫码配对点了没反应 |

之所以必须在原生做：WebView 里没有 UDP API，跨源明文 `http://192.168.x.x` 也会被拦。

**修法**：新增 `entry/src/main/ets/bridge/LanConnectService.ets`（约 300 行），协议与 PC 端
`src-tauri/src/connect.rs` 对齐：

1. **发现**：`@kit.NetworkKit` 的 UDP 绑定 `0.0.0.0:43827`（PC 每 2.5s 往 `255.255.255.255:43827`
   广播一次 JSON beacon），解析 `{app:'melune', deviceId, deviceName, platform, port, accountFp, hostIp}`，
   按 `deviceId` 存表、15s TTL 过期；beacon 没带 `hostIp` 时回落到报文源地址。
2. **局域网 HTTP**：`@ohos.net.http` 发 GET/POST/PUT/DELETE，只放行私网地址
   （10/8、172.16/12、192.168/16、127/8、169.254/16），公网 URL 一律拒绝，
   避免被当成任意代理；返回 `{status, body, headers}` 与 Android 端 socket 实现同形。
3. **网络类型**：`connection.getDefaultNetSync()` + `getNetCapabilitiesSync()`，判断 wifi/cellular/ethernet。
4. **扫码配对**：`@kit.ScanKit` 的 `scanBarcode.startScanForResult`（系统扫码 UI，支持相册选图）。
5. **主机侧兜底**：手机不做接力主机，`startLanHost/stopLanHost/getLanHostInfo/...` 统一返回
   `{running:false, port:0, peers:[], connectedClients:[]}`，避免前端 `await` 到 undefined 再炸。

**真机验证**：手机上真的收到了同网段另一台 Melune 设备的广播
（`peer beacon PMA120 · 弥音手机 @ 192.168.110.242:43828`），迷你播放器浮现接力绿点；
点开后弹层直接显示「已连 PMA120 · 弥音手机」，并拉到对方的实时状态：
正在播放《风吹过八千里》/ 苏星婕、进度 2:31 / 3:48、音量 44%、手机待播队列 30 首。
这同时证明 UDP 发现、`/api/v1/status` 的 HTTP GET 与既有 token 复用链路都已打通。

未验证：推送/拉回等**写操作**（会真的控制到另一台设备，没有远程触发）、
扫码配对的系统扫码 UI（未实拍）、跨网/公网中继场景。

## 21. 手机端作为「被控端主机」：配对码真正可用（2026-12-25 收尾）

> 第 20 节里"手机不做接力主机、host 方法一律返回 `running:false`"的做法**已被本节替换**。

### 症状
弥音接力面板里「配对码：`--- · ---`」永远空白。原因：面板的 `localHostPinFormatted`
读的是 `connect.hostInfo.pin`，而 `hostInfo` 来自 `echoSystem.startLanHost()` 的返回值；
ArkTS 侧当时把 host 系列方法统一兜底成 `{running:false, port:0, peers:[], connectedClients:[]}`，
**没有 pin 字段**，所以格式化后就是三条横杠。

### 实现（`entry/src/main/ets/bridge/LanHostServer.ets`，新增）
鸿蒙没有内置 HTTP server，用 `@ohos.net.socket` 的 `TCPSocketServer` 手写最小 HTTP/1.1：

| 项 | 做法 |
| --- | --- |
| 监听 | `TCPSocketServer.listen({address:'0.0.0.0', port:43828, family:1})`，与 PC / Android 端口一致 |
| 收包 | 每连接 `on('message')` 累积 → `util.TextDecoder.decodeWithStream` 流式解码（避免中文断字）→ 按 `\r\n\r\n` 切头、按 `Content-Length` 等体 |
| 响应 | 手拼状态行 + `Content-Type/Content-Length/CORS`，`send()` 后关连接（单请求单响应） |
| 发现 | 每 2.5s 往 `255.255.255.255:43827` 广播 beacon（`app/deviceId/deviceName/platform/port/accountFp/hostIp`） |
| 本机 IP | `connection.getDefaultNetSync()` + `getConnectionPropertiesSync()` 取第一个非回环 IPv4 |
| 配对码 | 6 位数字随机 PIN，`rotateLanHostPin` 重新生成 |
| 鉴权 | `challenge` 发 nonce → `auth/pair` 用 PIN 换 token → 之后所有请求走 `Authorization: Bearer` |
| 免密 | `auth/auto`：账号指纹 `sha256("melune-fp-v1:"+secret)` 前 24 hex；proof = `HMAC-SHA256(secret, nonce:clientDeviceId)`，HMAC 用 `cryptoFramework.createMd('SHA256')` 按 ipad/opad 手拼 |
| deviceId | `preferences('melune_host')` 持久化（重启不变） |
| 事件 | 远端遥控/推歌/连接断开 → 回调 → `EchoSystem.connectHostEvent`，Web 侧 `bindAndroidConnectHost` 的 `onRemoteCommand` 等直接生效 |
| 路由 | `OPTIONS` 204、`GET /api/v1/challenge`、`POST /auth/auto|pair|disconnect`、`GET /status`、`POST /control`、`POST /handoff/push`、`GET /handoff/pull`、`POST /queue/insert-next`、`POST /sync/stats|plugins` |

`EchoSystemHandler` 的 host 分支全部改为托管到 `LanHostServer`（`start/stop/info/
setAccountSecret/setDeviceName/rotatePin/disconnectClient/setSnapshot/setLibraryCount`），
`attach()` 里装上 emitter 把事件推到 Web。Web 侧本来就会每隔几秒 `updateLanHostSnapshot`
推播放快照，所以 `/status` 返回的是**真实正在播的内容**。

### 真机验证（已实测）
1. 面板不再空白：`配对码：845 · 073`，副标题 `192.168.110.29:43828 · 可被手机/平板/电脑控制`（截图 `docs/配对码-被控端-20261225.jpeg`）。
2. `hdc fport tcp:43828 tcp:43828` 后从 PC 直连，逐条打真：
   - `GET /api/v1/challenge` → 200 `{nonce, deviceId:"hos-46d78f746f8bb058", deviceName:"弥音手机端", platform:"android-phone", accountFp:"3b8c2c5196bf55fbf3009741"}`
   - `POST /api/v1/auth/pair {pin:"845073"}` → 200 + 64 hex token
   - 无 token 打 `/status` → 401；`/status` 带 token → 200，`playback` 里是《入阵曲》/告五人犬青、`positionMs:19563`、`qualityLabel:"FLAC"`、`queueJson` 全量队列
   - `POST /control {command:"next"}` → 手机真的切歌（`入阵曲` → `太阳当空照 (童谣后朋克版)`），MediaService 日志同步出现 `SetSource/PrepareAsync/Play`，证明 **HTTP → Web 事件 → AVPlayer** 闭环
3. 面板「显示二维码」展开后是可用二维码（`docs/配对二维码-20261225.jpeg`），文案为"用另一台手机、平板或电脑扫描此二维码即可将本机设为被控端"。
4. 期间同网段真实的 PC 端 Melune（`陈云峰 · 弥音 PC`）被自动发现并连上，弹层显示对方音量 85%、待播队列 60 首 —— 客户端方向也仍然正常。

### 未验证 / 已知限制
- `POST /auth/auto` 的 HMAC 免密握手**没有端到端实测**（需要一个会算 HMAC 的真实客户端；PC 端在"同账号同 Wi-Fi"下更可能走 beacon + `/auth/auto`，本轮没抓到这条请求）。
- `handoff/push|pull`、`queue/insert-next`、`sync/stats|plugins` 只验证了"路由能收、事件能发"，没有第二个真实设备配合按键验证。
- 面板「刷新码」按钮本轮**没能用自动化点击命中**（`uitest uiInput click` 在该行反复落到相邻的"共享曲库"上），`rotateLanHostPin` → `LanHostServer.rotatePin()` 的代码路径已接好但未经真机点击确认。
- token 只存在内存，App 重启后需要重新配对（deviceId 会持久化）。

## 22. 返回/进入过渡重做（更平滑、不再"生硬"）（2026-12-25）

### 原来的问题（`src/styles/apple-music.css` 里的 ios-push / ios-pop）
1. 同时动 `transform` + **两层 opacity 交叉淡入**（enter 0.86、leave 0.86）。全屏玻璃两次合成，
   动画中段两层都半透明 → 观感是"发灰闪一下"，像跳帧。
2. 顶层投影 `-14px 0 40px rgba(0,0,0,.16)` 是挂在 `-active` 类上的，**t=0 直接出现**，收尾又突然消失，
   边缘会"啪"地多出一条阴影。
3. 逐帧还要重绘两层全屏 `backdrop-filter` 玻璃，容易掉帧，掉帧在视觉上就是"生硬"。
4. 页面根节点 `.page-layer` **没有 CSS**（背景透明，靠外层 `main` 的 `--bg-canvas` 透出来），
   两层同时位移时会互相透出内容（返回途中能看见下一层的标题、胶囊）。

### 改法（全部写在 `harmony-immersive.css`，用 `html.hos-immersive` 提高优先级覆盖原规则）
| 项 | 改动 |
| --- | --- |
| 动画属性 | 只动 `transform`，取消交叉淡入（`opacity: 1` 固定），两层都是不透明页面 |
| 曲线/时长 | `cubic-bezier(0.32, 0.72, 0, 1)`；进入 420ms、返回 400ms |
| 视差 | 推入：新页 100%→0，旧页 0→-30%；返回：当前页 0→100%，上一页 -30%→0 |
| 投影 | 降到 `rgba(0,0,0,.12)` + 1px 内侧高光，边缘更"实"但不抢眼 |
| 底色 | 过渡 active 阶段给动的层补 `background-color: var(--bg-canvas)`，杜绝互相透视 |
| 合成优化 | `will-change: transform`、`backface-visibility: hidden`、`contain: layout paint style` |
| 侧滑返回收尾 | `ios-instant` 从"90ms 硬切"改成上一页从 -12% 轻轻追上来的 260ms |
| 播放页收起 | `am-sheet` leave 300→380ms，统一减速曲线；enter 420ms |
| 弹层收起 | `lg-modal` 背景 320ms 淡出、面板 380ms 滑落，两者不再抢戏 |

### 真机验证
用 `uitest uiInput keyEvent Back` + 连续 `snapshot_display` 抓中间帧（间隔约 250ms）：
- 榜单详情 → 返回：中途帧里能看到两层各自完整、互不透出，`docs/过渡-返回中途帧-20261225.jpeg`；
- 落地帧回到主页，无白屏、无残留位移、无闪边；
- 播放页返回：落到主页正常（动画期间未抓到中间帧，仅确认结果正确）。

### r12 / r13：用户反馈"还是太快了" → 两次放慢

| 版本 | 曲线 | 进入 push | 返回 pop | 侧滑收尾 instant | tab | 播放页 enter/leave | 弹层 opacity/面板 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| r11 | `cubic-bezier(0.32, 0.72, 0, 1)` | 420ms | 400ms | 260ms | 260/380ms | 420/380ms | 320/380ms |
| r12 | 同上 | 560ms | 540ms | 360ms | 260/380ms | 520/480ms | 420/480ms |
| **r13（当前）** | **`cubic-bezier(0.36, 0.5, 0.1, 1)`** | **660ms** | **620ms** | **420ms** | **300/440ms** | **600/580ms** | **460/580ms** |

r13 除了拉长时长，还把曲线的起步段压低（y1 0.72 → 0.5）：同样看前 150ms，位移只走完约 15%（r12 约 35%），
所以主观上"起手更轻、后面慢慢落位"，而不是原来那种"一下就冲过去，然后拖尾"。

### 真机验证（r13）
`keyEvent Back` 后连拍 5 帧（每帧约 430ms，截图自身耗时决定了采样间隔）：
- 第 1 帧正好落在中段：主页已左移约 40%，TOP500 详情页从右侧推入，两层各自不透明、无互相透出（`docs/过渡-返回中途帧-r13-20261225.jpeg`）；
- 第 2 帧起已落地，位移归零，无白屏 / 无闪边 / 无残影；
- 产物内联 CSS 已确认落地为 `.66s` / `.62s` / `.42s` 与新曲线（`assets/index-*.css`）。

## 23. 迷你播放器 → 播放页「切入掉帧」修复（r14，2026-12-25）

### 先量化，别凭感觉改
在 rawfile 的 `index.html` 里注入了一个 2KB 的转场帧探针（`harmony-web/perf-probe.js`，
监听 `.np-overlay` 的 transform transition，采样 1.8s 的 rAF 间隔 + longtask，走 `console.log` → ArkTS `onConsole` → hilog）。
真机 120Hz 屏，健康帧间隔是 8.3ms，16.6ms=掉一帧，33ms=掉三帧。

冷启动 + **音乐播放中** 点迷你播放器，各测 3 次：

| 版本 | 情况 | >34ms 的帧数 | 最大帧间隔 |
| --- | --- | --- | --- |
| r13（原版） | 暂停状态 | 1-4 / 170 | 42-50ms |
| r13（原版） | **播放中** | **6-9 / 118** | **67-99ms** |
| r14 | 播放中 | **0-2 / 95** | 33-50ms |

也就是说：**暂停时其实还行，一放歌就炸** —— 因为原生播放器每约 100ms 推一次 `timeUpdate`，
currentTime/频谱写进 Pinia，播放页那棵巨型模板随之重渲染 + 重排；这些更新和"整屏 620ms 位移"撞在同一批帧里，
于是每隔 50-100ms 掉一次 50-99ms。这才是用户看到的"明显掉帧"。

### 四处改动
| 改动 | 文件 | 说明 |
| --- | --- | --- |
| 播放页永久提升合成层 + 绘制隔离 | `styles/harmony-immersive.css` | `.np-overlay { will-change: transform; backface-visibility: hidden; contain: layout paint style }`，避免动画中途才提升/被裁到层外 |
| 流体背景层提升 | 同上 | `.fluid-motion-stage` 加 `will-change: transform, opacity`。它每帧被 JS 写 transform（呼吸+视差），不提升的话整屏 4 个巨型渐变光斑每帧都要重栅格化 |
| 切入挂 60ms 起手延迟 | 同上 | 播放页首挂有一次 50-90ms 长任务（整页 DOM + 封面栅格化），延迟 60ms 让它在页面还在屏下时跑完，滑动起步就干净了 |
| 转场期更新闸门 | `harmony/anim-guard.ts`（新增）+ `stores/player.ts` + `FluidCoverBackground.vue` | 转场窗口内（`.np-overlay` 1000ms / `.page-layer` 760ms，**硬超时兜底**）跳过纯装饰性的逐帧更新：进度采样、频谱、歌词高亮、流体呼吸；落地后立刻恢复 |

闸门只丢"装饰性"更新，不碰播放状态：实测落地后进度条从 1:27 → 1:32 正常推进、歌词正常换行（`docs/播放中切入-r14-20261225.jpeg`）。

### 排除过的错方向（留档）
- 「转场期间把重材质降级、结束后恢复」：实测把分散的卡顿聚成落地瞬间一记 **249ms** 大卡（恢复时整层重栅格化），比原来更糟，已放弃，改为永久提升而非临时降级。
- 只加 `will-change`/`contain` 等容器级手段：暂停状态更顺，但播放中仍有 6-9 记 50-99ms —— 说明瓶颈在更新流，不在材质本身。

---

## 24. 收起时封面"一瞬变白"（r15）

**现象**：播放页按返回滑下去的过程中，封面会闪一下白。

**取证**：把 `.am-sheet-leave-active` 临时改成 `3000ms linear`（正常 580ms），用 `keyEvent Back` + 连续
`snapshot_display` 抓了 10 帧覆盖 0–2.4s 与 2.5s 之后（w1–w6 / e1–e4）。结论：封面本体、流体背景在
慢速下的每一帧都正常，**抓不到白帧** → 闪白持续时间远短于一帧快照间隔（本机 snapshot 单帧约 250–400ms），
不是"某一层真的变白"，而是某一瞬**有图层没赶上合成、露了底**。

**推断的两条露底路径**（都无法直接拍到，按"不给白留机会"处理）：

1. 切页瞬间 `applyThemeClass(false)` 会把 `document.documentElement.style.backgroundColor` 刷成主题底色，
   而 `.np-overlay` 自身没有背景（透明，靠内部 `FluidCoverBackground` 铺底），图层位移的某一帧一旦没合成完，
   露出的就是文档底色/白。
2. 封面 `<img>` 在切曲/重挂载的瞬间会退化成占位层（原样式 `bg-white/10`），暗色里看上去就是一片发白。

**改动（r15，4 行 CSS，零逻辑改动）**：

| 位置 | 改动 | 目的 |
| --- | --- | --- |
| `.np-overlay` | 加 `background-color:#08080c` | 任何内层缺失都露暗色，不会露白 |
| `.np-shared-artwork` / `.art-layer` | 加 `background-color:#101014`，压掉 `bg-white/10` 占位 | 图片空档期是暗底而不是白底 |
| `.np-glass-chip` | 永久去掉 `backdrop-filter`，改 `rgba(22,22,28,.55)` 实心玻璃 | 34px 小圆钮看不出差别，同时少一个逐帧重采样点 |
| `.am-sheet-leave-active` | 从取证的 3000ms 回滚到 **580ms / 520ms** 正式时长 | 恢复正常手感 |

真机自检：播放中开播放页 → 返回落地，主页与迷你播放器封面正常、无白帧；播放页玻璃 chip 观感无退化
（见 `docs\收起闪白-r15-播放页-20261225.jpeg`、`docs\收起闪白-r15-落地主页-20261225.jpeg`）。

---

## 25. 锁屏音乐控件 + 实况窗（r16）

### 25.1 锁屏 / 播控中心控件（AVSession，已真机验证）

AVPlayer 只负责出声，跟系统媒体面板默认毫无关系。新增 `ets/bridge/LockScreenSession.ets`：

| 时机 | 动作 |
| --- | --- |
| 首帧 load | `avSession.createAVSession(ctx,'melune_player','audio')` → `setLaunchAbility()` → **`activate()`** |
| 切歌 | `setAVMetadata({assetId,title,artist,album,duration,mediaImage:封面URL,previousAssetId,nextAssetId})` |
| 播放/暂停/拖动 | `setAVPlaybackState({state, speed, position:{elapsedTime,updateTime}, duration})`，进度按 1s 节流 |
| 当前歌词行 | 复用前端 `EchoPlayer.setLiveLyric(line)` 通道 → 写 `AVMetadata.singleLyricText` |
| 系统侧按钮 | `on('play'/'pause'/'stop'/'playNext'/'playPrevious'/'seek'/'fastForward'/'rewind')` → `emit('EchoPlayer','mediaCommand',{command,positionMs})` → 前端 `player store` 走原有切歌/播放逻辑 |

两个坑（都是真机踩出来的）：

1. **不调用 `activate()`**：播控卡片照样显示曲目和封面，但卡片上的按钮点了没反应——因为会话不是"前台会话"，指令不会回传到本进程。
2. **长时任务**：API 26 起旧写法 `startBackgroundRunning(context, BackgroundMode.AUDIO_PLAYBACK, wantAgent)` 直接报 `9800005 bgMode is invalid`；改成 `ContinuousTaskRequest`（`backgroundTaskModes` + `backgroundTaskSubmodes`）后本机仍报
   `9800005 The sequence of backgroundTaskModes does not match the backgroundTaskSubmodes`（子类型 5/4 都试过）。
   由于 AVSession 已 activate 且播放中，锁屏/熄屏播放本身正常（真机锁屏 2 分钟仍在走），该项按"best-effort"处理，失败只记日志不打断播放。

真机证据：`docs\锁屏媒体胶囊-r16-20261225.jpeg`（锁屏状态栏媒体胶囊）、`docs\锁屏播控大卡-r16-20261225.jpeg`（锁屏卡片：封面/歌名/歌手/进度/上一首-暂停-下一首）、
`docs\控制中心播控卡-r16-20261225.jpeg`、`docs\播控展开卡-r16-20261225.jpeg`、`docs\卡片点开进播放页-r16-20261225.jpeg`。
闭环验证：在控制中心点暂停 → hilog 出现 `MeluneSession: remote command pause` → `syncContinuousTask playing=false` → 卡片图标变 ▶、播放页停在 00:28。

### 25.2 实况窗（Live View Kit，代码就绪，被权益拦住）

新增 `ets/bridge/LiveActivity.ets`，`startLiveView` 数据已按"卡片 + 胶囊 + 服务按钮"搭好：

- 固定区：歌名；固定区下：当前歌词（无歌词退化歌手）；辅助区：`播放中/已暂停`
- 胶囊：`TextCapsule`（图标 `rawfile/liveview_icon.png`，必填，缺了直接 401）
- 服务按钮：上一首 / 播放暂停 / 下一首，走 `SEND_COMMON_EVENT`（`com.melune.harmony.action.*`），
  由 `commonEventManager` 订阅后转成 `mediaCommand` 推给 Web，不拉起界面
- 点卡片：`clickAction` = `START_ABILITY` 带 `melune_open=nowplaying`
  → `EntryAbility.onCreate/onNewWant` 读参数 → `eventHub 'melune.openNowPlaying'` → `Index.onPageEnd` 兜冷启动
  → `MeluneBridge.notifyOpenNowPlaying()` → 前端 `echoSystem.onOpenNowPlayingIntent` → 打开播放页（歌词+控件）

真机实测系统明确拒绝：

```
MeluneLiveView: startLiveView(PROGRESS) failed code=1003500005 The right of liveView is not enabled.
MeluneLiveView: startLiveView(TIMER)    failed code=1003500005 ...
MeluneLiveView: startLiveView(WORKOUT)  failed code=1003500005 ...
```

`1003500005` = 实况窗服务权益未开通。要真正跑起来需要：AGC → 项目设置 → 开放能力管理 → 申请"实况窗服务"，
通过后**重新生成 Profile 并重新打包**（当前用的是本地调试证书，没有 AGC 权益位）。另外 Live View Kit 的场景准入清单
（TAXI/DELIVERY/FLIGHT/TRAIN/QUEUE/PICK_UP/SCORE/RENT/TIMER/WORKOUT/NAVIGATION/CHECK_IN/EXPRESS/PROGRESS/TRADE）
里没有"音乐播放"，音乐类应用走的是 AVSession 的媒体胶囊 + 播控卡片，这也是为什么胶囊形态（`锁屏媒体胶囊-r16`）看起来就是实况窗。
失败已做退避（5 分钟内不重试），不影响播放和锁屏控件。

## 26. 锁屏/通知栏实时歌词 + 播控响应提速（r17，2026-12-25）

### 26.1 播控点击"慢"的真实原因与修法
系统按钮点击走 AVSession.on('play'|'pause'|'playNext'|'playPrevious'|'seek') → 通过桥把命令发给 Web 播放器，**再等播放器回推真实状态**才刷新卡片图标。旧逻辑要等这一整圈，体感就是"点了没反应"。

r17 在 LockScreenSession.remote() 里改成**乐观更新**：收到命令先按用户意图翻转本地 playing/positionMs 并立刻 setAVPlaybackState()（图标、进度马上变），再把命令转给 Web 播放器；随后播放器回推的状态照常覆盖。同时打 xpectAckAt，在 onPlaybackState 里输出端到端耗时。

真机实测（控制中心按钮，hilog MeluneSession）：

| 操作 | 点击 → 状态确认 |
|---|---|
| 暂停 | 27 ms |
| 播放 | 52 ms |
| 上一首 | 615 ms（这首是真实换歌+重新起播的耗时，不是点击响应） |

### 26.2 实时歌词：为什么最终走通知，不走实况窗
三条路都试过，结论如下：

| 方案 | 真机结果 |
|---|---|
| 实况窗本体 liveViewManager.startLiveView() | 1003500005 The right of liveView is not enabled（需 AGC 申请「实况窗服务」并重新生成 Profile） |
| 「实况窗通知」模板 NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW + SlotType.LIVE_VIEW | 202 Not system application to call the interface（仅系统应用可用，普通应用无解） |
| 常驻普通通知 + 正文写当前歌词行 | **可用**，逐行刷新 |

所以 ts/bridge/LyricCard.ets 现在默认走第三条：NOTIFICATION_CONTENT_BASIC_TEXT + SlotType.SERVICE_INFORMATION + isOngoing，标题 歌名 · 歌手，正文 = 当前歌词行（无歌词时是「播放中/已暂停」），点击通知 wantAgent 直进播放页，eleased 时自动 cancel()。

两个必须知道的坑：
1. **通知权限没开时 publish 直接报 1600004 Notification disabled**。旧代码 wait requestEnableNotification() 是死锁写法——授权框是模态的，用户不点，Promise 永不返回，整条歌词链路就卡在那里（这正是上一轮 hilog 里 MeluneLyricCard 一条日志都看不到的原因）。
2. 现在改成：publish 失败且错误码为 1600004/201 才**非阻塞**地弹一次授权框，并置 locked，下次歌词行再试——绝不 await 授权框。

真机日志（月亮翻过小山坡 播放中，逐行发布）：

`
MeluneLyricCard: publish ok line=月亮悄悄翻过小山坡
MeluneLyricCard: publish ok line=一座座
MeluneLyricCard: publish ok line=月光慢慢悠悠温柔的洒落
MeluneLyricCard: publish ok line=路边开出小小的野花
`

通知栏截图见 docs/通知栏实时歌词-r17-20261225.jpeg（标题「月亮翻过小山坡·孙圳翰、…」+ 正文歌词「听见溪流也在唱着歌」，时间「刚刚」随行刷新）。

锁屏歌词同时有第二条通道：LockScreenSession.onLyric() 每行歌词都会 setAVMetadata({ singleLyricText })，系统锁屏播控卡显示这一行；而上面这张常驻通知默认也出现在锁屏上。**本轮机器被设成免密直达桌面，按下电源键即进 App，抓不到锁屏画面，所以锁屏这一层只有代码与日志证据，没有截图证据。**

### 26.3 仍未解决
- 实况窗本体仍需 AGC 开通权益后重新打包（代码已就绪，失败自动 5 分钟退避）。
- 长时任务仍报 9800005（后台播放本身正常：熄屏后进度继续走）。
- 普通通知 ctionButtons（上一首/播放暂停/下一首）在折叠态不渲染，展开态才出现；播控主力仍是系统媒体卡。

## 27. 下线通知栏歌词 + 修好「播控通知 / 后台保活」设置（r18，2026-12-25）

### 27.1 通知栏常驻歌词已下线
用户不需要下拉通知栏里那条跟着滚动的歌词通知，r18 起：

- `EchoPlayerHandler` 里对 `LyricCard` 的 `onTrack / onLyric / onPlayState / cancel` 调用**全部删除**，不再有任何 publish。
- 保留 `LyricCard.clearStale()`：App 启动时主动 `notificationManager.cancel(20260226)`，把旧版本（r17）留在通知栏里的那条清掉。真机日志：`MeluneLyricCard: stale lyric notification cleared`。
- 通知栏现在只剩系统凭 AVSession 渲染的媒体卡（封面 / 歌名 / 歌手 / 进度 / 上一首-播放-下一首），截图见 `docs/通知栏仅系统媒体卡-r18-20261225.jpeg`。
- 锁屏播控卡的歌词通道（`AVMetadata.singleLyricText`，每行歌词 update 一次 metadata）保持不变。

### 27.2 后台保活：找到了 9800005 的真正原因
之前四种子类型/旧写法全部报

```
9800005 Continuous Task verification failed.
The sequence of backgroundTaskModes does not match the backgroundTaskSubmodes.
```

不是子类型选错，而是**`module.json5` 里没声明 `backgroundModes`**。补上后（entry 的 EntryAbility）：

```json
"backgroundModes": ["audioPlayback"]
```

再走字符串模式 API 就通了：

```ts
await backgroundTaskManager.startBackgroundRunning(ctx, ['audioPlayback'], agent);
```

`startContinuousTask()` 现在是四档回退，命中即停：

| 顺序 | 写法 | 本机结果 |
|---|---|---|
| 1 | `ContinuousTaskRequest` + `MODE_AUDIO_PLAYBACK` + `SUBMODE_AVSESSION_AUDIO_PLAYBACK` | 9800005 |
| 2 | 同上 + `SUBMODE_AUDIO_PLAYBACK_NORMAL_NOTIFICATION` | 9800005 |
| 3 | `startBackgroundRunning(ctx, ['audioPlayback'], agent)` | **成功**（日志 `continuous task started via string mode audioPlayback`） |
| 4 | 旧版 `(ctx, BackgroundMode.AUDIO_PLAYBACK, agent)` | 备用 |

系统侧佐证：`resource_schedule_service/SUSPEND_MANAGER ... backgroundModes:{2}`，即系统已认这条 AUDIO_PLAYBACK 长时任务。播放中申请、暂停时 `stopBackgroundRunning` 释放。

### 27.3 「播控通知 / 后台保活」设置以前为什么点了没反应
设置页（偏好设置 → 存储、保活与通用 → 播控通知与后台保活）读的是 `EchoSystem.checkNotificationPermission / isIgnoringBatteryOptimizations`，按钮打的是 `openAppNotificationSettings / openBatteryOptimizationSettings / openAppDetailsSettings / openOemBackgroundSettings`。这几个方法在 ArkTS 侧**根本没实现**，落进 `default` 分支返回空对象——状态永远是未授权/未放行，按钮点了什么都没有。

r18 补齐（`EchoSystemHandler`）：

| 方法 | 现在的行为 |
|---|---|
| `checkNotificationPermission` | `notificationManager.isNotificationEnabled()`，加 1.2s 超时（这个 API 卡住会把整页 `Promise.all` 拖死） |
| `requestNotificationPermission` | 未授权时弹系统授权框，返回最新状态 |
| `openAppNotificationSettings` | 已授权直接返回 true；未授权则弹授权框后回读 |
| `isIgnoringBatteryOptimizations` | 返回 `lockSession.isKeepAliveReady()`（长时任务是否跑通过一次） |
| `openBatteryOptimizationSettings` / `openAppDetailsSettings` / `openOemBackgroundSettings` | 真去申请长时任务并返回是否成功 |

配套两处：`LockScreenSession` 导出为**全进程单例** `lockSession`（播放器和设置页读同一份状态）；前端 `handleOpenAppBatterySettings / handleMediaControlAction` 执行完补一次 `refreshDeviceStats()`，按钮点完状态标签立刻刷新。

真机验证（冷启动，未播放 → 点「后台保活」）：

```
状态标签：需设置 / 后台保活·待放行   →   已就绪 / 后台保活·已放行
BridgeDispatcher: dispatch EchoSystem.openBatteryOptimizationSettings id=c279
MeluneSession: continuous task started via string mode audioPlayback
EchoSystem: enableKeepAlive -> true
```

前后截图：`docs/设置-后台保活待放行-r18-20261225.jpeg`、`docs/设置-后台保活已放行-r18-20261225.jpeg`。

### 27.4 仍未解决
- 实况窗本体仍被 `1003500005` 权益拦住（要 AGC 开通「实况窗服务」并重签 Profile）。



### 28. 桌面卡片（服务卡片）四种尺寸

需求：桌面卡片 1*2 / 2*2 / 2*4 / 4*4，能看歌名歌词、能直接播控、点开进播放页。

### 28.1 结构

| 文件 | 作用 |
| --- | --- |
| `resources/base/profile/form_config.json` | 单卡片 `MeluneCard`，`supportDimensions` 四尺寸，`defaultDimension: 2*2`，`colorMode: auto`，`updateEnabled: true`，`updateDuration: 1`（小时级兜底），`autoDesignWidth` |
| `ets/form/MeluneCardAbility.ets` | `FormExtensionAbility`：onAddForm / onUpdateForm / onFormEvent / onRemoveForm |
| `ets/form/pages/MeluneCard.ets` | 卡片 UI，按 `dimension` 分四套布局 |
| `ets/bridge/FormBridge.ets` | 主应用侧推送通道：写状态快照 + `formProvider.updateForm` + 封面下载 |
| `module.json5` | `extensionAbilities` 里注册 `type: form` + `metadata: ohos.extension.form → $profile:form_config` |

卡片和主应用是**两个进程**，所以数据不能走内存：

- 主应用 → 卡片：`filesDir/melune_card_state.json`（歌名/歌手/歌词/封面 URL/播放态/进度），再 `updateForm` 推实时数据。
- 卡片 → 主应用：卡片按钮 `postCardAction(message)` → 扩展 `publish` 公共事件 `com.melune.harmony.action.PLAY_PAUSE|NEXT|PREV` → 主应用里既有的 `LiveActivity` 订阅者转成 `mediaCommand` 交给播放器（复用 r16 那条链路，没新增通道）。
- 卡片 → 播放页：卡片整体 `postCardAction(router)` 带 `melune_open: nowplaying`，命中 `EntryAbility.onNewWant` 的既有深链。

### 28.2 四个坑

1. **主应用不知道卡片列表**：本 SDK 的 `formProvider` 没有 `queryFormIds`。让扩展在 `onAddForm` 把 `{formId: dimension}` 写进 `filesDir/melune_card_forms.json`，主应用读这份注册表。删除时 `onRemoveForm` 重写注册表（ArkTS 禁 `delete`，只能重建 Record）。
2. **新加的卡片拿不到实时数据**：卡片加完不会通知主应用。`FormBridge.attach` 里 `setInterval(2000)` 轮询注册表，ID 集合一变就用最近快照补推一次；主应用还没播放过则回读 state 文件兜底。
3. **卡片读不到网络图**：卡片进程访问不了主应用沙箱，也不给你联网拉图。唯一通路是 `formImages`：主应用用 http 把封面下到 `cacheDir/melune_card_cover.img`，`updateForm` 时 `data['formImages'] = { coverXXX: fd }`、`data['cover'] = 'memory://coverXXX'`，卡片里 `Image('memory://coverXXX')`。
   - fd **不能在 `updateForm` 返回后立刻 close**，卡片渲染进程是异步读图的，提前关会让封面变白 → 改成 fd 常驻，换歌时才替换。
   - 图片名要**带封面指纹**（`cover<urlHash>`），名字不变时渲染进程会沿用旧图，出现"歌换了封面不换"。
4. **尺寸比例不是"行*列"直觉**：`1*2` 是真·窄横条（实测卡面约 2:1，四周 padding 一压就只剩 2 个字），所以四套布局各写一份，小尺寸压字号（11/8pt）、缩封面（32/72/64/104vp），不做一套自适应。

### 28.3 卡面

| 尺寸 | 布局 |
| --- | --- |
| 1*2 | 封面 32 + 歌名/歌手 + 圆形播放键 26 |
| 2*2 | 封面 72 + 歌名 + 歌手/播放键同行 |
| 2*4 | 封面 64 + 歌名/歌手/进度条/时间 + 上一首|播放|下一首 |
| 4*4 | 封面 104 + 歌名/歌手/歌词两行 + 进度条/时间 + 三键，`SpaceBetween` 撑满 |

统一样式：`#1B1B27 → #0E0E14` 渐变底（跟 App 沉浸光感同色系）、无封面时降级成渐变 + `♪`（不再白块）。

### 28.4 真机验证（设备 5NC0225B10005856）

```
melune_card_forms.json = {"844276488":1,"1050211570":2,"223579183":3,"1849613569":4}
FormRenderer: FormRender UpdateForm end. formJsData.size=256 imageDataMap.size=1
点卡片播放键 → melune_card_state.json playing: true → false（真的暂停了 App）
点卡片主体 → 冷启动直接进播放页，同一首歌，进度 1:56
```

截图：`docs/卡片-1x2-桌面-r19-20261225.jpeg`、`docs/卡片-2x2与2x4-桌面-r19-20261225.jpeg`、`docs/卡片-4x4-桌面-r19-20261225.jpeg`、`docs/卡片-2x4-选择尺寸-r19-20261225.jpeg`、`docs/卡片-4x4-选择尺寸-r19-20261225.jpeg`、`docs/卡片点击进播放页-r19-20261225.jpeg`。

已验证：1*2 / 2*2 / 2*4 在当前构建（r19）上真机跑通（封面、歌名、进度、播控、点击进播放页）；4*4 在上一构建截到完整卡面，本次只调了间距与封面 fd 策略。



### 28.5 r20：卡面按「参考稿」重做（沉浸玻璃 + 满幅封面）

用户给了同行的 8 套播放卡做参考，据此把四种尺寸改成：

| 尺寸 | 卡面 | 对应参考稿 |
| --- | --- | --- |
| 1*2 | 无封面、半透明玻璃条：歌名 + 歌手 + 前/播/后三键 | 透明播放卡片 |
| 2*2 | 满幅封面 + 底部压暗渐变 + 歌名/歌手 + 圆形播放键 | 经典播放卡片 / 封面播放卡片 |
| 2*4 | 左封面 84 + 右侧歌名/歌手/进度/时间/歌词 + 三键 | 中等播放卡片 |
| 4*4 | 满幅封面 + 顶部压暗 + 歌名/歌手/歌词 + 进度/时间 + 三键 | 封面播放卡片 |

统一细节：圆角 18、1vp 白色 12% 描边、`#2A2A34→#101016` 底、白色实心三角图标（`▶` / `❚❚` / `◀`）、字号随尺寸 11/9/15/18。

**这轮踩到的一个真坑：卡片里 `Image('memory://...')` 用百分比尺寸不渲染。**

- 症状：1*2 正常（它不显示封面），2*2 / 2*4 / 4*4 一律只有底色、没有封面，日志里 `flush ... urlMatch=true ready=true` 说明图片确实塞进去了。
- 原因：`Image(this.cover).width('100%').height('100%')` 在卡片渲染进程里拿不到尺寸，图片不绘制；换成 `.backgroundImage(this.cover).backgroundImageSize(ImageSize.Cover)` 挂在一个已经确定尺寸的容器上就正常。
- 顺手修的第二处：`formImages` 的图片名从 `cover<封面hash>` 改成 `cover<封面hash>f<formId>`。同一张图给四张卡共用一个名字时，新加的卡会沿用别的卡的缓存（表现为「新卡没封面、旧卡正常」）。

真机验证（当前构建）：1*2、2*2、2*4、4*4 四张卡都已装到桌面，封面、歌名、歌手、进度、时间、三键齐全；点卡片主体冷启动进播放页、点播放键 App 真暂停。

截图：`docs/卡片-1x2-桌面-r20-20261225.jpeg`、`docs/卡片-2x2-桌面-r20-20261225.jpeg`、`docs/卡片-2x4-桌面-r20-20261225.jpeg`、`docs/卡片-4x4-桌面-r20-20261225.jpeg`。


## 29. 修好「偏好设置 → 通知设置」按钮（r22，2026-12-25）

用户反馈「偏好设置里的通知设置」有问题。真机复现到的现象是：**点『通知设置』毫无反应**——按钮不报错、不弹窗、也进不了任何系统页面。

根因在 ArkTS 的 `openAppNotificationSettings`（r18 那版）：

```ts
if (granted) { return JSON.stringify({ opened: true }); }   // 已授权就直接返回，什么都没做
```

通知已经授权时它直接返回 `opened: true`，前端以为「打开成功了」，实际上一个窗口都没弹。而没授权时它又去 `await requestEnableNotification(ctx)`，这个 Promise 在用户不点模态框时会永久挂着（r17 踩过的死锁），前端只能干等。

这轮的改法：

| 位置 | 改动 |
| --- | --- |
| `EchoSystemHandler.openAppNotificationSettings` | 真正调 `notificationManager.openNotificationSettingsWithResult(ctx)`（API 26 半模态通知设置页，盖在应用内，关掉会回传 `NotificationSetting`）；没有再退 `openNotificationSettings(ctx)`（API 13+）；两个都不可用（或抛 1600018 已在显示）才退回授权弹窗 |
| `EchoSystemHandler.requestNotificationPermission` | 不再 `await` 模态框。改成回调版 `requestEnableNotification(ctx, cb)` 只负责弹窗，状态用 `isNotificationEnabledSync()` 每 200ms 轮询、最多 9s，拿用户真实选择 |
| `EchoSystemHandler.isNotificationEnabledSafe` | 先走同步版 `isNotificationEnabledSync()`（API 12+，不会像异步版那样不回调），拿不到才退异步 + 1.2s 超时。设置页是 `Promise.all` 一起刷的，一条卡住整页都空 |
| 新增事件 | 半模态关窗后 `emitter.emit('EchoSystem','notificationPermissionChanged',{granted})`，把结果推给 Web |
| `echoSystem.ts` | `openAppNotificationSettings()` 返回值加 `granted`；新增 `onNotificationPermissionChange(cb)` |
| `SettingsTabPanel.vue` | 订阅上面的事件即时刷新；另外设置页开着时每 2s 只查一次通知开关兜底（离开设置页立刻停）；按钮文案改成带状态点的「通知 · 已开启 / 通知 · 去开启」；打不开系统页时 toast 指路「设置 → 应用和元服务 → 弥音 → 通知」 |

真机已验证（r22，`out/melune-2.8.7-r22.hap`）：

- 点「通知 · 已开启」→ 系统「通知管理」半模态页弹出（允许通知 / 优先通知 / 静默通知 / 锁屏通知 / 横幅通知 / 桌面角标 / 铃声），改完关窗后应用内状态不再错乱。
- 点「后台保活 · 待放行」→ 立刻变「已放行」，区块胶囊同步变「已就绪」。

一点没验到的：系统半模态那页底部的『确定』用 `uitest uiInput click` 点不动（注入坐标在 y>1300 的下半区全部失效，锁屏通知勾选框也一样，属自动化注入限制，手指点没问题），所以「在系统页里把允许通知关掉 → 回应用看会不会变未开启」这一段没有真机跑通，只保证了「关窗回读 + 2s 轮询」两条路都在。

截图：`docs/设置-通知设置-已开启-r22-20261225.jpeg`、`docs/通知管理-系统半模态-r22-20261225.jpeg`。


## 30. 升级到上游 2.8.7-beta.9（r23，2026-12-25）

beta.9 是官方原包，**不带我们的鸿蒙层**。合并不是覆盖拷过去就行，实际做了四件事：

| # | 做的事 | 说明 |
| --- | --- | --- |
| 1 | 补移植层 | `src/harmony/capacitor-core-shim.ts`、`src/harmony/anim-guard.ts`、`src/styles/harmony-immersive.css`、`vite.config.harmony.ts` 四个文件从 beta.8 工作副本拷回；`main.ts` 补回 `harmony-immersive.css` 引入与 `initAnimGuard()`；`FluidCoverBackground.vue` 补回转场窗口内跳过呼吸帧的 `isUiAnimating()` 守卫 |
| 2 | 重贴 r22 通知补丁 | beta.9 的 `SettingsTabPanel.vue` / `echoSystem.ts` 是上游原版（`openAppNotificationSettings` 返回 `{opened}`、按钮还是「通知设置 / 打开」），把按钮状态点、系统半模态回读、`notificationPermissionChanged` 事件、2s 兜底轮询、三语词条全部重打一遍 |
| 3 | 补子模块 | beta.9 的 zip 里 `server/`（KuGouMusicApi 子模块）是空目录，`@kugou` 别名会解析到空目录导致构建失败；从 beta.8 拷回 329 个文件。另外 beta.9 用 `pnpm-lock.yaml` 取代了 `package-lock.json`，依赖表除版本号无变化，直接复用 beta.8 的 `node_modules`（junction） |
| 4 | 修新引入的文案错误 | beta.9 新增的「音频信号链路」卡第 4 级写死 `Android Media3`，鸿蒙上显示成安卓后端。`capacitor-core-shim.ts` 落一个 `__meluneHarmonyOs` 标记 → `runtime.ts` 新增 `isHarmonyRuntime()` → `AudioEffectSheet.vue` 在鸿蒙下显示 `AVPlayer / AudioKit` |

播放页样式无需重写：鸿蒙样式只依赖 `.np-overlay`、`.am-sheet-*` 过渡类、`.fluid-motion-stage`、`.np-shared-artwork`、`.art-layer`、`.np-glass-chip`，这些在 beta.9 的新播放页里都还在（`np-sheet` / `np-header` 这些类我们本来就没用）。

真机已验证（`out/melune-2.8.7-r23.hap`，5,444,573 字节，SHA256 `8E7CB4FF…36102C`）：

- 新版 Apple Music 风播放页正常：把手条、`♥` + `•••` 双按钮标题行、半透明音量滑条、居中音质徽标（播无损时显示「无损 FLAC」）、四图标底栏；**无白边、无闪白**。
- 播放正常推进（0:03 / -4:28），暂停键可切。
- 「音效与音质」面板新信号链路卡工作正常：1 音源音轨「无损 FLAC」、2 实时解码「FLAC · 44.1 kHz」、3 「无损直出 · 零增益改动」、4 物理输出后端「AVPlayer / AudioKit」。
- 设置页「通知 · 已开启」→ 系统「通知管理」半模态页正常弹出，关窗后状态不回翻；「后台保活 · 待放行」逻辑不变。
- 扩展插件页与扩展商店重构版渲染正常（已安装 16、精选推荐、添加扩展源 / 扫码传源双列、音源引擎分组带「官方」角标，360–430px 下无重叠）。
- 桌面 2*2 服务卡片照常显示当前曲封面、歌名、歌手、暂停键；系统媒体卡同时在。

没验到的：播放页切入 / 收起的逐帧掉帧（这次没挂帧探针）、低 GPU 省电模式、外部源 403 连跳、TV 遥控器方向键、车机壳，以及锁屏 / 实况窗（ArkTS 侧本轮未改动，未复测）。

截图：`docs/播放页-beta9风格-r23-20261225.jpeg`、`docs/音效面板-信号链路-r23-20261225.jpeg`、`docs/设置-通知已开启-r23-20261225.jpeg`、`docs/通知管理-系统半模态-r23-20261225.jpeg`、`docs/扩展商店-r23-20261225.jpeg`、`docs/桌面卡片-r23-20261225.jpeg`。

## 31. 播放页横屏切换修复（r24，2026-12-25）

### 真因
前端横屏链路是完整的：`ui.setNowPlayingLandscape(true)` → `NowPlayingSheet.runOrientationChoreography()` → `echoSystem.setScreenOrientation('landscape', {fluidColors, useCurtain, autoDismissMs})` → 等原生返回 `{rotated, transitionId}` → 挂载 `LandscapeStudioStage` → 2×rAF → `completeOrientationTransition(transitionId)`。
缺的是 **ArkTS 侧根本没这个接口**：
- `EchoSystemHandler` 派发表里只有 `completeOrientationTransition` 的桩（返回 `{dismissed:true}`），**没有 `setScreenOrientation`**，全工程也没有任何 `setPreferredOrientation` 调用；
- `module.json5` 的 EntryAbility 没有 `orientation` 字段，旋转从未被请求过；
- 前端 `await setScreenOrientation(...)` 一直等到桥的兜底超时，`res.transitionId` 为空，编排走 `ROTATION_WAIT_CEILING_MS` 退避分支 → 舞台挂出来但屏幕不转（用户感知就是"横屏功能没反应/坏了"）。

### 改动（全部在 ArkTS，未动前端）
| 文件 | 改动 |
| --- | --- |
| `bridge/EchoSystemHandler.ets` | 派发表新增 `case 'setScreenOrientation'`；新增 `setScreenOrientation(options)`，`win.setPreferredOrientation(mode==='landscape' ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT)`，成功后在 260ms / 760ms 各推一次 insets（覆盖 WebView 尺寸变更） |
| 同上 | `getInsets` 抽出为 `insetsPayload()`，并按 `systemArea.leftRect/rightRect` 与 `indicatorArea` 补算 left/right（原来恒为 0，横屏会被状态栏/导航条压住）；新增 `pushInsets()` 发 `EchoSystem.insetsChange` |
| `bridge/BridgeDispatcher.ets` | 新增 `refreshInsets()` → `system.pushInsets()` |
| `bridge/MeluneBridge.ets` | 新增 `notifyInsetsChange()` |
| `pages/Index.ets` | 新增 `bindWindowEvents()`：`window.getLastWindow(ctx)` 后监听 `windowSizeChange` / `avoidAreaChange`，两者都触发 `notifyInsetsChange`；`aboutToDisappear` 解绑并置空 `mainWin` |

### 入口在哪（重要，不是 bug）
手机上**没有**横屏按钮：`NowPlayingSheet` 的 `np-landscape-trigger`（带 `data-enter-landscape-btn`）只存在于平板分栏布局里。手机竖屏入口是 **播放页右上角 `•••` → 菜单「横屏」**（`SongActionSheet.enterLandscapeFromSheet`），另一条是「封面视界」竖版封面墙的切横屏。r23 截图里顶部只有把手条属正常。

### 真机验证（r24，HarmonyOS 7.0 / 5NC0225B10005856）
| 验证项 | 结果 |
| --- | --- |
| `•••` → 横屏（歌词轴舞台） | 通过。屏幕整体转为横屏，左侧大封面 + 右侧滚动歌词 + 顶部「词轴 / 音效 / 封面矩阵 / 退出横屏」 |
| 旋转过程 | 通过。900ms 内已是完整横屏舞台，**无白屏、无闪白、无半截画面**（原生侧直接 `setPreferredOrientation`，Web 侧靠 curtain + rAF 接续） |
| 切「封面矩阵」舞台 | 通过。4 行封面矩阵 + 中心黑胶高亮 + 底部磨砂播控条，方向不回弹 |
| 「退出横屏」 | 通过。回到竖屏播放页，状态/进度/歌词保持，无闪白 |
| 横屏下按系统返回 | 通过。先退横屏回竖屏播放页，再按一次才关闭播放页回首页（与产品预期一致） |
| 竖屏安全区回归 | 通过。首页、设置页、播放页状态栏/导航条均无遮挡（insets 改成动态推送后未回翻） |

截图：`docs/横屏-歌词轴-r24-20261225.jpeg`、`docs/横屏-封面矩阵-r24-20261225.jpeg`、`docs/横屏-退出回竖屏-r24-20261225.jpeg`。

### 没验到的
物理甩手机（传感器自动转）与系统自动旋转开关的组合、横屏下的锁屏/实况窗播控、平板分栏布局下的右上角横屏按钮（本机是手机，无平板形态）。

### 产物
`out/melune-2.8.7-r24.hap`，5,451,451 字节，SHA256 `3CB9E3806E8CC7A9138FC3C8C20D29C4184584B026B7077C8BB83B7DE415D71E`。

## 32. 播放页返回时封面错位修复（r25，2026-12-25）

### 现象
从播放页返回上一页，下滑退场动画的整段时间里，大封面显示的是**另一首歌的图**，歌名/歌手/进度都是当前曲目——即"过渡瞬间封面与正在播放的歌不符"。

### 复现与定位手法
退场只有 580ms，`snapshot_display` 单张约 330ms，靠连拍很难稳定抓到中间帧。做法：往打包产物 `assets/index-*.css` 末尾临时追加两条 `!important` 规则，把 `html.hos-immersive .np-overlay.am-sheet-leave-active` 的 `transform` 放慢到 5000ms、`leave-to` 只下移 22%，重新 clean 打包装机后，退场动画变成 5 秒，连拍就能拿到整段时间的证据帧。
（顺带确认一个坑：**只改 rawfile 里同名文件，hvigor 增量打包不会重新打包，必须先 `hvigorw clean`**；否则改的 CSS 根本不进包。）

证据：修复前中间帧 `docs/返回封面错乱-修复前-r24-20261225.jpeg` —— 封面是「平凡日子里的挣扎 / 吕口口」，标题却是「甲乙丙丁（你我怎…）/ 李佳薇」。

### 真因
`NowPlayingSheet.vue` 的 `watch([ui.nowPlayingOpen, hasSong])` 关闭分支里调了 `clearRingDirectStyles()`。这个函数会清掉三槽位环（center / prev / next）上由 `applyRingIdleTransforms()` 写入的内联 `display/transform/opacity/visibility/z-index`——而这三个槽位**叠在同一个盒子里**，平时靠 `display:none` 把左右两个"停"在屏幕外。清掉之后，prev/next 的封面卡立刻回到静止位置（同一个方框），DOM 里更靠后的 next 卡把 center 卡压住 → 退场 580ms 里看到的就是下一首的封面。

### 改动（前端 1 个文件）
| 位置 | 改动 |
| --- | --- |
| `watch([nowPlayingOpen, hasSong])` 关闭分支 | 删除 `clearRingDirectStyles()`，改为注释说明；同时补 `syncIdleSlotUrls(true)`，把飞向迷你播放器的那张图钉死在**当前曲目**的 `coverUrl`（`displayedCoverUrl` 是双缓冲的，刚切歌时会短暂停留在上一张位图） |
| 新增 `releaseRingSlotsAfterLeave()` | 退场结束后再 `clearRingDirectStyles()` 并把 `slotEls` 置空，避免残留 DOM 引用 |
| 模板 `<Transition name="am-sheet">` | 加 `@after-leave="releaseRingSlotsAfterLeave"` |

### 真机验证（r25）
| 验证项 | 结果 |
| --- | --- |
| 慢放对比（5000ms 退场） | 通过。整段下移过程中大封面始终是「甲乙丙丁 / 李佳薇」，与标题一致（`docs/返回封面一致-修复后-慢放对比-r25-20261225.jpeg`、`...-慢放对比2-...`） |
| 正式包常规速度退场 | 通过。无可感知的封面跳变，落回首页后迷你播放器封面一致 |
| 反复开关播放页 3 次 | 通过。第二次进入封面正常、无空白槽位（`after-leave` 置空 `slotEls` 未影响重开） |
| 横屏舞台回归 | 未变（本轮未触碰方向逻辑） |

### 产物
`out/melune-2.8.7-r25.hap`，5,451,445 字节，SHA256 `693C30A3C7C6EF6E085DAAEEB25CF4BBADC7051A9204FB485105FE511687AE1E`。

## 33. 升级到上游 2.9.0-beta.2（r26 / r27，2026-12-26）

### 这版上游是什么

2.9.0-beta.2 含 beta.1 + beta.2 两个 beta 的累积改动，上游口径五条：Coda 镜面画廊封面视界与真重力倾斜滑动、双端流光歌词页与内嵌评论、跨源播放接力与原生 WebAuth、零闪烁交互、车机/桌面精修；beta.1 另带 iOS 26 液态玻璃体系、可拖动水滴滑块、插件批量管理、国内加速节点与 `melune-ext/v1` 数据源工作区协议。

量化差异（对 `src/` 逐文件）：
- 文件数 224 → 226；**新增 5**（`AmbientHorizonGlow.vue`、`InlineStageComments.vue`、`SourceWorkspacePill.vue`、`useLiquidGlassDragSlider.ts`、`lyricCreditFilter.ts`）、**删除 3**（就是我们自己的移植层 3 个文件）、**改动 54**。
- `package.json` 版本 2.9.0-beta.2，**dependencies / devDependencies 零变化** → `node_modules` junction 直接复用 beta.8 的那份。
- `server/` 又是空的（KuGouMusicApi 是 git 子模块，zip 里只有空目录）→ 从 beta.9 拷回 329 个文件。
- `tests/` 99 → 101，新增 `v290Beta1Overhaul.test.ts`、`v290Beta2CodaOverhaul.test.ts`。

### 移植层怎么合

| 项 | 处理 |
| --- | --- |
| `src/harmony/capacitor-core-shim.ts`、`src/harmony/anim-guard.ts`、`src/styles/harmony-immersive.css`、`vite.config.harmony.ts` | 从 beta.9 仓库原样拷回（上游 zip 里没有，属正常） |
| `src/main.ts` | 补 `import './styles/harmony-immersive.css'` + `import { initAnimGuard }` + `initAnimGuard()`，位置与 beta.9 一致 |
| `src/components/FluidCoverBackground.vue` | 上游重构成「预模糊封面雾 + 双缓冲交叉淡入」（两遍离屏 canvas，96×96 dataURL 走 LRU），呼吸帧守卫重新插进新的 `tickAudioMotion()` 开头 |
| `src/platform/runtime.ts` | 补回 `isHarmonyRuntime()`（读 `globalThis.__meluneHarmonyOs`） |
| `src/components/AudioEffectSheet.vue` | 补回信号链路第 4 级文案分支：鸿蒙显示 `AVPlayer / AudioKit`，不再误写成 Android Media3 |

### 两个老补丁要重贴（都找到落点了）

- **r22 通知设置**：上游 `openAppNotificationSettings()` 退回 `Promise<boolean>`，重贴为 `Promise<{opened:boolean; granted?:boolean}>` + `onNotificationPermissionChange` 监听封装 + `addListener('notificationPermissionChanged')` 重载；`SettingsTabPanel.vue` 补 2s 轮询 `startNotifPoll/stopNotifPoll`、原生回传监听、卸载清理、按钮改「通知 · 已开启 / 通知 · 去开启」带绿点 + `data-notif-settings-btn` + 失败 toast；三语补 `settings.btnNotifOn / btnNotifOff / notifSettingsFailed`。
- **r25 返回封面错位**：上游 `watch([nowPlayingOpen, hasSong])` 关闭分支**仍然**在调 `clearRingDirectStyles()` —— 这个 bug 上游没修。照旧改三处：删 `clearRingDirectStyles()`、补 `syncIdleSlotUrls(true)`、新增 `releaseRingSlotsAfterLeave()` 并挂到 `<Transition name="am-sheet" @after-leave>`。

### ArkTS 侧补了什么

beta.2 的 `EchoSystemPluginInterface` 方法从 56 增到 80，缺 25 个，绝大多数是安卓专属。处理方式：能落地的落地，其余给安全默认值（未命中方法原本就 fallback 到 `{}`，不会让 `Promise.all` 失败）。

| 方法 | 处理 |
| --- | --- |
| `copyToClipboard` | 真实现：`pasteboard` 写 `MIMETYPE_TEXT_PLAIN`，复制歌名/链接/歌词能真进系统剪贴板 |
| `openExternalUrl` | 真实现：`UIAbilityContext.openLink(url)` 交给系统浏览器，返回 `{opened}` |
| `getDeviceRomInfo` | 真实现：读 `deviceInfo.osFullName / productModel / sdkApiVersion`，返回 HarmonyOS 口径的设备信息（不再显示成安卓空壳） |
| `getSnapshotCacheStats` | **形状对齐**：原来返回 `{count,bytes}`，beta.2 读 `usedBytes/playlistCount` → 设置页出现「已缓存 undefined 个歌单」。改为 `{usedBytes:0, playlistCount:0}` 后正常显示「0 个歌单 · 0 MB」 |
| 下载/分享/微信/听歌识曲/上传切片等 21 个 | 返回显式失败结构（`{started:false}` / `{shared:false}` / `{ok:false}`），不误报成功 |
| `EchoWebAuth.openWebLogin` | `BridgeDispatcher` 新增 `case 'EchoWebAuth'`，返回 `{ok:false, cancelled:true, error:'HarmonyOS 版暂不支持内置网页登录'}`。beta.2 的 Web 层目前没有调用点，属预留 |

### 踩到的坑

- **ArkTS 不接受匿名嵌套对象字面量**：`JSON.stringify({ ok:false, cookies:{}, ... })` 里那个空 `cookies: {}` 直接报 `arkts-no-untyped-obj-literals`（`BridgeDispatcher.ets:66`）。改成返回纯 JSON 字符串即可。
- **rawfile 必须 clean**：换掉 318 个 Web 产物后照例 `hvigorw clean` 再 `assembleHap`，否则增量打包不重新打资源。
- **首屏第一首歌可能「网络波动中断」**：那是具体曲目音源取流失败（本轮 `我穿过烟火人间` 失败、切下一首 `怎叹（女声版）` 无损 FLAC 正常起播），不是升级回归；同时 hilog 里能看到 `lanHttpRequest` 对 `192.168.x.x:43828` 超时，属电脑端不在线的正常现象。

### 真机验证（r27，HarmonyOS 7.0 / API 26）

| 验证项 | 结果 |
| --- | --- |
| 冷启动进首页 | 通过。新「主页 ⌄ 数据源工作区」布局、每日精选/私人电台/排行榜/新歌速递正常，无白屏闪退 |
| 播放页新外观 | 通过。手机竖屏音量条已随上游移除，底部四工具（歌词 / 接力 / 音源匹配 / Up Next）正常，无损 FLAC 正常起播走秒 |
| 歌词页新头部 | 通过。左上小封面 + 歌名，右侧评论/歌词样式/红心/更多；制作人员信息默认被过滤 |
| 播放页内嵌评论 | 通过。原地切「歌曲评论」，酷狗热评列表、点赞数与输入框正常，不离开流光舞台 |
| 横屏（词轴） | 通过。r24 的 `setScreenOrientation` 在新代码下照常工作，右侧歌词轴滚动、顶部四个 chip 正常，无白屏 |
| 横屏（3D 封面矩阵） | 通过。新增「3D 封面」chip、黑胶与歌词条正常 |
| 退出横屏 / 返回过渡 | 通过。退出横屏复位正常；返回中途帧封面与正在播放曲目一致（r25 补丁生效） |
| 设置页通知区块 | 通过。新「搜索 + 分类胶囊」布局下，「存储、保活与通用」里显示「通知 · 已开启」绿点，点击弹出系统「通知管理」半模态（版本 2.9.0），关闭后状态保持一致 |
| 歌单快照统计 | 修复后通过（`docs/设置-快照统计已修-2.9.0-r27-20261226.jpeg`） |

### 产物

`out/melune-2.9.0-beta.2-r27.hap`，5,589,043 字节，SHA256 `343E20507FDB41F31CB3B82C1DC27CA57BCC468EC8538C9F4F14454E998C2397`（versionName 2.9.0 / versionCode 2009000）。中间包 `out/melune-2.9.0-beta.2-r26.hap`（未含快照统计修复）。

## 34. 桌面服务卡片美化：统一设计系统 + 四尺寸重排（r28–r33，2026-12-26）

### 34.1 问题诊断（v2 为什么"不统一"）

`entry\src\main\ets\form\pages\MeluneCard.ets` 的 v2 版本用**字体字形**当图标（`'◀' '▶' '❚❚'`），四套尺寸的按钮直径、字号、内边距都是各写各的散值：

| 尺寸 | 主键直径 | 副键直径 | 图标字号 | 结果 |
|---|---|---|---|---|
| 1×2 | 28 | 24 | 20 | 三键 + 文案挤在约 96vp 宽里，歌名被压成 2–3 字 |
| 2×2 | 26 | 24 | 20 | 主副键几乎一样大，没有主次 |
| 2×4 | 30 | 32 | 22 | 副键比主键还大（明显错位） |
| 4×4 | 40 | 32 | 26 | 图标与直径无比例关系，字号随手给 |

而且字形图标在不同系统字体下粗细、基线都会漂，观感与 App 内的矢量图标语言完全脱节。

### 34.2 v3 设计系统

**颜色令牌**（全部集中在文件顶部的常量）：

| 用途 | 值 |
|---|---|
| 主文字 `TEXT` | `#FFFFFF` |
| 次要文字 `SUB` | `#C2C6D2` |
| 弱文字 `DIM` | `#8E93A1` |
| 歌词 `LYRIC` | `#DCE1F0` |
| 主键底色 / 字形 | `#F5F6FA` / `#15151B` |
| 副键底色 / 描边 / 字形 | `#29FFFFFF` / `#1FFFFFFF` / `#FFFFFF` |
| 进度轨道 | `#33FFFFFF` |
| 进度填充 | 白 → `#C9D2F5` 线性渐变 |
| 卡片圆角 | 18 |

**图标全部改为矢量绘制**（不再用字体字形）：

- `GlyphPlay`：`Polygon` 三角形，底边在左、尖角朝右，重心右移 1px 补偿视觉重量；
- `GlyphPause`：两根圆角竖条，条宽 = 图标尺寸 × 0.26，间距 = × 0.30；
- `GlyphPrev` / `GlyphNext`：一根竖条 + 一个镜像三角，竖条宽度 = × 0.14。

**统一比例（唯一的尺寸关系）**：

- 副键直径 = 主键直径 × **0.78**
- 图标尺寸 = 按钮直径 × **0.40**（暂停键 0.38，因为两条竖条视觉上更"满"）
- `BtnPrev` / `BtnPlay` / `BtnNext` 是**同一套皮肤**，只接收直径参数，主键额外带阴影（`shadow({radius: 8, color: '#33000000'})`）

四尺寸最终值：

| 尺寸 | 实测卡片物理/逻辑尺寸 | 主键 | 副键 | 图标 |
|---|---|---|---|---|
| 1×2 | 289×122px ≈ 96×41vp | 26 | — | 10.4 |
| 2×2 | 333×333px ≈ 111×111vp | 30 | — | 12 |
| 2×4 | 812×404px ≈ 271×135vp | 32 | 24 | 12.8 / 9.6 |
| 4×4 | 771×771px ≈ 257×257vp | 52 | 40 | 20.8 / 15.6 |

### 34.3 四尺寸布局（按真机实测尺寸重排）

**1×2（96×41vp）**——宽度根本放不下"文案 + 三键"，最终改为「封面当底 + 左侧两行文案 + 右侧单个主键」：

```
┌──────────── 封面 when 底 ────────────┐
│ 歌名(11)                    ⏸(26)   │
│ 艺人(8)                             │
└────── 左侧深色横向渐变蒙版 ──────────┘
```

中间试过两版都被否掉：「小方图 + 按钮」右侧留大片空黑带；「左满高封面贴边 + 按钮」出现硬分割线。

**2×2（111×111vp）**——满幅封面 + 左下歌名(13)/艺人(10) + 右下主键(30)：

```
┌──────────────────┐
│                  │
│                  │
│ 歌名(13)         │
│ 艺人(10)    ⏸(30)│
└── 底部深色渐变 ───┘
```

> 曾加过一条 2.5vp 发丝进度条，但 `Stack` 子节点上的 `.align(Alignment.BottomStart)` 不生效，进度条飘到卡片中部横切画面（证据 `docs` 早期截图），已删除。

**2×4（271×135vp）**——左等比方形封面 + 右侧"上文案 / 下控件"：

```
┌────────┬─────────────────────┐
│        │ 歌名(14)            │
│ 封面   │ 艺人(10)            │
│ 1:1    │ ▁▁▁▁▁ 1:12 / 3:28   │
│        │  ⏮(24) ▶(32) ⏭(24) │
└────────┴─────────────────────┘
```

左侧封面 `.height('100%').aspectRatio(1)`，右侧可用宽约 122vp，歌名不再被截成单字。

**4×4（257×257vp）**——满幅封面 + 顶部文案/歌词 + 底部进度与居中三键：

```
┌──────────────────────┐
│ 歌名(18)             │
│ 艺人(11)             │
│ 歌词(12)             │
│                      │
│ ▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁     │
│ 2:18           3:28  │
│   ⏮(40)  ⏸(52)  ⏭(40)│
└── 四段式深色渐变蒙版 ─┘
```

底部蒙版最终值（r33 加深，解决时间文字在亮色封面上看不清）：

```
['#9E101014', 0.00], ['#3D101014', 0.30], ['#70101014', 0.56], ['#EE0B0B10', 1.00]
```

时间文字：4×4 用 10vp，左「当前」`#FFFFFF`、右「总长」`SUB`，都带阴影；2×4 的时间色为 `SUB`。

### 34.4 卡片库操作要点（真机摸索出来的）

- 卡片库详情页那 4 个尺寸圆点**不是点击切换**，而是 `Swiper`（id `FormCenterSwiper`，bounds `[0,712][1080,2181]`）的页面指示器。必须用**短时长快速横滑**（`uitest uiInput swipe 900 1450 180 1450 100`）才能翻页，长按 / 慢滑 / 点圆点都无效。四页顺序：1×2 → 2×2 → 2×4 → 4×4。
- 卡片库列表每次打开都回到顶部，滚到「弥音」约需 14–16 次 `swipe 540 1750 540 700 400`。
- 卡片库搜索框对 `uitest inputText` 的中英文输入都无效。
- 桌面编辑模式底部「卡片」入口 (422,2298)；详情页「添加至桌面」(540,2310)、关闭 X (976,627)。
- 卡片预览页不带封面（预览走 `memory://` 加载不到，显示深色占位）属正常现象，真机桌面卡片封面正常。

### 34.5 编译坑（ArkTS）

- `@Builder` 调用后**不能链式加属性**（`.opacity()` / `.margin()` 报 `Property 'opacity' does not exist on type 'void'`），必须用 `Column(){ this.X() }` 包裹再设属性。
- 渐变色别用 `Array<Array<Object>>` 传（`Scrim(stops)` 有 ArkTS 类型风险），直接内联 `linearGradient({ angle, colors })`。
- ArkTS 不接受无类型的嵌套对象字面量，`FormBindingData` 一律先建带类型的局部变量。

### 34.6 验证与产物

| 尺寸 | 验证方式 | 结果 |
|---|---|---|
| 1×2 | 真机桌面（`docs/桌面卡片2x2与1x2-r33-20261226.jpeg`） | 通过：封面当底、两行文案清晰、主键居中偏右 |
| 2×2 | 真机桌面（同上图） | 通过：满幅封面、文案左底、主键右底，比例协调 |
| 4×4 | 真机桌面（`docs/桌面卡片4x4-r33-20261226.jpeg`） | 通过：顶部三段文案、居中三键、底部进度与时间可读（加深蒙版后） |
| 2×4 | 卡片库预览（`docs/卡片库2x4预览-20261226.jpeg`） | 版式成立；预览不带封面所以真机封面效果未在桌面实例上复核 |

### 产物

`out/melune-2.9.0-beta.2-r33.hap`，5,623,215 字节，SHA256 `D93B226D00F285CBCCDDCD60C5C5856320991DD51DF25E8ED9185F03BB5A6BA7`（versionName 2.9.0 / versionCode 2009006）。

中间版本：`r28`（v3 首版设计系统）→ `r29`（四尺寸重排）→ `r30`（删 2×2 发丝进度条、放大 2×4 三键）→ `r31`（1×2 尝试贴边版，被否）→ `r32`（1×2 终稿）→ `r33`（4×4 蒙版加深 + 时间改色）。

> 装机副作用：装包会不固定地丢桌面卡片（`melune_card_forms.json` 登记项会变成陈旧条目并被清理）。r29 之后桌面 4 张旧卡消失，需重新从卡片库添加。

## 35. 修好「车载蓝牙歌词（AVRCP）」（r34 / r35，2026-12-26）

### 35.1 原来的断点（三处，全在原生层）

| 环节 | 位置 | 状态 |
|---|---|---|
| 设置项 | `src/components/SettingsTabPanel.vue` | 有，能开关、能持久化（`bluetoothCarLyrics`，默认 false） |
| 前端推歌词 | `src/stores/player.ts` `syncLiveLyricLine()` | 会推（条件 `showLockScreenLyrics \|\| bluetoothCarLyrics`） |
| 原生收开关 | `EchoPlayerHandler.handle()` | **空实现**：`setBluetoothCarLyrics` 不在分发表里，落到兜底 `return '{}'` |
| 原生收歌词 | `EchoPlayerHandler.setLiveLyric()` | **被门控**：`!lyricSyncEnabled` 直接丢弃，只开车载不开锁屏时歌词进不来 |
| 推给车机 | `LockScreenSession.pushMetadata()` | **没有**：只写 `singleLyricText`，title 永远是歌名 |

### 35.2 修复方式（照搬 Android 原版的 AVRCP 偷梁换柱）

AVRCP 协议只有 title / artist / album 三个文本位，没有歌词字段。Android 原版
（`EchoPlaybackService.buildMediaMetadata()`，约 L6289）的做法是：**播放中把 Title 换成当前歌词行、
Artist 换成「歌名 - 艺人」**。移植层现在做同一件事：

| 文件 | 改动 |
|---|---|
| `EchoPlayerHandler.ets` | 新增 `btCarLyrics` 字段；`handle()` 加 `setBluetoothCarLyrics` 分发；`setLiveLyric` 门控改成 `!lyricSyncEnabled && !btCarLyrics`；新增 `setBluetoothCarLyrics()` 记开关并同步给 AVSession |
| `LockScreenSession.ets` | 新增 `btCarLyrics` 字段与 `setBluetoothCarLyrics()`；`pushMetadata()` 里按 `btCarLyrics && playing && lyric 非空` 换 title/artist；`onPlaybackState()` 在车载模式下每次都重推元数据（暂停还原歌名、恢复立刻顶回歌词行） |

关键细节：**不能只在"播放态变化时"重推元数据**。系统播控卡的暂停/播放是 `remote()` 先乐观改了
`this.playing`，等 `onPlaybackState` 回来时已经"没有变化"，所以 r34 实测暂停后标题没还原；
r35 改成车载模式下每次 `onPlaybackState` 都重推一次。

### 35.3 真机验证（r35，versionCode 2009008）

验证手段：`hdc shell "hidumper -s AVSessionService -a '-show_metadata'"` 直接读系统 AVSession 元数据
（这份元数据就是蓝牙 AVRCP 与播控卡/锁屏共用的来源）。

| 场景 | title | artist | 截图 |
|---|---|---|---|
| 播放中 | `心跳在感应着 同样频率的荡漾`（当前歌词行） | `我曾遇到一束光 (共鸣版) - 张德伊玲` | `docs/车载歌词-播控卡显示歌词行-r35-20261226.jpeg` |
| 暂停 | `我曾遇到一束光 (共鸣版)` | `张德伊玲` | `docs/车载歌词-暂停后标题还原-r35-20261226.jpeg` |
| 再播放 | `期待在某一秒碰撞`（立刻回到当前行） | `我曾遇到一束光 (共鸣版) - 张德伊玲` | — |

开关切换也有日志：`EchoPlayer: bluetooth car lyrics -> on/off`、`MeluneSession: car lyric title mode on/off`。

### 35.4 已知差异与限制

- **没有做蓝牙输出设备检测**。Android 原版要求"蓝牙音频已连接"才替换标题；鸿蒙要查蓝牙得申请
  `ohos.permission.ACCESS_BLUETOOTH`（user_grant，需弹权限框）。当前实现是"开关打开就替换"，
  所以外放 / 有线耳机时系统媒体卡标题也会变成歌词行。要补这一步需加权限 + `@ohos.bluetooth.a2dp` 查询。
- **只能做到"标题行滚歌词"**。Android 还会塞 `com.android.bluetooth.avrcp.LYRIC`、
  `ucar.media.metadata.LYRICS_WHOLE` 等私有键（部分车机能显示整首歌词/卡拉OK），
  鸿蒙的 `AVMetadata` 没有 extras 通道，这部分复现不了。
- **车机端是否显示仍需上车实测**：本例验证到"系统 AVSession 元数据已按 AVRCP 语义替换"，
  中控屏拿不拿这行当标题，取决于车机固件。普通蓝牙 A2DP 车机读的就是 AVRCP Title，预期会显示。

### 产物

`out/melune-2.9.0-beta.2-r35.hap`，5,621,243 字节，SHA256 `286813ACB7678EF53B0B10BBA4264FF33C52AB0D24FD34A278D748E811B808DD`（versionCode 2009008）。
`out/melune-2.9.0-beta.2-r34.hap` 为中间版（缺"暂停还原标题"）。

---

## 36. 界面材质改造：全局厚玻璃 + 播控条液态玻璃（r36 → r38）

### 36.1 定稿方案

用户提出「UI 要做到光感玻璃那种通透感」后，先做了两轮在线对比页（材质测试台 / 播放页玻璃定稿）确定分档，
最终采纳「**全局基底走第二档厚玻璃，只把底部播控条单点拉到第三档液态玻璃**」：玻璃感集中在用户视线落点上，
其余层保持低染色、低模糊，避免"整屏糊一层塑料膜"。落地顺序：播控条 → 歌单/面板浮层 → 设置页胶囊 → 桌面卡片。

材质权威文件：`puretone-2.9.0-beta.2/src/styles/harmony-immersive.css`（由 `src/main.ts` import）。

### 36.2 先修的一个真 bug：播控条从来没吃到过玻璃材质

旧 CSS 与 `apple-native-glass.css` 里都写了 `.lg-miniplayer` 选择器，但全仓库 `.vue` 里**没有这个类名**，
真正的底部播控条是 `MiniPlayerPill.vue` 根元素的 `class="mini-pill lg-capsule lg-optical-lens"`。
也就是说给迷你播放条写的玻璃材质过去一直没生效。现在材质选择器组里已补 `.mini-pill`。

### 36.3 令牌重调（v2 → v3）

旧 v2 严重超预算：模糊 20/30/44/56px、染色层白色 `rgba(255,255,255,.66)`、底栏底色 `.42`、选中态 `.66`。
按定稿红线（模糊 ≤34px、白底 ≤25%）全部压下来：

| 令牌 | v2 | v3 |
|---|---|---|
| `--hos-blur-ultra-thin / thin / regular / thick` | 20 / 30 / 44 / 56px | 14 / 20 / 26 / 30px |
| `--hos-blur-liquid`（新增） | — | 34px |
| `--hos-sat` / `--hos-sat-liquid` | 1.6 / — | 1.75 / 1.9 |
| `--hos-veil`（染色层） | `rgba(255,255,255,.66)` | `rgba(255,255,255,.12)` |
| `--hos-fill` 顶部高光 | .16 | .095 |
| `--hos-fill-strong` | .20 | .115 |
| 抛光层 | 1px 顶边 + 内柔光 | `inset 0 0 0 .6px rgba(255,255,255,.50)` + `inset 0 1px 0 rgba(255,255,255,.55)` |
| 投影 | 灰黑散影 | 冷调 `0 18px 40px -18px rgba(18,28,62,.28)` + `0 2px 8px rgba(18,28,62,.08)` |
| 流光白度 | .44 / .30 | .24 / .16 |

暗色分支同步收窄（`--hos-sat 1.85`、veil `.22`、edge `.6px/.34` + `1px/.42`、投影 `rgba(0,0,0,.62)`）。
`html.hos-immersive .mini-pill` 已并入选择器组；`.lg-tabbar` 底色 `.42 → .16`（暗 `.28 → .30`）；
`.lg-active-pill` `.66 → .42`，描边改 `inset 0 0 0 .5px rgba(255,255,255,.72)`；`prefers-reduced-motion` 也补了 `.mini-pill`。

### 36.4 播控条第三档（`.mini-pill`）

- `backdrop-filter: var(--lg-refract-filter, blur(34px)) saturate(190%) brightness(1.05)`，没有折射时退回纯 34px 模糊；
- 底色 `rgba(255,255,255,.10)`（暗 `.06`），双层背景 = 顶部 `.14` 高光带 + `--hos-sheen` 流光（`220% 100%`，`hos-material-flow 14s` 循环）；
- 四段 `box-shadow`：`.7px/.46` 亮环 + `1px/.62` 顶光 + `-1px/.16` 底光 + `0 20px 44px -20px rgba(16,26,58,.42)` + `0 3px 10px`；
- `::after` 一层 `mix-blend-mode: screen` 的径向镜面高光，位置读 `--hos-spec-x/--hos-spec-y`，强度 `--hos-spec-o`；
- `:active` 时高光收到 `.55`、投影收一档；暗色另起一套。

镜面高光跟随：新增 `src/harmony/harmony-glass.ts`（`initHarmonyGlass()`，在 `main.ts` 里紧随 `initAnimGuard()` 调用）。
文档级事件委托监听 `touchstart/touchmove/touchend` 与 `pointermove`（跳过 `pointerType === 'touch'`），
命中 `.mini-pill` 时按元素 rect 换算百分比写入根节点变量，抬手 720ms 后 `removeProperty` 复位。

### 36.5 真折射实测：ArkWeb 上无效，确定只用 CSS 版

上游自带真折射引擎 `src/utils/liquidGlassLens.ts`（Snell 光路 + 双灰阶位移贴图 + RGB 色散，写内联 `--lg-refract-filter`
形如 `blur(2px) url("#ml-glisse-N")`），由 `settings.enableOpticalGlassRefraction` 控制，默认只在 Apple 平台开，
且**设置界面里没有任何开关能改它**（`SettingsTabPanel.vue` 内 grep 无命中，全 `src` 仅 stores 与 composable 命中）。

为了不靠猜，做了 A/B 实测：

| 包 | versionCode | `enableOpticalGlassRefraction` |
|---|---|---|
| `r38-probe` | 2009011 | 强制 `true`（临时改 `settings.ts` 初值） |
| `r38` | 2009012 | 恢复 `isApplePlatform()`（鸿蒙为 `false`） |

同一屏、同一滚动位置、只差这一个 flag，播控条区域截图 **逐像素完全一致**（均值差 0.00，最大差 0，
采样 2266×506 的 2.2 倍放大图）；整屏仅 10/9216 个采样点有差异（状态栏时钟等）。结论：
`backdrop-filter: url(#svg-filter)` 在 HarmonyOS ArkWeb 上没有产生任何视觉效果——引擎要么没被挂上、
要么挂了也被内核忽略。因此**真折射这条线放弃**，`harmony-immersive.css` 里 `var(--lg-refract-filter, blur(34px))`
的兜底即为唯一路径；`useOpticalGlassLens.ts` 里保留鸿蒙门控（只允许 `variant === 'pill'`），
避免将来内核支持后同屏 3 层整帧回读掉帧。

### 36.6 真机验证（r38，versionCode 2009012，真机 5NC0225B10005856）

| 验证点 | 结果 |
|---|---|
| 首页底部播控条 | 厚度成立：顶部高光带、`.7px` 亮环、外投影、封面内嵌圆角清晰；裁切 2.2 倍看边缘无锯齿、无发灰 |
| 底部标签栏 | 透明度明显提升，选中块不再撑破外框，顶部亮边可见 |
| 播放页 | 全屏模糊封面 + 流体背景正常，玻璃小圆钮（收藏/更多/音效胶囊）与散装播控无异常 |
| 音效与音质面板 / 弥音接力面板 | 面板层吃第二档：半透、边缘有亮环，面板内文字与卡片不受染色影响，可读性正常 |
| 帧率 | 快速滑动首页未见卡顿，无掉帧直接证据（未接入 fps 探针） |

### 36.7 产物

`out/melune-2.9.0-beta.2-r38.hap`，5,625,355 字节，SHA256 `FFF9ED8A9A1BFC14862481B5196D10E68DF5F75890F8AD190004824D99A8EBAF`（versionCode 2009012）。
`out/melune-2.9.0-beta.2-r38-probe.hap` 为强制开折射的探针包，仅供 A/B 比对，不对外发布。

### 36.8 待办

- 播放页底部 `.np-controls` 是否要收成"一条玻璃 dock"（定稿页是这么画的，但会牵动 `is-immersive-hidden` 收起逻辑与歌词模式渐变），待确认。
- 桌面服务卡片能否用原生 `backgroundBlurStyle` 做玻璃，需在 form 场景实测（ArkTS 卡片能力子集未必支持），此前已标注"不预设成立"。

---

## 37. 播放页播控收成玻璃 dock（r39）+ 桌面卡片原生玻璃的失败尝试

### 37.1 播放页底部：从「散装按钮」到一条 dock

改动前播放页底部的结构是三层平铺在模糊封面上：`.scrub-hit`（进度）、`.np-transport`（三个 56px 圆键）、
`.np-footer-bar`（四个 46×38 工具键），全部透明底，落在花色封面上没有边界，读起来像贴纸。

改法：在 `NowPlayingSheet.vue` 里把 `.np-transport` 与 `.np-footer-bar` 包进新的 `.np-dock`
（竖屏分支与平板横屏分支都改了），材质写在 `harmony-immersive.css` 的第三档段落，参数与 `.mini-pill` 同源：

| 项 | 值 |
|---|---|
| 模糊 / 饱和 | `blur(34px)` + `saturate(190%)` + `brightness(1.05)`（有 `--lg-refract-filter` 就用折射，无则纯 blur） |
| 底色 | `rgba(255,255,255,.10)`，暗色 `.06` |
| 背景 | 只留顶部 `linear-gradient` 高光带（`.13` → 0，42% 处收），**刻意不叠 `--hos-sheen`** |
| 描边/投影 | `.7px/.46` 环 + `1px/.62` 顶光 + `-1px/.16` 底光 + `0 18px 40px -20px rgba(16,26,58,.42)` + `0 3px 10px` |
| 圆角 | 26px |

为什么不叠流光：dock 面积比迷你播放条大得多，`--hos-sheen` 在深色底上会显出一条斜向亮带，
第一版（r39 初版，截图 `docs/玻璃改版-播放页dock-初版-斜向亮带-r39-20261226.jpeg`）能明显看到那道"脏印"，去掉后干净了。

dock 内部三处比例调整：

- `.np-dock .np-transport` 外边距归零（`margin: 12px 0 10px` → `0`），节奏交给 dock 的 padding；
- `.np-dock .np-footer-bar` 加 `0.5px` 顶部发丝分割线（白 `.10`，暗色 `.08`），min-height 收到 40；
- 主键给实体感：`.np-dock .np-play-btn` 54×54、`rgba(255,255,255,.16)` 底 + `.7px` 亮环 + 顶光，
  按下时底色 `.26` 且描边更亮（副键仍是裸图标，保持主次）；
- 工具键选中态原本是"整块白底 + 黑图标"，放进玻璃后太跳，改成薄白玻璃 `.22` + 白图标。

### 37.2 桌面卡片试 `backgroundBlurStyle`：没有任何可见变化，已回退

试法：`MeluneCard.ets` 根节点去掉不透明渐变、改挂 `.backgroundBlurStyle(BlurStyle.COMPONENT_THICK)`，
卡面颜色改由一层半透明暗膜（`#9C2A2A34 → #C2101016`）给，期望壁纸透进来再被模糊。

结果：装机后桌面 2×2 卡片与改前 **逐像素完全一致**。为了排除"form 没刷新"，又做了两步：

1. 把暗膜透明度从 ~76% 压到 ~11%（这么大幅度的改动，只要卡片重绘就一定看得出来）——仍然 0 差异；
2. 在 `FormBridge.attach()` 里临时加了一次"启动 3s 后强制补推"（`knownIds=''` + `checkForms()`）——仍然 0 差异。

采样方式：同机同位置截图，卡片区域 `(580,200)-(1010,530)` 步长 5，差异阈值 RGB 和 >10，两次均为 `0 / 5676` 个差异点。

结论：**HarmonyOS 服务卡片的 form 渲染里，`backgroundBlurStyle` 拿不到桌面壁纸**（或者系统给 form 铺了不透明底，
我们的半透明层根本没机会显影）。没有 form 渲染树可查，无法再往下定位，因此这条线不继续投入，
`MeluneCard.ets` 与 `FormBridge.ets` 的探针改动已全部回退，卡片维持"封面铺满 + 暗渐变"的原画法。

真要做"卡片玻璃"，可行方向只剩两条，都需要重画版面而不是加一个属性：
一是封面层降透明度 + 自带虚化位图（在应用侧预先把封面高斯模糊成一张图推进卡片），看起来像毛玻璃但不是壁纸玻璃；
二是卡片改成极简（纯文字 + 进度），背景交给系统默认卡片材质。

### 37.3 产物

`out/melune-2.9.0-beta.2-r39.hap`，5,625,352 字节，SHA256 `B5C1C1A9CE7507509AED4BFF69CE8B26214AF9CC6B2AB1D3C35CB8B07AE4419A`（versionCode 2009015）。
真机验证：播放页底部 dock 成立（圆角、亮环、分割线、主键玻璃托底均在）；桌面 2×2 卡片与 r38 一致。

## 38. 本地音乐：从"占位"到真能扫、真能放（r40 → r42）

### 38.1 原来为什么用不了

`EchoSystemHandler` 里本地音频那一组 case 一直是第二阶段占位：
`checkLocalAudioPermission` 直接回 `{granted:true}`、`pickLocalAudioFolder/pickLocalAudioFiles` 回 cancelled、
`scanLocalAudio` 回空数组、`readLocalAudioLyrics` 回空串。也就是插件 UI 齐全，但底下没有任何原生实现。

### 38.2 怎么补的

新增 `ets/bridge/LocalAudioHandler.ets`（ArkTS）：

- `pickFolder()` → `picker.DocumentViewPicker` + `DocumentSelectMode.FOLDER`，回 `{cancelled, treeUri, path, label}`；
- `pickFiles()` → 多选 + 音频后缀过滤；
- `scan()` → 解析 `safTreeUris/includeFolders/treeUri` 后递归 `walk`，`trackFor()` 用
  `media.createAVMetadataExtractor()` + `fdSrc` 读 `title/artist/album/duration`，`.lrc` 同名读取交给 `readLyrics()`；
- `EchoPlayerHandler.load()`：本地源改走 `fs.openSync` + `player.fdSrc = {fd, offset, length}`
  （AVPlayer 的 `url` 吃不掉文档 URI），`stop()` 里关 fd。

### 38.3 真正的坑：picker 授权不跨进程/不跨启动

第一版装到真机后的现象很怪：**探针（EntryAbility 自检）刚 pick 完能扫出 15 首，插件里扫描却 0 首**。
落盘诊断（`files/local_audio_diag.txt`）给出了根因：

```
walk listFile FAILED code=13900001 msg=Operation not permitted
```

即 `fs.listFile(/storage/Users/currentUser/Download)` 被拒。而同一进程里刚 pick 完是能读的 ——
说明 `DocumentViewPicker` 给的授权只是**临时**的，重启应用就失效，存下来的目录 URI 变成废纸。

解决办法是 `@ohos.fileshare` 的持久授权：

1. `module.json5` 声明 `ohos.permission.FILE_ACCESS_PERSIST`
   （`grantMode: system_grant`、`availableLevel: normal`，**不需要 ACL**，装包即生效）；
2. pick 成功后立刻 `fileShare.persistPermission([{uri, operationMode: READ_MODE}])`；
3. 每次扫描前 `fileShare.activatePermission([...])` 重新激活；
4. 万一还是撞上 13900001，`walk` 里再补一次 persist + activate 并重试一次。

另外两个细节：
- `fs.listFile` 只认真实路径，`file://docs/...` 会报 13900002，所以统一先 `new fileUri.FileUri(uri).path` 转换；
- `AVMetadataExtractor` 的 `meta.duration` 是**毫秒**字符串，插件列表按秒格式化，需要 `/1000`（否则显示成 `4655:53`）。

### 38.4 真机验证（5NC0225B10005856）

- 目录选择：插件页「从文件管理器添…」拉起系统「选择路径」，选 Download 后 chip 出现；
- 扫描：`Download` 递归扫描出 **30 首**（含 `com.kejiang.musicaiv2` 等子目录），歌手/专辑/时长（4:39、3:51）正常；
- 持久授权：`local_audio_diag.txt` 里 `persist OK` + 每次冷启动 `activate OK`，
  **杀掉应用、重装新包后直接点「扫描」仍能扫出 30 首**，不需要重新选目录；
- 播放：点歌能出声，播放页进度推进（0:23 / -4:16），状态栏「本地 MP3」，歌词行正常滚动。

### 38.5 产物

`out/melune-2.9.0-beta.2-r42.hap`，5,686,165 字节，
SHA256 `24ABFCD78ACB087740BFDF0775647A3BA4AC6F6D223B211CF21F410C1C819A4F`（versionCode 2009017）。
r40/r41 为中间调试包，已作废。

已知待办：`LocalAudioHandler.diag()`、`BridgeDispatcher` 的 `traceLocalAudio*`、`EntryAbility` 的
`melune_probe` 自检仍是排查用的临时代码，功能无影响，下轮清理。

---

## 39. r43 / r44：车载蓝牙封面+滚动歌词、桌面卡片 1:1 复刻华为音乐、本地音乐冷启动修复

### 39.1 车载蓝牙：专辑封面 + 滚动歌词

**封面（关键点：车机只吃图片字节，不吃 URL）**
- `AVMetadata.mediaImage` 原来传的是封面 URL 字符串，蓝牙 AVRCP / HiCar 取不到图；
  现在 `LockScreenSession` 新增 `coverPix: PixelMap`，`loadCover(url)` 分两路解码：
  - 网络图：`http.createHttp().request(url, { expectDataType: ARRAY_BUFFER })`；
  - 本地图：`file://` → `new fileUri.FileUri(uri).path` → `fs.openSync/readSync`；
  - 统一 `image.createImageSource(buf).createPixelMap({ desiredSize: {480,480}, desiredPixelFormat: RGBA_8888 })`。
- `pushMetadata()` 里封面 URL 变化即触发 `loadCover`，解码完成后再推一次元数据；
  `mediaImage` 优先给 PixelMap，拿不到才退回 URL 字符串。
- 真机验证：控制中心播控卡已显示专辑封面（PixelMap 生效），标题/艺人正确。

**滚动歌词**
- 播放中每来一句歌词（前端 `setLiveLyric`），按当前播放位置拼成 `[mm:ss.cc]歌词` 追加进 `lyricDoc`，
  上限 400 行，随 `pushMetadata()` 写进 `AVMetadata.lyric`（标准 LRC 格式，播控卡/HiCar 据此滚动）。
- 同时继续写 `singleLyricText`（系统锁屏歌词字段）。
- 顺手加 `isJunkLyric()`：过滤 LRC 头部标签与制作人员行（Producer/作词/作曲/编曲…），
  避免这类行被顶成车载标题（此前播控卡标题出现过 `Producer : 蒋雪儿S1...` 就是这样来的，现已还原成歌名）。
- 既有策略保留：车载歌词开关打开时 `title` 顶当前歌词行、`artist` 顶「歌名 - 艺人」（AVRCP 只有三个文本位），
  暂停时还原歌名；开启后标题只吃"像歌词的行"。

**未验证部分（如实说明）**：没有真实车机/车载蓝牙可测，AVRCP 端到端未实测；
已实测的是系统播控卡（同一套 AVMetadata 消费方）的封面+歌词+标题行为。

### 39.2 桌面卡片：按本机华为音乐 2×2 卡片实测几何重写（v4）

参考基准是本机桌面右上角那张华为音乐 2×2 卡片，逐像素量测（屏幕 1080×2444、density 3）：

| 元素 | 华为音乐实测 | 卡片 v4 取值 |
| --- | --- | --- |
| 卡片 | 448×442px ≈ 149×147vp，圆角 50px ≈ 16vp | 圆角 16 |
| 卡面 | #3D3D3D → #363636 轻微上下渐变 | `#3D3D3F → #343436` 线性渐变 |
| 封面 | 202×202px ≈ 67.3vp，圆角 28px ≈ 9vp，左内 12vp / 上内 10.3vp | 67vp / 圆角 9 |
| 收藏心 | 64×57px ≈ 21×19vp，右 12.7 / 上 12，线框白 | 21vp Path 绘制 |
| 文字 | 白色约 14fp，紧贴封面下方 | 歌名 + 状态行 |
| 播控行 | 副键纯白裸图标（约 15vp），主键浅色实心圆 33vp + 深色三角，三键中心距 47.7vp | 副键裸图标 / 主键 33vp / Row space 19 |

1×2 / 2×4 / 4×4 沿用同一套语言（同底色、同圆角、裸图标副键、实心圆主键）。
心形按钮点击暂为「打开 App」占位（插件侧还没有收藏 bridge）。

**未验证部分（如实说明）**：卡片 v4 还没在桌面上做目视比对——
这台机器上"长按桌面 → 编辑桌面 → 服务卡片"的弹层无法用 `uitest uiInput click` 命中
（点击会穿透到下层图标），自动化加卡走不通，需要人工在桌面长按空白处加一次卡。

### 39.3 本地音乐「加载中断」根因与修复

- 现象：本地列表里有歌（421 首 / 5 个目录，Music 406 首），一点就弹「扩展可用音源」、播放条「加载中断」。
- 根因：`player_diag.txt` 拿到 `open FAILED code=13900001 Operation not permitted`——
  `Music` 目录从头到尾没被用户用文件选择器授权过，插件却把它当默认扫描根；
  目录权限只是临时授权，冷启动后失效。
- 修法：
  1. `LocalAudioHandler.trackFor()` 入索引前先 `fs.openSync` 探一次，不可读就跳过（不再"列表有歌点了断"）；
  2. `EchoPlayerHandler.reviveGrant(filePath)`：路径反推目录 URI（`/storage/...` → `file://docs/storage/...`），
     `persistPermission` 失败就退回 `activatePermission`；`load()` 撞 13900001 时 await 后重试一次 open。
- 真机验证（`player_diag.txt`）：
  `open FAILED 13900001` → `revive grant failed (persist)` → `activatePermission` 兜底 →
  `open RETRY ok fd=179` → `local fdSrc fd=179 size=3360813` → `init=true state=initialized`，出声。
  即：冷启动后不先扫目录、直接点歌也能播。

### 39.4 产物

`out/melune-2.9.0-beta.2-r44.hap`，5,721,039 字节，
SHA256 `7D7716DAB12700FBB03C6460B4EA6AA5AAE0B3CEF252D398717A61EA42D2DBED`（versionCode 2009019）。
r43 为中间包（首版车载/卡片改动），未单独交付。

已知待办：`EchoPlayerHandler.trace()`/`player_diag.txt`、`LocalAudioHandler.diag()` 等排查埋点待清理；
卡片心形收藏待接 bridge；桌面卡片需人工加卡后目视校准一次。

### 39.5 r45：2×2 卡片排版返工（溢界修复）

- 溢界根因：2×2 是固定高度列（封面 67 + 歌名 19 + 艺人 14 + 进度条 2 + 播控 33 + 各段 margin），
  加起来超过卡片内高（147vp - 上下内边距 19 ≈ 128vp），`Blank()` 挤到 0 也压不住，播控行被顶出卡外。
- 返工：文案区改成 `layoutWeight(1)` 吃掉剩余高度，播控行固定 31vp 贴底——
  卡片高度怎么变都不会再溢出（这是结构性兜底，不是调数值碰运气）。
- 尺寸：封面 67 → **58**；心 21 → **26**（2×4 20→24、4×4 23→28）；播放键 33 → 31，副键命中区 28 / 图标 16；
  2×2 去掉进度条（华为那版 2×2 也没有），内边距 12/12/10/9。

### 39.6 r46：2×2 按华为音乐卡片逐项照抄（像素实测 → vp）

基准换成了系统「卡片中心」里华为音乐那张 2×2 预览（卡 450×440px @density3 = 150×147vp，
和桌面同一套几何，但比桌面版封面更小）。逐元素实测（px ÷ 3 = vp）：

| 元素 | 华为实测 | r46 取值 |
| --- | --- | --- |
| 卡面 | 450×440px，圆角 ~50px | 150×147vp，圆角 16 |
| 封面 | 150×150px，左内 34 / 上内 40 | 50vp，左 12 / 上 11，圆角 6.7 |
| 收藏心 | 66×61px，右内 46 / 上内 48 | 22vp（视觉宽 22），右 15 / 上 16 |
| 歌名 | 墨迹高 43px，左内 38 | 16fp / lineHeight 19，左 12 |
| 艺人 | 墨迹高 34px，与歌名间距 17px | 13fp / lineHeight 16，间距 2 |
| 主键 | 圆 88px | 30vp，三角占 0.42 |
| 副键 | 图标 64×53px | 图标 20（高约 18.4） |
| 三键中心距 | 143px | 48vp（Row space 18 + 命中区 30） |
| 播控底距 | 26px | 9vp |

两个顺带修掉的坑：
- **心一直显小**：`heartPath` 原来按 `g/24` 缩放，但 24 视框里的心形只占 16.2 宽（68%），
  所以传 26 只画出 17.7。现在按「视觉宽度 = g」重映射，传 22 就是 22（≈华为 22）。
- 主键三角从 `d*0.34` 提到 `0.42`（华为那版更饱满）。
- 封面空数据时给了个 20% 透明度的 ♪ 占位，卡片中心预览不再是一块黑方。

## 39.7 r47 — 2×2 卡片四个播控按钮按华为造型重绘

- 旧版图标是 `Path` 直线折角 + 圆底主键，和华为卡片不是一套语言。本轮按参考图 6× 放大的形状重画：
  - **副键（上一首/下一首）**：圆角竖条（宽 0.21H，全圆角）＋ 间隙 0.06H ＋ **圆角实心三角**（宽 0.94H，顶点圆角 0.21H），整体宽 1.21H。实测华为图标框 64×53px → 21.3×17.7vp，本版用 H=18vp。
  - **主键（播放/暂停）**：底色由「圆 + borderRadius」换成 **超椭圆（squircle，n=2.5）**，即华为那个略带方感的有机圆块；三角宽 0.375D、高 0.44D、圆角 0.22h（D=30vp，对应实测 88px 圆块 / 33×39px 三角）。暂停仍是两根 0.17D×0.44D 圆头竖条，间距 0.15D。
  - **喜欢**：描边心 1.4vp，按「视觉宽度 = g」重映射（原来的 g/24 缩放只画到名义尺寸的 68%，这才是它一直显小的原因）。
- 实现上新增 `fmt()` / `roundPolyPath()`（顶点二次圆滑）/ `squirclePath()`（超椭圆折线近似 48 段）/ `TriRight` / `TriLeft` / `GlyphPlay` / `GlyphPause` / `GlyphPrev` / `GlyphNext`，`BtnPlay` 改为 Path 填充 squircle 背景。
- 2×2 调用：`BtnPrev(30, 18)` / `BtnPlay(30)` / `BtnNext(30, 18)`；1×2 与 4×4 沿用同一套字形。
- 版本 2.9.0-beta.2 / versionCode 2009022，产物 `out/melune-2.9.0-beta.2-r47.hap`，已装机。

## 39.8 r48/r49 — 卡片图标从 Path 改成 SVG 资源（真机缩成 1/3 的坑）

- r47 装机后实机现象：竖条（Row 画的）尺寸正常，但所有 `Path` 画的图形（三角、心、主键圆块）只有预期 **1/3** 大。根因：ArkUI `Path` 组件把 `commands` 里的坐标按 **px** 解释，而 `.width()/.height()` 是 vp；density=3 的真机上图形被画在 1/3 大小的小盒子里。
- r48 起四个播控字形、主键有机圆块、心形改成 `resources/base/media/ic_card_*.svg`，由 `Image` 统一按 vp 缩放：
  - `ic_card_prev.svg` / `ic_card_next.svg`：viewBox `0 0 21.78 18`，竖条 3.78×18（圆头）、间隙 1.08、圆角三角 16.92×18（顶点圆角 0.15h 二次曲线）。
  - `ic_card_key.svg`：100 画布超椭圆（n=2.5，64 段折线），填充 `#F2F2F4`。
  - `ic_card_play.svg` / `ic_card_pause.svg`：30 画布，三角 11.25×13.2（圆角 0.16h，光学右移 0.4）；暂停两根 5.1×13.2 圆头竖条、间距 4.5。
  - `ic_card_heart.svg`：Material 心形轮廓，viewBox `2 3 20 18.35`，描边 1.7（≈1.8vp），`fill:none`。
- 版式数字未变：封面 50/心 22/歌名 16fp/主键 30/副键图标 18/三键中心距 48/播控底距 9。
- 版本 2.9.0-beta.2 / versionCode 2009023(r48) → 2009024(r49)，产物 `out/melune-2.9.0-beta.2-r49.hap`。

## 39.9 r50 — 主键改华为「鹅卵石」blob + 修好看按钮被裁

- **喜欢显示不全**：`ic_card_heart.svg` 原 viewBox `2 3 20 18.35` 与路径 bbox 完全重合，1.7 的描边有一半落在框外，被 SVG 视口裁掉。现在 viewBox 外扩到 `1 2 22 20.35`（左右各留 1 单位），描边完整。
- **播放主键改成华为那种有机鹅卵石**：直接拿用户给的华为主键裁切图（153×148，blob 88×88px）做像素提取——以 blob 质心为圆心向 96 个方向扫半径，得到 37.5～49px 的不规则半径曲线（最胖在右下 45°，最瘦在左上 225°），三点平滑后按最长方向贴到 50，生成 100 画布多边形填充 `#F2F2F4`，即 `ic_card_key.svg`。
- **播放三角**同步按实测重画：裁切图里三角 31×34px，基座 x=67、顶端 x=97、纵向中心比 blob 中心低 2.3%，圆角 6.5（100 画布）。暂停键两根竖条也搬进同一个 100 画布（高 38.6、宽 15、间距 12），保证与主键对齐。
- 版本 2.9.0-beta.2 / versionCode 2009025，产物 `out/melune-2.9.0-beta.2-r50.hap`。

## 40.0 r51 — 卡片切歌后封面停在上一首（已真机验证修复）

- **根因**：`FormBridge.flush()` 在新封面还没落缓存时，把 `cover` 推成 **https URL 字符串**。卡片是独立渲染进程，读不到网络图，推字符串等于什么都没做，`Image` 就继续显示上一次的像素 —— 表现就是「切歌后封面不动」。同时 `ensureCover()` 在 `downloading` 为真时直接 return，上一张还在下的时候切歌，新封面的下载请求会被**丢掉**。
- **修法**：
  1. 缓存未就绪时推 `cover = ''`（卡片显示占位符），宁可短暂空白，也不再挂上一首的图。
  2. `coverUrl` 改为**下载写盘成功后**才更新，保证「coverUrl 永远等于缓存文件里那张图」，避免出现「新 URL + 旧字节」拼出的错误图片名。
  3. 下载中又切歌不再丢弃：记进 `nextCoverUrl`，在 `.finally` 里接着下最新那张。
- **真机验证**：`cem publish -e com.melune.harmony.action.NEXT` 连续切歌（含 0.3s 内连切两次），桌面 2×2 卡片封面均正确跟随：无所谓(WIND) → 半生雪 → 无情的雨无情的你（齐秦），标题/艺人/播放态同步更新。
- 版本 2.9.0-beta.2 / versionCode 2009026，产物 `out/melune-2.9.0-beta.2-r51.hap`。

## 40.1 r52→r54 — 2×2 卡片封面放大到与华为桌面卡 1:1

用户对比桌面并排截图指出「右边华为卡的封面大小才合理」（我们 50vp，华为约 67vp），之后要求保留华为的 blob 主键与完整心形。

- **重新逐像素量华为桌面 2×2 卡**（1080×2444 / density 3，卡 450×448px = 150×149vp）：
  | 元素 | 华为实测 | 我们的落地值 |
  | --- | --- | --- |
  | 封面 | 202～205px = **67～68vp**，左边距 38px(12.7vp)、上边距 23px(7.7vp) | `Art(67)`，padding left 13 / top 8 |
  | 收藏心（描边 bbox） | 65×58px = 21.7×19.3vp，右边距 38px、上边距 39px | `Heart(24)`（SVG 内缩后墨迹 ≈21.8×19），margin top 3 |
  | 歌名 | 墨迹 43px 高，行首 y=82vp | 16fp / lineHeight 18，文案块 padding top 4 → 墨迹 ≈82vp |
  | 艺人 | 13fp 灰 | 12.5fp / lineHeight 14 |
  | 播控行 | 高 88px(29.3vp)，顶 108.7vp，底距 11vp，三键中心距 145px(48vp)，主键 blob 88px(29.3vp) | 行高 30 / 底距 10，主键 30，副键图标 21，`space 18`（中心距 48） |
- **版式总账**：padding {13, 12, 8, 10} + 封面 67 + 文案块 `layoutWeight(1)` + 播控 30 → 在 445～447px 高的卡上刚好不溢出，文案块吃掉剩余空间。
- **踩坑（重要）**：桌面已存在的卡片**不会**因为覆盖安装而重载新布局 —— 即使 HAP 更新，旧卡片仍渲染旧代码。实测**覆盖安装会把卡片渲染进程 `com.melune.harmony:render` 重启**（PID 变了），所以「装一次包」等价于「刷新一次卡片」，改卡片版式后不必移除再添加；`killall` 杀不掉该进程（`Operation not permitted`，uid 属于系统 form render service）。
- **真机验证**（21:20 截图，1080×2444）：桌面第 3 页弥音卡与右侧华为卡并排，封面墨迹 202px vs 华为 207px（差 2.4%），心形完整未裁，四个播控字形与华为造型一致。
- 版本 2.9.0-beta.2 / versionCode 2009027(r52) → 2009028(r53) → **2009029(r54)**，产物 `out/melune-2.9.0-beta.2-r54.hap`。

## 40.2 r55/r56 — 上一首/下一首改成华为造型，四个按钮尺寸对齐华为实测

用户要求「上一首和下一首也按对方设计改，几个按钮的大小比例改成跟对方一致」。

- **华为桌面卡播控组实测**（1080×2444 / density 3）：整组 `63×52px`（= 21×17.3vp）
  - 竖条 12×48（两端全圆角 r6），间隙 3px，圆角三角 48×52（底边两角 r8、尖角 r6）
  - 主键 blob 88×88px（29.3vp），喜欢描边 65×58px，三键中心距 145px（48.3vp），喜欢到主键中心距 71px
- **重画 `ic_card_prev.svg` / `ic_card_next.svg`**：viewBox 改成华为实测的 `0 0 63 52`，一单位 = 1px，直接照抄墨迹；竖条 `<rect rx=6>` + 圆角三角 `<path>`（二元二次角）。`BtnPrev/BtnNext(d, w)` 的第二个参数从「高」改成「墨迹宽」，高 = w×0.8254。
- **尺寸×手感校准**：`Heart(23)`→墨迹 65px（华为 65）、`BtnPlay(32)`→blob 87px（华为 88）、`BtnPrev/Next(30, 20)`→墨迹 62px（华为 63）、`Row space 17`（三键中心距 148px，华为 145）。
- 2*4 / 4*4 两种尺寸同步换新图标（`BtnPrev(26, 18)` / `BtnPrev(32, 22)`）。
- **真机验证**（21:25/21:28 两张桌面截图逐像素复核）：封面 202 / 心 65 / 主键 87 / 副键 62，与右侧华为卡 202 / 65 / 88 / 63 对齐，误差 ≤2px（<0.7%）。
- 版本 2.9.0-beta.2 / versionCode 2009030(r55) → **2009031(r56)**，产物 `out/melune-2.9.0-beta.2-r56.hap`。

## 40.3 r57→r59 — App 没在后台时，卡片播控也能点（冷启动带参拉起）

用户报「卡片的播控按钮在软件没有在后台运行的时候，点击无效」。根因不是 DRM 之类，而是**点击后的命令只走公共事件**：卡片 `postCardAction(message)` → `MeluneCardAbility.onFormEvent` → `commonEventManager.publish`，订阅方 `LiveActivity`/`LockScreenSession` 全在 App 进程里。App 进程不在（被杀 / 被系统冻结）就没人收，表现就是点了没反应。

- **第一次尝试（r57，失败）**：想让卡片扩展进程自己 `WantAgent.trigger(START_ABILITY)` 把 App 拉起来。真机日志直接拒绝：
  `foundation/WantAgent: [PWM886]caller unfocused` + `[PWM890]caller PERMISSION_DENIED`
  —— 卡片扩展是后台调用者，系统不允许它拉起 UIAbility；`FormExtensionContext` 也没有 `startAbility`（SDK d.ts 确认，只有 UIAbility/UIExtension/AppServiceExtension 有）。
- **可行通道（r58）**：`postCardAction({ action: 'router', abilityName: 'EntryAbility', params: { melune_card_action } })`。
  router 由桌面（前台）发起，权限够；参数原样落到 `want.parameters`，`EntryAbility.handleCardActionWant()` 读出来执行（冷启动 `playPause → play`，热启动 `playPause → toggle`，`next/prev → next/previous`）。
- **卡片 UI 怎么知道该走哪条**：`EntryAbility` 每 5s 写 `files/melune_app_heartbeat`（毫秒时间戳），`FormBridge` 每 4s 把 `hb=Date.now()` 随卡片 payload 回推；卡片 `MeluneCard.act()` 在**点击那一刻**比 `Date.now() - hb < 10s`：
  - 新鲜 → `message`（App 里静默执行，不打断当前界面）
  - 不新鲜 → `router` 带参拉起 App 并把这次点击补执行掉
- **踩坑 1**：卡片里不能 `setTimeout`。想做「先 message，1.2s 没回推再 router」的兜底，编译期直接报 `'setTimeout' can't support form application`，所以只能靠 hb 在点击时刻判活。
- **踩坑 2**：`wantAgent` 的类型要从 `@kit.AbilityKit` 顶层导入 `WantAgent`（`wantAgent.WantAgent` 不存在，编译器会提示 `Did you mean 'getWantAgent'`）。
- **踩坑 3**：App 退到后台不播放时会被系统冻结，心跳随之停更（实测冻结 200s 后心跳还是旧值）—— 这正好是我们想要的效果：冻结的 App 本来也收不到公共事件，走 router 反而能把它唤醒执行。
- **残留窗口**：App 刚被杀/刚冻结的 ≤10s 内，hb 还没过期，第一次点击会走 message 丢掉；再点一次或等两秒即走 router。要在 10s 内更稳需要静态订阅/长时任务这类重方案，本轮未做。
- **真机验证**（21:41 / 21:44 / 21:46 / 21:47，均 `aa force-stop com.melune.harmony` 后测）：
  - 点主键 → App 被拉起并接着放（状态文件 `playing=true`，位置从 0 走到 11.9s）
  - 点下一首 → App 被拉起并切到下一首（夜曲 → 心空）
  - App 在后台且未被冻结时点下一首 → 只换歌、不跳前台（`MeluneCard onFormEvent next` 日志 + 卡片封面/歌名正常刷新）
- 版本 2.9.0-beta.2 / versionCode 2009032(r57，编译失败未出包) → 2009033(r58) → **2009034(r59)**，产物 `out/melune-2.9.0-beta.2-r59.hap`。

## 40.4 r60→r64 — 卡片播控「死态可点」+「杀进程后图标复位」

用户两条反馈：①「App 没在后台运行时卡片播控按钮点了没反应」②「App 里播放后杀掉后台，卡片还显示正在播放，不切回未播放」。

**① 死态可点（已在 r61/r62 真机验收通过）**
- 根因：卡片点击原本只 `postCardAction(message)` → `MeluneCardAbility.onFormEvent` → `commonEventManager.publish`，订阅方全在 App 进程里，App 不在就没人收。
- 起效通道只有一条：`postCardAction({ action:'router', abilityName:'EntryAbility', params:{ melune_card_action } })`，参数落到 `want.parameters`，由 `EntryAbility.handleCardActionWant()` 执行。`WantAgent.trigger(START_ABILITY)` 被系统以 `caller unfocused` / `caller PERMISSION_DENIED` 拒绝，`FormExtensionContext` 也没有 `startAbility`。
- 判活：App 每 2s 写 `files/melune_app_heartbeat`，`FormBridge` 每 2.5s 随 payload 推 `hb`；卡片点击那一刻比 `Date.now()-hb < 5s`：新鲜走 message（静默、不跳前台），过期走 router（拉起 App 并补执行）。
- 冷启动命令是「握手式」投递：`LaunchIntent.requestCardCommand()` 只在 `cold=true` 时存、20s TTL；Web 侧 `EchoPlayer.addListener('mediaCommand')` 一到，`BridgeDispatcher.maybeFlushCardCommand()` 80ms 后 `emit`，避免命令早于 Web 播放器就绪而丢失。
- 真机：`aa force-stop` 后点主键 → 拉起并接着播；点下一首 → 拉起并切歌（日志 `launch want melune_card_action=playPause -> play cold=true`、`-> next cold=true`）。r64 复测同样成立（22:19，卡片 ▶ → 点击 → App 前台播放「负我不负她」）。

**② 杀进程后图标复位（r64：已能做，但只能「自愈」，不能瞬间）**
- 卡片是**纯数据驱动**：卡片进程里 `setTimeout` 编译期就报 `'setTimeout' can't support form application`；r63 试过用 ArkUI `TextTimer({count:1000}).onTimer()` 当节拍源刷 `@State nowTick` 重算图标，**真机 A/B 实测无效**（22:17 播放中 ⏸ → `aa force-stop` → 6s 后同页仍 ⏸），说明卡片渲染不响应这种自刷新。
- 空闲的 FormExtension 进程里的 `setInterval` 也不触发（`melune_card_clicks.txt` 从无 `app alive -> false`），所以「卡片自己计时发现自己过期」这条路走不通。
- 现在落地的三条修正，按生效速度排序：
  1. **正常退出/从最近任务划掉**：`onWindowStageDestroy()` 先抢一次 `markCardStopped()`，`onDestroy()` 再补一次，直接把 `playing=false` 推下去 → 立刻变 ▶。
  2. **任意一次点击**：`onFormEvent` 里 `appAlive()` 为假即按「停止」推一张新卡 → 这次点击本身就把图标纠正。
  3. **系统硬杀（force-stop / OOM，App 收不到任何回调）**：`FormBridge.scheduleSelfHeal()` 在 App 活着时给每张卡 `formProvider.setFormNextRefreshTime(formId, 5)`（60s 才排一次，避免打断），被杀后到点由系统拉起卡片 `onUpdateForm`，那时心跳已过期，payload 把 `playing` 收敛成 false → 图标回到 ▶，**最迟约 5 分钟自愈**。实测 22:20:47 force-stop 时 `playing=true`，22:26（无人操作）卡片已显示 ▶。
- 结论：**点得动**已经彻底解决；**「杀掉后图标」在正常退出/划掉时是即时的，只有被系统静默硬杀时才需要等下一次刷新（≤5 分钟）或点一下**。这是桌面卡片的数据驱动模型决定的，不是没做。

版本 2.9.0-beta.2 / versionCode 2009035(r60) → 2009036(r61) → 2009037(r62) → 2009038(r63) → **2009039(r64)**，产物 `out/melune-2.9.0-beta.2-r64.hap`。

## 40.5 r65 — 卡面底色按封面取色

用户要求「卡片的底色能否实现封面取色」。华为音乐卡就是这么做的：底色跟着封面主色走。

- **取色在 App 侧做，不在卡片里做**：卡片进程读不到主应用沙箱的图，且卡片是纯数据驱动。`FormBridge.extractTint()` 在封面下载落缓存后，把图缩到 24×24 读 RGBA 像素，丢掉近黑（max<28）/近白（min>232）的像素，按饱和度加权（`k = 1 + sat*2.5`，有彩色权重更高）求平均主色。
- **只保留色相/饱和度，明度强制压暗**：主色 RGB → HSL，明度固定为 top 0.30 / bottom 0.185，饱和度夹在 0.12~0.62。这样不管封面多亮多花，卡面都是深色调 + 白字，歌名永远读得清（华为也是这个路子）。
- **推给卡片**：`payload` 增加 `tintTop`/`tintBot`，卡片 `MeluneCard` 用 `@LocalStorageProp` 接，根 `Stack` 的渐变从固定 `#3D3D3F→#343436` 换成 `[this.tintTop, this.tintBot]`，角度 165。无封面 / 取色未完成时用原深灰兜底。
- **取色结果一起落盘**：`melune_card_state.json` 里多写 `tintTop`/`tintBot`，卡片扩展进程重推 payload 时照用，App 被杀后卡面颜色不会跳回灰色。
- **换歌时序**：封面缓存写完先按「无取色」推一次（新歌名/新封面立刻生效），取色算完再补推一次改底色，两帧内完成。
- 真机验证（22:35）：播放《雨蝶》时 `melune_card_state.json` 里 `tintTop=#575142 / tintBot=#363229`，桌面弥音卡呈暖褐色调，与同屏华为卡（橄榄绿）都是「各自封面的深色调」，白字清晰。

版本 2.9.0-beta.2 / versionCode **2009040(r65)**，产物 `out/melune-2.9.0-beta.2-r65.hap`。

## 40.6 r66 — 卡片播控响应提速 + 线性按压反馈

用户反馈「按下按钮响应时快时慢，希望更快、点击动画更线性自然」。拆成三个原因分别处理：

1. **App 侧推送被节流卡住（主因）**：`FormBridge.push()` 原来对所有变化统一做 900ms 节流，播放/暂停这类「按下去就要有反应」的状态变化也可能被压到近 1s 才推给卡片 —— 这就是「时快时慢」的来源。现在记 `lastPlaying/lastTitle`，这两个一变化直接绕过节流立刻 `flush()`，只有进度/歌词这类高频数据继续走节流。
2. **卡片图标要等数据回来才变**：卡片是数据驱动，点完得等 App 推回真实状态才换图标。新增 `@State optPlaying`（-1 跟数据 / 1 乐观暂停 / 0 乐观播放），点主键时先本地翻图标，手感是即时的；数据回来（`hb` 每 2.5s 一跳，`@Watch('onPulse')`）就交还给真实状态，兜底 1.2s 后强制交还。
3. **点击时的磁盘 I/O 挤在链路上**：`onFormEvent` 原来先 `appAlive()` + 写诊断日志 + `startAliveWatch()` 再 `publish`。现在**先 publish**（这是唯一影响播放器响应的一步），读心跳、写日志、判活全挪到 publish 之后。

**关于按压动画（踩坑）**：卡片环境不支持 `onTouch`（编译期 `'onTouch' can't support form application`），拿不到「按下」这一刻，所以做不了传统的手按下缩小。改为「乐观态驱动的线性缩放脉冲」：点主键 → `scale 1 → 0.9`、图标同步翻转，App 把真实状态推回来 → `scale → 1`，两段都是 `.animation({ duration: 90, curve: Curve.Linear })`。视觉上是「按下去轻轻一缩、确认后弹回」，曲线是线性的。

**真机验证（22:41–22:42）**：
- 点主键 → 卡片日志 `card message playPause alive=true`，走的是静默通道（没跳前台）
- 点击后 0.8s 截图卡片已显示 ⏸（图标不再是「等数据才动」）
- 状态文件 `playing` 翻转实测落在点击后 0.6~0.9s（含 hdc 命令往返 ~0.3s，App 内实际约 0.3~0.5s）
- 缩放动画的中间帧无法用截图取证，只能说明实现方式与参数；按钮命中框（96px）与之前一致，未因加动画变化

版本 2.9.0-beta.2 / versionCode **2009041(r66)**，产物 `out/melune-2.9.0-beta.2-r66.hap`。
