# MELUNE Prism Lab (`v3.0` 原生架构预研原型)

> 本目录位于主仓 `melune-v280-wt/` 外部的独立沙盒，用于验证 **Flutter 3.50 Impeller + `chen08209/prism_ui` (GPL-3.0)** 作为弥音 `v3.0` 下一代原生 UI 底座的可行性、真实 GLSL 液态玻璃折射质感与编译工程链路。

## 目录结构

- `packages/prism_ui/` — 上游开源 GPL-3.0 `chen08209/prism_ui`（FlClash 同源 UI 库，含 `shaders/liquid_glass.frag` 与 `shaders/ink_sparkle.frag`）
- `demo_app/` — 弥音 3 页原生交互原型：
  1. **发现页**：支持点击 4 首不同专辑封面色实时切换整站 HCT 色彩体系，集成 4 档 `ColorStyle`（浸润 / 鲜明 / 柔雾 / 极简）与深浅双色切换；
  2. **播放页**：真 GLSL `LiquidGlass` 悬浮播控胶囊 + 同步歌词预览 + 原生 `Slider` + `showSheet`（iOS 27 双停靠点 `SnapSheet` 零闪烁物理抽屉）；
  3. **Prism 实验台**：`LiquidGlassQuality.ultra / standard` 实时切换、`Switch` 玻璃抬升透镜、`PrismApp(remoteFocus: true)` 电视遥控器焦点适配器说明。

## 本地运行

```powershell
cd c:\develop\EchoMusicplugin\melune-prism-lab\demo_app
C:\develop\flutter\bin\flutter.bat pub get
C:\develop\flutter\bin\flutter.bat test
C:\develop\flutter\bin\flutter.bat run -d windows
```
