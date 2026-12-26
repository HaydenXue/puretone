# Android 局域网音频投放

当前实现覆盖协议验证、直链投放和播放队列联动（Phase 0–2）。入口位于 Android 7.0 及以上版本的手机、平板播放页。

## 如何使用

1. 让手机和支持 DLNA / UPnP 的播放设备接入同一局域网，打开正在播放的在线曲目。
2. 在播放页打开音效面板，选择「响度与过渡」中的「局域网 DLNA 音频投放」，再选择音箱或电视。平板布局也可直接点击投放图标。如果路由器限制组播，可输入设备的局域网 IPv4 地址单独搜索。
3. 使用播放页或系统媒体控件暂停、继续、切歌和拖动进度。点击设备名称可以调节设备音量或断开投放。

设备需要直接访问音源。投放会把音频链接和曲目信息交给接收设备，链接可能包含临时访问凭据。只应选择受信任的设备和网络。

## 行为和限制

- 支持可直连的 MP3、AAC、M4A 和 FLAC 音源。实际播放、定位和音量能力取决于设备。需要额外请求头的音源、本地文件和离线缓存无法直接投放。试听限制仍然有效。
- 首次连接失败时保留本机播放。切歌经接收端确认后才更新当前曲目。手动切歌失败时保留原队列位置，自动续播只会尝试有限数量的候选曲目。
- 投放期间由设备解码和播放。本机均衡器、空间音效、响度均衡和淡入淡出不参与远端播放。改变设备音量不会修改本机音量设置。
- 断开或失联时按最近确认的曲目、进度和播放状态恢复本机播放。已暂停的曲目保持暂停。睡眠定时优先于自动续播和单曲循环。

## 代码与验证

| 模块 | 职责 |
| --- | --- |
| [UPnPCast](../../android/upnpcast/README.md) | SSDP 发现、设备描述解析、AVTransport 和 RenderingControl。设备描述和控制端点限定在响应设备的局域网地址。 |
| [DlnaCastController](../../android/app/src/main/java/com/xhd2005/puretone/player/DlnaCastController.kt) | 验证音源、串行执行控制命令、丢弃过期轮询结果、识别播放结束和设备失联。 |
| [EchoPlaybackService](../../android/app/src/main/java/com/xhd2005/puretone/player/EchoPlaybackService.kt) | 路由系统媒体命令、同步媒体信息、暂停及恢复本机音轨。 |
| [播放器状态](../../src/stores/player.ts) | 选择音源、管理队列、同步歌词和播放进度。 |

局域网明文请求通过受限的 HTTP 客户端发送。该客户端将专用域名绑定到已验证的私有或链路本地 IPv4 地址，保留设备的 Host 请求头，禁用代理和重定向。应用的默认明文策略保持关闭。

在仓库根目录运行 `pnpm typecheck`、`pnpm test` 和 `pnpm build`。同步 Android 依赖后，在 `android/` 目录运行以下检查。

```sh
./gradlew :upnpcast:testDebugUnitTest :upnpcast:lintDebug :app:testMobileDebugUnitTest :app:testTvDebugUnitTest :app:assembleMobileDebug :app:assembleTvDebug
```

联调建议覆盖设备自动发现与手动搜索、暂停后定位、快速连切、曲终续播、设备失联，以及断开后恢复同一首歌或已切换的曲目。提交问题时请隐去音源链接、设备标识和网络地址。
