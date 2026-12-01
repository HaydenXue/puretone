"""
Teacher-student distillation training script for Melune-Karaoke-Lite.

Expected dataset structure:
  data_dir/
    track_001/
      mixture.wav
      instrumental.wav   (or no_vocals.wav — ground truth from MUSDB18-HQ or pseudo-label from UVR/RoFormer)
    track_002/
      mixture.wav
      instrumental.wav
"""

from __future__ import annotations

import argparse
import os
import random
from pathlib import Path

import numpy as np
import soundfile as sf
import torch
import torch.nn as nn
import torch.nn.functional as F
from torch.utils.data import DataLoader, Dataset
from tqdm import tqdm

from melune_karaoke_lite import (
    DEFAULT_DIM_F,
    DEFAULT_DIM_T,
    DEFAULT_HOP_LENGTH,
    DEFAULT_N_FFT,
    MeluneKaraokeLite,
    ch4_to_istft,
    count_parameters,
    stft_to_4ch,
)

SAMPLE_RATE = 44100
CHUNK_SAMPLES = (DEFAULT_DIM_T - 1) * DEFAULT_HOP_LENGTH  # ~6.0s per training crop


class PairedStemDataset(Dataset):
    def __init__(self, root_dir: Path, crops_per_track: int = 16) -> None:
        self.pairs: list[tuple[Path, Path]] = []
        for subdir in sorted(root_dir.iterdir()):
            if not subdir.is_dir():
                continue
            mix = subdir / "mixture.wav"
            inst = subdir / "instrumental.wav"
            if not inst.is_file():
                inst = subdir / "no_vocals.wav"
            if mix.is_file() and inst.is_file():
                self.pairs.append((mix, inst))
        if not self.pairs:
            raise FileNotFoundError(
                f"No valid (mixture.wav, instrumental.wav) subdirectories found under {root_dir}"
            )
        self.crops_per_track = crops_per_track

    def __len__(self) -> int:
        return len(self.pairs) * self.crops_per_track

    def __getitem__(self, idx: int) -> tuple[torch.Tensor, torch.Tensor]:
        mix_path, inst_path = self.pairs[idx % len(self.pairs)]
        info = sf.info(str(mix_path))
        total_frames = info.frames
        if total_frames > CHUNK_SAMPLES + 1:
            start = random.randint(0, total_frames - CHUNK_SAMPLES - 1)
            mix_np, _ = sf.read(str(mix_path), start=start, frames=CHUNK_SAMPLES, dtype="float32", always_2d=True)
            inst_np, _ = sf.read(str(inst_path), start=start, frames=CHUNK_SAMPLES, dtype="float32", always_2d=True)
        else:
            mix_np, _ = sf.read(str(mix_path), dtype="float32", always_2d=True)
            inst_np, _ = sf.read(str(inst_path), dtype="float32", always_2d=True)

        mix_np = self._to_stereo_padded(mix_np)
        inst_np = self._to_stereo_padded(inst_np)

        # Gentle random gain augmentation to prevent loudness overfitting
        gain = random.uniform(0.7, 1.15)
        if random.random() < 0.5:
            # Random stereo L/R flip
            mix_np = mix_np[:, ::-1].copy()
            inst_np = inst_np[:, ::-1].copy()

        mix_t = torch.from_numpy(mix_np.T * gain)
        inst_t = torch.from_numpy(inst_np.T * gain)
        return mix_t, inst_t

    @staticmethod
    def _to_stereo_padded(arr: np.ndarray) -> np.ndarray:
        if arr.shape[1] == 1:
            arr = np.repeat(arr, 2, axis=1)
        elif arr.shape[1] > 2:
            arr = arr[:, :2]
        if arr.shape[0] < CHUNK_SAMPLES:
            pad = CHUNK_SAMPLES - arr.shape[0]
            arr = np.pad(arr, ((0, pad), (0, 0)), mode="constant")
        elif arr.shape[0] > CHUNK_SAMPLES:
            arr = arr[:CHUNK_SAMPLES]
        return arr


class MultiResStftLoss(nn.Module):
    def __init__(self) -> None:
        super().__init__()
        self.fft_sizes = [512, 1024, 2048]

    def forward(self, pred_wave: torch.Tensor, target_wave: torch.Tensor) -> torch.Tensor:
        loss = torch.zeros((), device=pred_wave.device)
        b, ch, _ = pred_wave.shape
        pw = pred_wave.reshape(b * ch, -1)
        tw = target_wave.reshape(b * ch, -1)
        for n_fft in self.fft_sizes:
            win = torch.hann_window(n_fft, device=pred_wave.device, dtype=pred_wave.dtype)
            hop = n_fft // 4
            p_mag = torch.stft(pw, n_fft=n_fft, hop_length=hop, window=win, return_complex=True).abs()
            t_mag = torch.stft(tw, n_fft=n_fft, hop_length=hop, window=win, return_complex=True).abs()
            sc = torch.norm(t_mag - p_mag, p="fro") / (torch.norm(t_mag, p="fro") + 1e-6)
            log_l1 = F.l1_loss(torch.log(t_mag + 1e-5), torch.log(p_mag + 1e-5))
            loss = loss + 0.5 * (sc + log_l1)
        return loss / len(self.fft_sizes)


def train(args: argparse.Namespace) -> None:
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    dataset = PairedStemDataset(Path(args.data_dir), crops_per_track=args.crops_per_track)
    loader = DataLoader(
        dataset,
        batch_size=args.batch_size,
        shuffle=True,
        num_workers=min(4, os.cpu_count() or 0),
        pin_memory=torch.cuda.is_available(),
    )

    model = MeluneKaraokeLite(base_channels=args.base_channels).to(device)
    print(f"[Melune-Karaoke-Lite] Device={device}, Params={count_parameters(model):,}, Tracks={len(dataset.pairs)}")

    optimizer = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-4)
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=args.epochs, eta_min=args.lr * 0.05)
    scaler = torch.amp.GradScaler("cuda", enabled=bool(args.amp and device.type == "cuda"))
    mrstft = MultiResStftLoss().to(device)

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    best_loss = float("inf")
    start_epoch = 1

    if args.resume and Path(args.resume).is_file():
        ckpt = torch.load(args.resume, map_location=device)
        model.load_state_dict(ckpt["model"])
        optimizer.load_state_dict(ckpt["optimizer"])
        start_epoch = ckpt.get("epoch", 0) + 1
        best_loss = ckpt.get("best_loss", best_loss)
        print(f"Resumed from epoch {start_epoch - 1} (best_loss={best_loss:.4f})")

    for epoch in range(start_epoch, args.epochs + 1):
        model.train()
        running = 0.0
        pbar = tqdm(loader, desc=f"Epoch {epoch}/{args.epochs}")
        for mix_wave, inst_wave in pbar:
            mix_wave = mix_wave.to(device, non_blocking=True)
            inst_wave = inst_wave.to(device, non_blocking=True)

            mix_spec = stft_to_4ch(mix_wave)
            inst_spec = stft_to_4ch(inst_wave)
            if mix_spec.shape[-1] > DEFAULT_DIM_T:
                mix_spec = mix_spec[:, :, :DEFAULT_DIM_F, :DEFAULT_DIM_T]
                inst_spec = inst_spec[:, :, :DEFAULT_DIM_F, :DEFAULT_DIM_T]

            optimizer.zero_grad(set_to_none=True)
            with torch.amp.autocast("cuda", enabled=bool(args.amp and device.type == "cuda")):
                pred_spec = model(mix_spec)
                spec_l1 = F.l1_loss(pred_spec, inst_spec)
                pred_wave = ch4_to_istft(pred_spec, length=CHUNK_SAMPLES)
                wave_l1 = F.l1_loss(pred_wave, inst_wave[:, :, : pred_wave.shape[-1]])
                stft_loss = mrstft(pred_wave, inst_wave[:, :, : pred_wave.shape[-1]])
                loss = spec_l1 + 0.8 * wave_l1 + 0.35 * stft_loss

            scaler.scale(loss).backward()
            scaler.step(optimizer)
            scaler.update()

            running += float(loss.detach())
            pbar.set_postfix(loss=f"{loss.item():.4f}")

        scheduler.step()
        avg_loss = running / max(1, len(loader))
        print(f"Epoch {epoch} avg_loss={avg_loss:.4f}")
        state = {
            "epoch": epoch,
            "model": model.state_dict(),
            "optimizer": optimizer.state_dict(),
            "best_loss": min(best_loss, avg_loss),
            "base_channels": args.base_channels,
        }
        torch.save(state, out_dir / "last_melune_karaoke_lite.pt")
        if avg_loss < best_loss:
            best_loss = avg_loss
            torch.save(state, out_dir / "best_melune_karaoke_lite.pt")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Train Melune-Karaoke-Lite via teacher-student distillation.")
    p.add_argument("--data-dir", required=True, help="Directory with track subfolders (mixture.wav + instrumental.wav)")
    p.add_argument("--out-dir", default="./checkpoints", help="Checkpoint output directory")
    p.add_argument("--epochs", type=int, default=40)
    p.add_argument("--batch-size", type=int, default=4)
    p.add_argument("--crops-per-track", type=int, default=16)
    p.add_argument("--base-channels", type=int, default=24)
    p.add_argument("--lr", type=float, default=4e-4)
    p.add_argument("--amp", action="store_true", help="Enable FP16 mixed-precision training on CUDA")
    p.add_argument("--resume", default="", help="Optional path to checkpoint to resume")
    return p.parse_args()


if __name__ == "__main__":
    train(parse_args())
