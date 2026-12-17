# 弥音 · MELUNE — iOS & iPadOS 零门槛安装指南

> **通用安装包说明**：弥音 iOS 版为单一通用 `.ipa`（原生同时支持 **iPhone** 与 **iPad**，系统要求 **iOS / iPadOS 15.0+**）。在 iPad 横屏/分屏下会自动展开原生液态玻璃双栏，并支持妙控键盘快捷键（`Space` 播放/暂停、`⌘F` 搜索、`⌘← / ⌘→` 切歌、`Esc` 关闭浮层）。

---

## 🚀 方式一：打开「一键安装中心」直接唤起（最推荐）

在 iPhone / iPad 的 **Safari 浏览器** 打开：

- 🌐 **一键安装页**：[`docs/ios-install.html`](ios-install.html)（或 GitHub Pages / 镜像页）
- 📦 **官方软件源地址**（一次添加，后续自动检测新版一键更新）：
  ```text
  https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json
  ```

---

## 📱 按你的设备选择最省心的方案

### 1. SideStore（推荐 · 全 iOS / iPadOS 15–26 通用 · 手机端无线续签）
适合**绝大多数未越狱用户**：仅首次需要用电脑安装 SideStore，之后**永久无需再连电脑**，手机连 Wi-Fi 即可自动续签与升级弥音。

1. 在电脑安装并初始化 [SideStore](https://sidestore.io/)（全程向导约 3 分钟）。
2. 在手机/iPad 打开「设置 → 隐私与安全性 → 开发者模式」并重启开启。
3. 在手机 Safari 点开弥音一键安装页，点击 **「导入 SideStore」**（或在 SideStore → Sources → 右上角 `+` 粘贴上方官方源地址）。
4. 搜索 **弥音 · MELUNE** 点击安装即可；后续我们每次发版，SideStore 都会自动提示一键覆盖升级。

### 2. 巨魔商店 TrollStore（永久免续签 · 零电脑）
适合已安装 TrollStore 的设备（支持 iOS 14.0 – 17.0）：

- 在 Safari 打开一键安装页点击 **「一键呼起 TrollStore 安装」**，或直接下载 GitHub Releases 里的 `MELUNE-v*-iOS-Unsigned.ipa` 分享到 TrollStore 即可永久使用。

### 3. 轻松签 ESign / Feather / KSign（个人自签证书）
- 在 App 的「软件源 / Repos」中粘贴上方官方源链接 `altstore-source.json`，即可一键签名安装与在线更新。

### 4. Sideloadly / 爱思助手（电脑数据线直装，最直接）
1. 前往 [GitHub Releases](https://github.com/HaydenXue/puretone/releases) 下载最新的 `MELUNE-v*-iOS-Unsigned.ipa`。
2. 电脑打开 **Sideloadly**（Windows / macOS 均免费），数据线连接 iPhone / iPad，拖入 `.ipa` 并输入 Apple ID 点击 **Start**。
3. 安装完成后，在 iPhone / iPad 打开「设置 → 通用 → VPN 与设备管理」，点击你的 Apple ID 证书选择 **「信任」** 即可打开畅听！

---

## ❓ 常见问题

- **为什么提示「未受信任的开发者」？**
  使用免费 Apple ID 自签后，首次打开需前往「设置 → 通用 → VPN 与设备管理」点一次「信任」。
- **为什么提示「需要开启开发者模式」？**
  iOS 16+ 要求在「设置 → 隐私与安全性 → 开发者模式」打开开关并重启一次设备。
- **7 天到期了怎么办？数据会丢吗？**
  - 使用 **SideStore**：无需电脑，手机内点一下刷新即可续期 7 天（也可配置快捷指令自动续签）。
  - 使用 **Sideloadly**：第 7 天插上电脑再点一次 Start 覆盖签名，**所有登录态、歌单与设置均完整保留**。
- **macOS 用户提示「已损坏，无法打开」怎么办？**
  因开源项目暂无 Apple \$99/年 公证签名，将 `MELUNE.app` 拖入「应用程序」后，在「终端」执行一行解除隔离属性即可正常运行：
  ```bash
  xattr -cr /Applications/MELUNE.app
  ```
