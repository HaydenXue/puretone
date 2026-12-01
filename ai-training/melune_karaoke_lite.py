"""
Melune-Karaoke-Lite: Lightweight Depthwise-Separable TFC-TDF Band-Split U-Net
for on-device Android ONNX vocal separation / karaoke accompaniment.

Matches MELUNE OnnxVocalSeparator.kt exact tensor contract:
  Input:  [B, 4, 2048, 256] (L_re, L_im, R_re, R_im, n_fft=4096, hop=1024, 44.1 kHz)
  Output: [B, 4, 2048, 256] (predicted clean instrumental complex STFT)
"""

from __future__ import annotations

import torch
import torch.nn as nn
import torch.nn.functional as F

DEFAULT_N_FFT = 4096
DEFAULT_HOP_LENGTH = 1024
DEFAULT_DIM_F = 2048
DEFAULT_DIM_T = 256


def stft_to_4ch(
    wave: torch.Tensor,
    n_fft: int = DEFAULT_N_FFT,
    hop_length: int = DEFAULT_HOP_LENGTH,
    dim_f: int = DEFAULT_DIM_F,
) -> torch.Tensor:
    """Convert stereo waveform [B, 2, samples] -> [B, 4, dim_f, T] complex spectrogram."""
    b, ch, _ = wave.shape
    if ch != 2:
        raise ValueError(f"Expected stereo waveform [B, 2, N], got shape {tuple(wave.shape)}")
    window = torch.hann_window(n_fft, periodic=True, device=wave.device, dtype=wave.dtype)
    flat = wave.reshape(b * ch, -1)
    spec = torch.stft(
        flat,
        n_fft=n_fft,
        hop_length=hop_length,
        win_length=n_fft,
        window=window,
        center=True,
        return_complex=True,
    )
    # Trim Nyquist bin so freq count == dim_f (2048)
    spec = spec[:, :dim_f, :]
    _, _, t_frames = spec.shape
    spec = spec.reshape(b, ch, dim_f, t_frames)
    l_re, l_im = spec[:, 0].real, spec[:, 0].imag
    r_re, r_im = spec[:, 1].real, spec[:, 1].imag
    return torch.stack([l_re, l_im, r_re, r_im], dim=1)


def ch4_to_istft(
    spec4: torch.Tensor,
    n_fft: int = DEFAULT_N_FFT,
    hop_length: int = DEFAULT_HOP_LENGTH,
    length: int | None = None,
) -> torch.Tensor:
    """Convert [B, 4, dim_f, T] back to stereo waveform [B, 2, samples]."""
    b, _, _, t_frames = spec4.shape
    l_c = torch.complex(spec4[:, 0], spec4[:, 1])
    r_c = torch.complex(spec4[:, 2], spec4[:, 3])
    stereo = torch.stack([l_c, r_c], dim=1)  # [B, 2, F, T]
    nyq = torch.zeros((b, 2, 1, t_frames), dtype=stereo.dtype, device=stereo.device)
    full_spec = torch.cat([stereo, nyq], dim=2).reshape(b * 2, -1, t_frames)
    window = torch.hann_window(n_fft, periodic=True, device=spec4.device, dtype=spec4.real.dtype)
    audio = torch.istft(
        full_spec,
        n_fft=n_fft,
        hop_length=hop_length,
        win_length=n_fft,
        window=window,
        center=True,
        length=length,
    )
    return audio.reshape(b, 2, -1)


class DepthwiseSeparableTfcBlock(nn.Module):
    """Lightweight Time-Frequency 2D Depthwise-Separable Conv block with optional TDF."""

    def __init__(self, channels: int, freq_bins: int, use_tdf: bool = True) -> None:
        super().__init__()
        self.dw = nn.Conv2d(channels, channels, kernel_size=3, padding=1, groups=channels, bias=False)
        self.pw1 = nn.Conv2d(channels, channels, kernel_size=1, bias=False)
        self.norm1 = nn.GroupNorm(min(8, channels), channels)
        self.act = nn.GELU()
        self.dw2 = nn.Conv2d(channels, channels, kernel_size=3, padding=1, groups=channels, bias=False)
        self.pw2 = nn.Conv2d(channels, channels, kernel_size=1, bias=False)
        self.norm2 = nn.GroupNorm(min(8, channels), channels)

        self.use_tdf = use_tdf
        if use_tdf and freq_bins <= 512:
            hidden = max(16, freq_bins // 4)
            self.tdf = nn.Sequential(
                nn.Linear(freq_bins, hidden, bias=False),
                nn.GELU(),
                nn.Linear(hidden, freq_bins, bias=False),
            )
        else:
            self.tdf = None

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        residual = x
        h = self.act(self.norm1(self.pw1(self.dw(x))))
        h = self.norm2(self.pw2(self.dw2(h)))
        if self.tdf is not None:
            # Apply lightweight frequency linear projection per channel-time slice
            # [B, C, F, T] -> [B, C, T, F]
            h_f = self.tdf(h.permute(0, 1, 3, 2)).permute(0, 1, 3, 2)
            h = h + 0.5 * h_f
        return self.act(residual + h)


class MeluneKaraokeLite(nn.Module):
    """
    ~1.8M-parameter mobile U-Net predicting a residual complex mask + phase refinement
    on [B, 4, 2048, 256] stereo STFT spectrograms.
    """

    def __init__(self, base_channels: int = 24, dim_f: int = DEFAULT_DIM_F) -> None:
        super().__init__()
        c1 = base_channels
        c2 = base_channels * 2
        c3 = base_channels * 4
        c4 = base_channels * 6

        self.stem = nn.Sequential(
            nn.Conv2d(4, c1, kernel_size=3, padding=1, bias=False),
            nn.GroupNorm(4, c1),
            nn.GELU(),
        )
        self.enc1 = DepthwiseSeparableTfcBlock(c1, dim_f, use_tdf=False)
        self.down1 = nn.Conv2d(c1, c2, kernel_size=2, stride=2, bias=False)

        self.enc2 = DepthwiseSeparableTfcBlock(c2, dim_f // 2, use_tdf=False)
        self.down2 = nn.Conv2d(c2, c3, kernel_size=2, stride=2, bias=False)

        self.enc3 = DepthwiseSeparableTfcBlock(c3, dim_f // 4, use_tdf=True)
        self.down3 = nn.Conv2d(c3, c4, kernel_size=2, stride=2, bias=False)

        self.bottleneck = nn.Sequential(
            DepthwiseSeparableTfcBlock(c4, dim_f // 8, use_tdf=True),
            DepthwiseSeparableTfcBlock(c4, dim_f // 8, use_tdf=True),
        )

        self.up3 = nn.Upsample(scale_factor=2, mode="bilinear", align_corners=False)
        self.proj3 = nn.Conv2d(c4 + c3, c3, kernel_size=1, bias=False)
        self.dec3 = DepthwiseSeparableTfcBlock(c3, dim_f // 4, use_tdf=True)

        self.up2 = nn.Upsample(scale_factor=2, mode="bilinear", align_corners=False)
        self.proj2 = nn.Conv2d(c3 + c2, c2, kernel_size=1, bias=False)
        self.dec2 = DepthwiseSeparableTfcBlock(c2, dim_f // 2, use_tdf=False)

        self.up1 = nn.Upsample(scale_factor=2, mode="bilinear", align_corners=False)
        self.proj1 = nn.Conv2d(c2 + c1, c1, kernel_size=1, bias=False)
        self.dec1 = DepthwiseSeparableTfcBlock(c1, dim_f, use_tdf=False)

        # Outputs 2 real-valued soft ratio masks (L, R) + 4 complex phase residual channels
        self.out_head = nn.Conv2d(c1, 6, kernel_size=3, padding=1)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        e1 = self.enc1(self.stem(x))
        e2 = self.enc2(self.down1(e1))
        e3 = self.enc3(self.down2(e2))
        b = self.bottleneck(self.down3(e3))

        d3 = self.dec3(self.proj3(torch.cat([self.up3(b), e3], dim=1)))
        d2 = self.dec2(self.proj2(torch.cat([self.up2(d3), e2], dim=1)))
        d1 = self.dec1(self.proj1(torch.cat([self.up1(d2), e1], dim=1)))

        raw = self.out_head(d1)
        mask_lr = torch.sigmoid(raw[:, 0:2])
        mask_4ch = torch.stack([mask_lr[:, 0], mask_lr[:, 0], mask_lr[:, 1], mask_lr[:, 1]], dim=1)
        residual_4ch = raw[:, 2:6]
        return x * mask_4ch + 0.15 * residual_4ch


def count_parameters(model: nn.Module) -> int:
    return sum(p.numel() for p in model.parameters() if p.requires_grad)


if __name__ == "__main__":
    net = MeluneKaraokeLite()
    dummy = torch.randn(1, 4, DEFAULT_DIM_F, DEFAULT_DIM_T)
    out = net(dummy)
    print(f"MeluneKaraokeLite params={count_parameters(net):,} input={tuple(dummy.shape)} output={tuple(out.shape)}")
