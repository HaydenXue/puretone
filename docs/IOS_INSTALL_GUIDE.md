# 弥音 · MELUNE — iOS / iPadOS 自签安装与 macOS 保姆级全攻略（v2.8.6）

> **先说结论（30 秒读懂）**：
> - **什么是「自签（侧载 / Sideload）」？** 弥音是永久免费、无广告的 GPL-3.0 开源播放器，未上架 App Store；iOS 允许你用自己的免费 Apple ID 给官方开源构建出来的 `.ipa` 签一份「个人开发者临时证书」安装到自己的 iPhone / iPad 上，**无需越狱，不破坏系统完整性**。
> - **安全吗？会不会封号？** 所有 `.ipa` 均由 GitHub Actions 从公开源码自动编译并附带 SHA-256 校验，可随时审计。Apple ID 仅直接与苹果官方服务器完成签名通信；如果心理上更踏实，也可以随手注册一个**免费备用 Apple ID** 专门用来签名。
> - **iPhone 和 iPad 是一个安装包吗？** 是的！单一通用 `.ipa` 原生同时适配 **iPhone 与 iPad（iOS / iPadOS 15.0+）**。iPad 横屏/分屏会自动展开液态玻璃双栏，并支持妙控键盘快捷键（`Space` 播放/暂停、`⌘F` 搜索、`⌘← / ⌘→` 切歌、`Esc` 关闭浮层）。

---

## 一、快速选型：5 种方案怎么选？（一图看懂）

| 方案 | 适用系统 | 是否需要电脑 | 有效期 / 续签方式 | 免费号 3 应用限制 | 推荐指数 |
| --- | --- | --- | --- | --- | --- |
| **1. SideStore + StosVPN** | **iOS / iPadOS 15 – 26 全部版本** | 仅**首次**需连电脑 3 分钟 | **手机端 Wi-Fi 无线续签**（配快捷指令自动续，彻底无感） | 占 1 个槽位（SideStore + 弥音共 2 个） | ⭐⭐⭐⭐⭐ **绝大多数人首选** |
| **2. Sideloadly** | **iOS / iPadOS 15 – 26 全部版本** | 电脑拖入直装（支持局域网 Wi-Fi 自动续签） | 每 7 天同 Wi-Fi 下自动续签，免插线 | 占 1 个槽位（最多装 3 个） | ⭐⭐⭐⭐ **不想装商店、有常用电脑首选** |
| **3. LiveContainer + SideStore** | iOS / iPadOS 16 – 26 | 仅首次配合 SideStore 安装 | 跟随 SideStore 无线续签 | **突破 3 应用上限**（容器内无限装 IPA） | ⭐⭐⭐⭐ **爱折腾多款侧载 App 必看** |
| **4. 巨魔商店 TrollStore** | iOS 14.0 – 17.0（特定系统漏洞） | **零电脑** | **永久有效，永不过期** | **无任何限制** | ⭐⭐⭐⭐⭐ **老系统已装巨魔直接无脑冲** |
| **5. 轻松签 ESign / Feather / 个人证书** | 全版本 | **零电脑**（已有 `.p12` 个人证书） | 跟随证书有效期（通常 1 年免续签） | **无限制** | ⭐⭐⭐⭐ **已有个人证书用户首选** |

---

## 二、官方软件源与安装包直链

在支持软件源的签名工具（SideStore / AltStore / Feather / ESign / KSign）中，**只需添加一次下方官方源地址**，以后弥音每次发新版都会自动提示一键无损覆盖升级：

- 🌐 **Safari 一键安装中心**：[`docs/ios-install.html`](ios-install.html)
- 📦 **官方软件源（国内 CDN 加速，推荐）**：
  ```text
  https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json
  ```
- 📦 **官方软件源（GitHub 原始直链，备用）**：
  ```text
  https://raw.githubusercontent.com/HaydenXue/puretone/updates/altstore-source.json
  ```
- 📥 **手动下载最新 `.ipa` 安装包**：前往 [GitHub Releases (`ios-v2.8.6`)](https://github.com/HaydenXue/puretone/releases/tag/ios-v2.8.6) 下载 `MELUNE-v2.8.6-iOS-Unsigned.ipa`。

---

## 三、方案一（最推荐）：SideStore + StosVPN 手机端无线自动续签

> **核心优势**：只有**第 1 次**需要用电脑把 SideStore 装进手机；装好后**永久告别电脑和数据线**，以后打开 Wi-Fi 在手机上点一下（甚至让 iOS 快捷指令每 5 天自动点）即可续签与升级弥音。

### 准备工作（避坑必看！）
1. **Windows 电脑最重要避坑**：
   - 务必从**苹果官网**下载安装经典桌面版 **iTunes** 与 **iCloud**，**千万不要从 Microsoft Store（微软商店）安装**！如果之前装过微软商店版，请先彻底卸载再装官网版：
     - iTunes 官网 64 位直链：`https://www.apple.com/itunes/download/win64`
     - iCloud 官网桌面版直链：`https://updates.cdn-apple.com/2020/windows/001-39935-20200911-1A70AA56-F448-11EA-8CC0-99D41950005E/iCloudSetup.exe`
   - 安装完重启一次电脑，登录 iCloud 一次让后台服务初始化。
2. **macOS 电脑**：系统自带设备驱动，无需额外装 iTunes/iCloud。
3. 准备一根支持数据传输的线连接 iPhone / iPad，手机弹出「要信任此电脑吗？」时点 **信任** 并输入锁屏密码。

### 第 1 步：用 AltServer 首次把 SideStore 装入手机
1. 前往 SideStore 官网 [sidestore.io](https://sidestore.io/)，按官网指南下载 **AltServer** 和最新 **`SideStore.ipa`**。
2. 启动 AltServer：
   - **Windows**：在右下角系统托盘找到菱形 AltServer 图标，**按住键盘 `Shift` 键不放再左键单击图标** → 选择 **「Sideload .ipa…」** → 选你的设备 → 选中刚下载的 `SideStore.ipa`。
   - **macOS**：在顶部菜单栏点击 AltServer 图标，**按住 `Option (⌥)` 键** → **「Sideload .ipa…」** → 选择设备与 `SideStore.ipa`。
3. 输入你的 Apple ID（或备用免费 Apple ID）与密码，收到 6 位双重验证码后填进去，等待约 20 秒提示安装成功，桌面会出现 **SideStore** 图标。

### 第 2 步：信任证书 + 开启「开发者模式」
1. 打开手机 **设置 → 通用 → VPN 与设备管理** → 点开你的 Apple ID 开发者账号 → 点 **「信任」**。
2. （iOS 16 及以上必须）打开 **设置 → 隐私与安全性** → 滑到最底部找到 **「开发者模式」** → 打开开关 → 按提示**重启手机** → 重启后输入密码二次确认开启。
   - <sub>💡 **找不到「开发者模式」？** 苹果规定只有先装了至少一个侧载 App（如 SideStore），这个菜单才会显示出来！</sub>

### 第 3 步：生成配对文件 & 安装本地回路 VPN（StosVPN）
1. 在电脑下载 SideStore 官方配对工具 **idevice_pair / JitterbugPair**（SideStore 官网安装页提供 Windows / macOS 一键版），数据线连着手机双击运行，自动生成一个 `.mobiledevicepairing` 文件。
2. 把这个配对文件通过隔空投送 / 微信文件传输助手 / iCloud 发到手机「文件」App 里。
3. 在手机 **App Store** 搜索并免费安装 **StosVPN**（或使用 WireGuard 导入 SideStore 官方配置）。
   - <sub>🛡️ **隐私说明**：StosVPN 是纯本地回环（Loopback）虚拟网卡，**不是翻墙软件，也不会把任何流量发给外部服务器**，它仅仅用于欺骗 iOS 系统在手机本地完成签名握手。</sub>
4. 打开 **StosVPN** 点一下开关连接（仅在签名/刷新弥音的那 10 秒钟需要开启，平时听歌完全可以关掉！）。

### 第 4 步：导入弥音官方源并安装 MELUNE
1. 打开手机上的 **SideStore** → 首次弹出提示时选择刚才传到手机的 `.mobiledevicepairing` 配对文件，并在 Settings 登录同一个 Apple ID。
2. 切到 **Sources（软件源）** → 点右上角 **`+`** → 粘贴弥音官方源地址：
   ```text
   https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json
   ```
   （也可以直接在 Safari 打开 [`docs/ios-install.html`](ios-install.html) 点 **「导入 SideStore」** 自动跳转添加！）
3. 点进 **弥音 · MELUNE** → 点击 **FREE / 获取**，等待进度条走完，回到桌面就能畅听啦！
4. 以后弥音每次发布新版（如 `v2.8.6` → `v2.8.7`），只需打开 StosVPN → 进 SideStore → **My Apps → 点一下「Update」** 即可无缝保留全部数据覆盖升级。

### 第 5 步（强烈推荐）：配置「快捷指令」每 5 天自动续签，彻底无感！
免费 Apple ID 证书有效期为 **7 天**，用系统自带的 **快捷指令（Shortcuts）** 只需 1 分钟即可实现全自动续签，再也不用担心第 8 天打不开：
1. 打开手机自带的 **「快捷指令」** App → 切到底部 **「自动化」** → 点右上角 **`+`** → 选择 **「特定时间」**（比如每天上午 10:00，设为「立即运行」、关闭「运行时通知」）。
2. 添加以下 3 个动作：
   - 动作 1：搜索 `StosVPN` → 选择 **「Connect VPN / 连接 StosVPN」**
   - 动作 2：搜索 `等待` → 设置 **3 秒**
   - 动作 3：搜索 `SideStore` → 选择 **「Refresh All Apps / 刷新所有应用」**
   - 动作 4（可选）：再次调用 StosVPN **「Disconnect VPN」**
3. 以后只要你手机连着 Wi-Fi，后台就会自动保持证书常新，真正做到**零感知永久使用**！

---

## 四、方案二：Sideloadly 电脑直装（不用装任何第三方商店）

如果你平时常开电脑，不想折腾 SideStore 配对文件，**Sideloadly** 是最简单粗暴的方案（支持 Windows & macOS，且配对一次后支持**同 Wi-Fi 自动续签免插线**）：

1. 前往 [sideloadly.io](https://sideloadly.io/) 下载安装 **Sideloadly**（Windows 同样必须先装**苹果官网版 iTunes + iCloud**，非微软商店版！）。
2. 前往 [GitHub Releases](https://github.com/HaydenXue/puretone/releases/tag/ios-v2.8.6) 下载最新的 `MELUNE-v2.8.6-iOS-Unsigned.ipa`。
3. 数据线连接 iPhone / iPad，在手机上点「信任此电脑」。
4. 打开 Sideloadly：
   - 把 `.ipa` 文件拖进左侧大图标；
   - `Apple ID` 栏填入你的 Apple ID（或备用号）；
   - 建议勾上界面上的 **Wi-Fi 自动刷新（Auto Refresh）**，以后电脑和手机在同一 Wi-Fi 下会自动帮你续签，不必每周插线；
   - 点击 **Start**，输入密码及苹果 6 位双重验证码，等进度条显示 **Done** 即安装成功！
5. 在手机执行 **设置 → 通用 → VPN 与设备管理 → 信任证书**，并在 **设置 → 隐私与安全性 → 开发者模式** 开启重启，即可打开弥音。

---

## 五、方案三：突破 3 应用上限 — LiveContainer + SideStore

苹果免费个人账号同一台设备最多同时激活 **3 个侧载 App**（装了 SideStore + 弥音后只剩 1 个空位）。如果你还要装很多其他侧载 App，可以用开源项目 **LiveContainer**：
1. 在 SideStore 的软件源中安装 [LiveContainer](https://github.com/LiveContainer/LiveContainer)（只占 1 个槽位）。
2. 下载 `MELUNE-v2.8.6-iOS-Unsigned.ipa` 导入 LiveContainer 内部运行，且支持创建桌面独立快捷图标。
3. 以后只需续签 SideStore 和 LiveContainer 这 2 个壳，里面装多少个 IPA 都**不再受 3 个应用和 10 个 App ID 限制**！

---

## 六、方案四：巨魔商店 TrollStore（永久免续签）

适用于 **iOS / iPadOS 14.0 – 17.0** 且已安装 TrollStore 的设备：
- **方式 A**：在 Safari 打开 [`docs/ios-install.html`](ios-install.html)，点击 **「一键呼起 TrollStore 安装」**。
- **方式 B**：直接下载 GitHub Releases 里的 `MELUNE-v2.8.6-iOS-Unsigned.ipa`，点「共享 → TrollStore」即刻永久安装，永不过期、不占槽位。

---

## 七、方案五：轻松签 ESign / Feather / KSign（个人自签证书）

如果你已有自己的 Apple 开发者 `.p12` 个人证书与 `.mobileprovision` 描述文件（或正规 1 年期个人签名证书）：
1. 在 **Feather / ESign / KSign** 的「软件源（Repos）」页面点右上角 `+`，粘贴弥音官方源地址：
   ```text
   https://cdn.jsdelivr.net/gh/HaydenXue/puretone@updates/altstore-source.json
   ```
2. 即可像应用商店一样直接点击签名安装与一键检测新版更新。
3. <sub>⚠️ **避坑提醒**：切勿轻信不明渠道贩卖的廉价「共享企业证书」，极易短时间被苹果集体吊销导致 App 闪退；也请勿从非 GitHub 渠道付费购买弥音安装包。</sub>

---

## 八、🍎 macOS 安装与「已损坏，无法打开」解决教程

1. 前往 [GitHub Releases (`macos-v2.8.6`)](https://github.com/HaydenXue/puretone/releases/tag/macos-v2.8.6) 按芯片选择安装包：
   - **M1 / M2 / M3 / M4 芯片 Mac** → 下载 **`arm64`（Apple Silicon）** `.dmg`
   - **旧款 Intel 芯片 Mac** → 下载 **`x86_64`（Intel）** `.dmg`
   - <sub>💡 不确定自己的芯片？点屏幕左上角 🍎 苹果图标 → **关于本机**，看「芯片 / 处理器」一栏即可确认。</sub>
2. 双击 `.dmg`，将 **MELUNE.app** 拖入右侧 **Applications（应用程序）** 文件夹。
3. **解决「“MELUNE”已损坏，无法打开 / 无法验证开发者」**：
   - 因独立开源项目未购买苹果 \$99/年 公证签名，macOS Gatekeeper 默认会给从网络下载的应用加上隔离标记（并非文件真的损坏！）。
   - 打开系统自带的 **「终端（Terminal）」**（按 `⌘ + Space` 搜 `终端`），粘贴下面这一行命令按回车即可瞬间解决：
     ```bash
     xattr -cr /Applications/MELUNE.app
     ```
   - 随后双击启动盘里的 **MELUNE** 即可正常打开（若仍提示未识别开发者，可在 **系统设置 → 隐私与安全性** 底部点击 **「仍要打开」**）。

---

## 九、8 大高频报错排查 FAQ

| 常见提示 / 问题 | 原因与一步解法 |
| --- | --- |
| **1. 「未受信任的开发者」** | 前往 **设置 → 通用 → VPN 与设备管理**，点击你的 Apple ID 证书 → 点 **信任**。 |
| **2. 「需要开发者模式」，但在设置里找不到该菜单** | 必须**先通过 SideStore / Sideloadly 安装至少一个侧载 App** 后，再去 **设置 → 隐私与安全性** 拉到最底部才会出现「开发者模式」，开启并重启设备一次即可。 |
| **3. SideStore 刷新时提示 `Cannot connect to server` / `Anisette Error`** | ① 确认 **StosVPN 已打开连接**；② 在 SideStore → Settings → **Anisette Server** 切换另一个可用节点重试；③ 确认没有同时开启其他占用 VPN 槽位的代理软件（先暂停代理 10 秒，签完再开）。 |
| **4. 提示 `Maximum number of apps for free development profiles has been reached`** | 免费 Apple ID 同设备最多激活 **3 个**侧载 App。请先在 SideStore 里停用（Deactivate）不常用的侧载 App，或参考上方「方案三 LiveContainer」。 |
| **5. 提示 `Max 10 App IDs`** | 免费账号每 7 天最多注册 10 个 App ID。弥音本体仅占 1 个主 ID；等待旧过期 ID 满 7 天自动释放，或改用 SideStore + LiveContainer。 |
| **6. Windows 端 AltServer / Sideloadly 识别不到 iPhone** | 99% 是因为装了**微软商店版** iTunes/iCloud！卸载商店版，改用本文第三节提供的**苹果官网安装包**并重启电脑即可立刻识别。 |
| **7. 7 天到期点开弥音秒闪退，歌单和登录数据会丢吗？** | **绝对不会丢！** 千万不要卸载重装！直接打开 StosVPN 在 SideStore 点一下刷新（或用 Sideloadly 原位再点一次 Start 覆盖重签），所有登录态、歌单、本地缓存、插件与设置 **100% 完整保留**。 |
| **8. 还是卡住了怎么办？** | 欢迎带着报错截图来官方 QQ 交流群 **`1136216873`** 提问，群里很多果粉伙伴一起帮你排查，也可以在 [GitHub Issues](https://github.com/HaydenXue/puretone/issues) 反馈！ |
