# MELUNE-Karaoke-Lite 端侧自研轻量伴奏模型训练脚手架

本目录提供一套可复现的 **PyTorch 教师-学生知识蒸馏 → FP16/INT8 ONNX 导出** 脚手架，生成的 `.onnx` 模型**直接兼容 MELUNE Android 端侧 `OnnxVocalSeparator` 推理契约**（`[1, 4, 2048, 256]`, `n_fft=4096`, `hop=1024`, `44.1 kHz`），可通过「伴唱消音插件 → 导入自研 / 本地 .onnx 模型」免改 APK 即插即用。

---

## 一、快速评估：成本、耗时与音质预期

| 方案 | 推荐硬件 | 约耗时 | 产出体积 | 预期伴奏质量 |
| :--- | :--- | :--- | :--- | :--- |
| **方案 1（最快）：直接量化开源 UVR `.onnx`** | 任意 CPU | `< 1 分钟` | `~14 MB` (FP16) | 接近原版 `UVR_MDXNET_KARA` |
| **方案 2：用教师模型蒸馏训练 `Melune-Karaoke-Lite`** | `RTX 3060/4060` 或免费 **Colab / Kaggle T4** | 100–300 首歌约 `6–12 小时` | `~3.8–6 MB` (FP16 / INT8) | 明显优于无模型实时 STFT，端侧推理快 2–3×；极端复杂和声略逊于 150 MB 级 RoFormer 教师 |

> 说明：端侧离线小模型**无法在不训练/不准备音频数据前提下零成本凭空达到云端大模型音质**；如果您只是想先体验更小的端侧 AI 模型，优先推荐下方的「方案 1：30 秒压缩现有 `.onnx`」。

---

## 二、方案 1：压缩现有 UVR `.onnx` 模型（最快上手）

```bash
pip install -r requirements.txt
python export_and_quantize_onnx.py \
  --quantize-existing UVR_MDXNET_KARA.onnx \
  --output uvr_kara_fp16.onnx \
  --fp16
```

然后将生成的 `uvr_kara_fp16.onnx` 发送到手机，在 **伴唱消音插件 → 导入自研 / 本地 `.onnx` 模型** 中选中即可（文件大小由 28.3 MB 减半至约 14 MB，MELUNE 会自动识别并匹配张量规格）。

---

## 三、方案 2：从零蒸馏训练 `Melune-Karaoke-Lite`（~1.8M 参数）

### 1. 准备数据（推荐先从 100–300 首高质量立体声歌曲起步）
可使用公开数据集 [MUSDB18-HQ](https://sigsep.github.io/datasets/musdb.html)，或使用 PC 端教师模型（如 `audio-separator` / BS-RoFormer / UVR）为自己曲库生成 `(mixture.wav, instrumental.wav)` 配对文件：

```text
dataset/
├── song_001/
│   ├── mixture.wav         # 44.1 kHz 立体声原曲
│   └── instrumental.wav    # 44.1 kHz 立体声教师伴奏真值（或 no_vocals.wav）
├── song_002/
│   ├── mixture.wav
│   └── instrumental.wav
```

### 2. 启动蒸馏训练（支持 AMP 混合精度）

```bash
python train_distill.py \
  --data-dir ./dataset \
  --out-dir ./checkpoints \
  --epochs 40 \
  --batch-size 4 \
  --amp
```

### 3. 导出为手机端极小 `.onnx`

```bash
python export_and_quantize_onnx.py \
  --checkpoint ./checkpoints/best_melune_karaoke_lite.pt \
  --output ./melune_karaoke_lite_fp16.onnx \
  --fp16
```

脚本会自动用 `onnxruntime` 验证输入输出张量形状 `[1, 4, 2048, 256]` 并输出模型大小与尾段 MD5。
