#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - SnowLeopard-Vision (SLV) Apple Silicon Bridge.
Supports SLV's signature super-fast ONNX / PyTorch SR model suite:
  - 4x_NomosUni_span_multijpg / 2x_NomosUni_span_multijpg (SPAN)
  - 4x_AnimeJaNai_V3_SPAN / 4x_RealPLKSR_Dysample
  - Any custom SLV .onnx (CoreML Execution Provider) or .pth/.safetensors (spandrel + PyTorch MPS)
"""

import argparse
import sys
from pathlib import Path


def tile_process_image(img_np, run_fn, scale: int, tile: int = 256, pad: int = 16):
    import numpy as np

    h, w, c = img_np.shape
    if tile <= 0 or (h <= tile and w <= tile):
        return run_fn(img_np)

    out = np.zeros((h * scale, w * scale, c), dtype=np.float32)
    for y in range(0, h, tile):
        for x in range(0, w, tile):
            y1, x1 = max(0, y - pad), max(0, x - pad)
            y2, x2 = min(h, y + tile + pad), min(w, x + tile + pad)
            patch = img_np[y1:y2, x1:x2, :]
            up_patch = run_fn(patch)

            oy1 = (y - y1) * scale
            ox1 = (x - x1) * scale
            oy2 = oy1 + min(tile, h - y) * scale
            ox2 = ox1 + min(tile, w - x) * scale
            out[y * scale : (y + min(tile, h - y)) * scale, x * scale : (x + min(tile, w - x)) * scale, :] = (
                up_patch[oy1:oy2, ox1:ox2, :]
            )
    return out


def find_weight_file(runtime_dir: Path, model_name: str, custom_path: str) -> Path:
    if custom_path:
        p = Path(custom_path)
        if p.exists():
            return p
    search_dirs = [runtime_dir / "models", runtime_dir]
    for d in search_dirs:
        if not d.exists():
            continue
        for ext in (".onnx", ".pth", ".safetensors", ".pt"):
            direct = d / f"{model_name}{ext}"
            if direct.exists():
                return direct
        for p in sorted(d.rglob("*")):
            if p.is_file() and p.suffix.lower() in {".onnx", ".pth", ".safetensors", ".pt"}:
                if model_name.lower() in p.stem.lower():
                    return p
    raise FileNotFoundError(
        f"找不到 SLV 模型權重 '{model_name}'（請將 .onnx / .pth / .safetensors 匯入至 {runtime_dir / 'models'} 或在設定指定路徑）。"
    )


def build_runner(weight_path: Path, use_coreml: bool, use_fp16: bool):
    import numpy as np

    if weight_path.suffix.lower() == ".onnx":
        try:
            import onnxruntime as ort
        except ImportError as exc:
            raise RuntimeError(f"缺少 onnxruntime ({exc})，請安裝：pip3 install onnxruntime-silicon pillow numpy")
        providers = ["CoreMLExecutionProvider", "CPUExecutionProvider"] if use_coreml else ["CPUExecutionProvider"]
        avail = ort.get_available_providers()
        providers = [p for p in providers if p in avail] or ["CPUExecutionProvider"]
        print(f"[SLV Bridge] 載入 ONNX：{weight_path.name} | Providers: {providers}", flush=True)
        sess = ort.InferenceSession(str(weight_path), providers=providers)
        in_name = sess.get_inputs()[0].name
        in_type = sess.get_inputs()[0].type
        dtype = np.float16 if "float16" in in_type else np.float32

        def run_onnx(patch_hwc):
            inp = np.transpose(patch_hwc, (2, 0, 1))[None, ...].astype(dtype)
            out = sess.run(None, {in_name: inp})[0]
            return np.clip(np.transpose(out[0], (1, 2, 0)).astype(np.float32), 0.0, 1.0)

        return run_onnx
    else:
        try:
            import torch
            import spandrel
        except ImportError as exc:
            raise RuntimeError(f"缺少 PyTorch/spandrel ({exc})，請安裝：pip3 install torch spandrel pillow numpy")

        device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
        print(f"[SLV Bridge] 載入 PyTorch/Spandrel：{weight_path.name} | Device: {device}", flush=True)
        descriptor = spandrel.ModelLoader(device=device).load_from_file(str(weight_path))
        model = descriptor.model.eval().to(device)
        if use_fp16 and device.type == "mps":
            try:
                model = model.half()
            except Exception:
                use_fp16 = False

        def run_torch(patch_hwc):
            t = torch.from_numpy(patch_hwc).permute(2, 0, 1).unsqueeze(0).to(device)
            if use_fp16 and device.type == "mps":
                t = t.half()
            with torch.no_grad():
                out = model(t)
            return out.float().clamp(0.0, 1.0).squeeze(0).permute(1, 2, 0).cpu().numpy()

        return run_torch


def main():
    parser = argparse.ArgumentParser(description="OmniScale Studio SLV (SnowLeopard-Vision) Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--model", default="4x_NomosUni_span_multijpg")
    parser.add_argument("--scale", type=int, default=4)
    parser.add_argument("--tile", type=int, default=256)
    parser.add_argument("--coreml", action="store_true")
    parser.add_argument("--fp16", action="store_true")
    parser.add_argument("--custom-weight", default="")
    args = parser.parse_args()

    import numpy as np
    from PIL import Image

    weight_path = find_weight_file(Path(args.runtime_dir), args.model, args.custom_weight)
    runner = build_runner(weight_path, use_coreml=args.coreml, use_fp16=args.fp16)

    def process_one(src: Path, dst: Path):
        img = Image.open(src).convert("RGB")
        arr = np.asarray(img, dtype=np.float32) / 255.0
        out = tile_process_image(arr, runner, scale=args.scale, tile=args.tile)
        Image.fromarray((np.clip(out, 0.0, 1.0) * 255.0).round().astype(np.uint8)).save(dst)

    in_path = Path(args.input)
    out_path = Path(args.output)
    if in_path.is_dir():
        out_path.mkdir(parents=True, exist_ok=True)
        files = sorted(p for p in in_path.iterdir() if p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"})
        for idx, f in enumerate(files, 1):
            process_one(f, out_path / (f.stem + ".png"))
            if idx % 20 == 0 or idx == len(files):
                print(f"[SLV] {idx}/{len(files)}", flush=True)
    else:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        process_one(in_path, out_path)


if __name__ == "__main__":
    main()
