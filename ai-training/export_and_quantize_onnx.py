"""
Export trained Melune-Karaoke-Lite PyTorch weights -> ONNX ([1, 4, 2048, 256]),
or quantize an existing UVR MDX-Net .onnx model to compact FP16 / INT8 for Android import.
"""

from __future__ import annotations

import argparse
import hashlib
from pathlib import Path

import numpy as np
import onnx
import onnxruntime as ort
import torch

from melune_karaoke_lite import DEFAULT_DIM_F, DEFAULT_DIM_T, MeluneKaraokeLite


def compute_uvr_tail_md5(path: Path) -> str:
    size = path.stat().st_size
    tail = min(size, 10_000_000)
    digest = hashlib.md5()
    with path.open("rb") as f:
        f.seek(max(0, size - tail))
        while chunk := f.read(65536):
            digest.update(chunk)
    return digest.hexdigest()


def verify_onnx_contract(path: Path) -> None:
    sess = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
    inp = sess.get_inputs()[0]
    out = sess.get_outputs()[0]
    dummy = np.zeros((1, 4, DEFAULT_DIM_F if len(inp.shape) < 3 or not isinstance(inp.shape[2], int) else inp.shape[2], DEFAULT_DIM_T), dtype=np.float32)
    res = sess.run([out.name], {inp.name: dummy})
    mb = path.stat().st_size / (1024 * 1024)
    print(
        f"[OK] {path.name} | size={mb:.2f} MB | input={inp.name}{inp.shape} -> output={out.name}{res[0].shape} | tail_md5={compute_uvr_tail_md5(path)}"
    )


def export_checkpoint(ckpt_path: Path, output_path: Path, base_channels_override: int | None = None) -> None:
    ckpt = torch.load(ckpt_path, map_location="cpu")
    base_channels = base_channels_override or int(ckpt.get("base_channels", 24))
    model = MeluneKaraokeLite(base_channels=base_channels)
    model.load_state_dict(ckpt["model"])
    model.eval()

    dummy = torch.randn(1, 4, DEFAULT_DIM_F, DEFAULT_DIM_T, dtype=torch.float32)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    torch.onnx.export(
        model,
        dummy,
        str(output_path),
        opset_version=17,
        input_names=["input"],
        output_names=["output"],
        do_constant_folding=True,
    )


def quantize_model(src_onnx: Path, dst_onnx: Path, mode: str) -> None:
    if mode == "fp16":
        from onnxconverter_common import float16

        model = onnx.load(str(src_onnx))
        fp16_model = float16.convert_float_to_float16(model, keep_io_types=True)
        onnx.save(fp16_model, str(dst_onnx))
    elif mode == "int8":
        from onnxruntime.quantization import QuantType, quantize_dynamic

        quantize_dynamic(
            model_input=str(src_onnx),
            model_output=str(dst_onnx),
            weight_type=QuantType.QInt8,
        )
    else:
        raise ValueError(f"Unsupported quantize mode: {mode}")


def main() -> None:
    p = argparse.ArgumentParser(description="Export & quantize Melune-Karaoke ONNX models.")
    p.add_argument("--checkpoint", default="", help="Path to best_melune_karaoke_lite.pt")
    p.add_argument("--quantize-existing", default="", help="Existing .onnx model path to compress (skip PyTorch export)")
    p.add_argument("--output", required=True, help="Destination .onnx path")
    p.add_argument("--fp16", action="store_true", help="Compress weights to FP16 (~50% size)")
    p.add_argument("--int8", action="store_true", help="Compress Conv/Linear weights to dynamic INT8 (~25-35% size)")
    p.add_argument("--base-channels", type=int, default=0, help="Override base_channels if needed")
    args = p.parse_args()

    out_path = Path(args.output)
    if args.quantize_existing:
        src = Path(args.quantize_existing)
        if not args.fp16 and not args.int8:
            raise ValueError("Specify --fp16 or --int8 when using --quantize-existing")
        quantize_model(src, out_path, "fp16" if args.fp16 else "int8")
        verify_onnx_contract(out_path)
        return

    if not args.checkpoint:
        raise ValueError("Specify either --checkpoint or --quantize-existing")

    raw_out = out_path if (not args.fp16 and not args.int8) else out_path.with_suffix(".fp32.tmp.onnx")
    export_checkpoint(Path(args.checkpoint), raw_out, base_channels_override=args.base_channels or None)

    if args.fp16 or args.int8:
        quantize_model(raw_out, out_path, "fp16" if args.fp16 else "int8")
        if raw_out.exists():
            raw_out.unlink()

    verify_onnx_contract(out_path)


if __name__ == "__main__":
    main()
