#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - Apple Silicon (MPS) SeedVR2 Video & Image Restoration Bridge.
Bridges OmniScale Studio's Swift pipeline to ByteDance SeedVR2 via the Apple Silicon
MPS-compatible standalone `inference_cli.py` (ComfyUI-SeedVR2_VideoUpscaler).

Features:
- Enforces Apple Silicon MPS environment tuning (fallback + unified memory watermark)
- Enforces SeedVR2 causal 3D VAE 4n+1 batch size rule
- Supports both single-image restoration and temporal multi-frame video chunk restoration
- Automatically passes `--vae_tiling`, `--color_correction`, `--model`, `--resolution`, `--seed`
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def normalize_batch_size(value: int) -> int:
    if value <= 1:
        return 1
    n = max(1, round((value - 1) / 4.0))
    return min(33, 4 * n + 1)


def find_inference_cli(runtime_dir: Path) -> Path:
    direct = runtime_dir / "inference_cli.py"
    if direct.exists():
        return direct
    for candidate in runtime_dir.rglob("inference_cli.py"):
        return candidate
    raise FileNotFoundError(
        f"找不到 SeedVR2 推論腳本 inference_cli.py（搜尋目錄：{runtime_dir}）。\n"
        "請先在 OmniScale Studio 的「引擎與模型庫」點擊安裝 SeedVR2。"
    )


def build_mps_env() -> dict:
    env = os.environ.copy()
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
    return env


def run_seedvr2_cli(
    python_bin: str,
    cli_script: Path,
    input_media: Path,
    output_media: Path,
    model_name: str,
    resolution: int,
    batch_size: int,
    color_correction: str,
    vae_tiling: bool,
    block_swap: int,
    seed: int,
    model_dir: Path | None,
    lora_json: str = "",
) -> None:
    cmd = [
        python_bin,
        str(cli_script),
        str(input_media),
        "--output",
        str(output_media),
        "--dit_model",
        model_name,
        "--resolution",
        str(resolution),
        "--batch_size",
        str(normalize_batch_size(batch_size)),
        "--color_correction",
        color_correction,
        "--seed",
        str(seed),
    ]
    if vae_tiling:
        cmd.extend(["--vae_encode_tiled", "--vae_decode_tiled"])
    if block_swap > 0:
        cmd.extend(["--blocks_to_swap", str(block_swap)])
    if model_dir and model_dir.exists():
        cmd.extend(["--model_dir", str(model_dir)])

    env = build_mps_env()
    if lora_json:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import lora_adapter_helper as lora_helper
        loras = lora_helper.validate_and_log_loras(lora_helper.parse_lora_json(lora_json), "SeedVR2")
        env.update(lora_helper.build_lora_env_overlay(loras))

    print(f"[SeedVR2 MPS] 執行指令：{' '.join(cmd)}", flush=True)
    proc = subprocess.run(cmd, env=env, cwd=str(cli_script.parent))
    if proc.returncode != 0:
        raise RuntimeError(
            f"SeedVR2 推論失敗 (exit={proc.returncode})。\n"
            "請確認已於 SeedVR2 Python 環境安裝相依套件（pip install -r requirements.txt），"
            "並已下載對應 DiT 權重與 ema_vae_fp16.safetensors。"
        )


def main():
    parser = argparse.ArgumentParser(description="OmniScale Studio SeedVR2 Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True, help="Directory containing SeedVR2 inference_cli.py")
    parser.add_argument("--input", required=True, help="Input image file or PNG frames directory")
    parser.add_argument("--output", required=True, help="Output image file or PNG frames directory")
    parser.add_argument("--model", default="seedvr2_ema_3b-Q4_K_M.gguf")
    parser.add_argument("--resolution", type=int, default=1080)
    parser.add_argument("--batch-size", type=int, default=1)
    parser.add_argument("--color-correction", default="lab", choices=["lab", "wavelet", "hsv", "adain", "none"])
    parser.add_argument("--vae-tiling", action="store_true")
    parser.add_argument("--block-swap", type=int, default=0)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--model-dir", default="", help="Optional custom directory containing SeedVR2 .gguf/.safetensors")
    parser.add_argument("--lora-json", default="")
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir)
    cli_script = find_inference_cli(runtime_dir)

    # Prefer isolated venv inside runtime_dir if present
    venv_python = runtime_dir / "venv" / "bin" / "python3"
    python_bin = str(venv_python) if venv_python.exists() else sys.executable

    model_dir = Path(args.model_dir) if args.model_dir else (runtime_dir / "models")
    in_path = Path(args.input)
    out_path = Path(args.output)

    if in_path.is_dir():
        out_path.mkdir(parents=True, exist_ok=True)
        frames = sorted(p for p in in_path.iterdir() if p.suffix.lower() == ".png")
        if not frames:
            print("[SeedVR2 MPS] 輸入資料夾無影格", file=sys.stderr)
            sys.exit(1)

        with tempfile.TemporaryDirectory(prefix="omniscale_seedvr2_") as tmp:
            tmp_dir = Path(tmp)
            # Pack chunk PNGs losslessly into temporary video so SeedVR2's causal 3D VAE preserves temporal coherence
            temp_in_vid = tmp_dir / "chunk_in.mkv"
            temp_out_vid = tmp_dir / "chunk_out.mp4"

            pack = subprocess.run(
                [
                    args.ffmpeg, "-nostdin", "-y",
                    "-framerate", "24",
                    "-i", str(in_path / "frame_%08d.png"),
                    "-c:v", "ffv1",
                    str(temp_in_vid),
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if pack.returncode != 0:
                raise RuntimeError(f"FFmpeg 打包 SeedVR2 暫存分段失敗：{pack.stderr.decode('utf-8', 'ignore')[-400:]}")

            run_seedvr2_cli(
                python_bin=python_bin,
                cli_script=cli_script,
                input_media=temp_in_vid,
                output_media=temp_out_vid,
                model_name=args.model,
                resolution=args.resolution,
                batch_size=args.batch_size,
                color_correction=args.color_correction,
                vae_tiling=args.vae_tiling,
                block_swap=args.block_swap,
                seed=args.seed,
                model_dir=model_dir,
                lora_json=args.lora_json,
            )

            # Locate actual output file (inference_cli may append suffix or output directly to temp_out_vid)
            actual_out = temp_out_vid
            if not actual_out.exists():
                candidates = sorted(tmp_dir.glob("chunk_out*.*"))
                if candidates:
                    actual_out = candidates[0]
            if not actual_out.exists():
                raise RuntimeError("SeedVR2 執行結束但未產生輸出影片")

            unpack = subprocess.run(
                [
                    args.ffmpeg, "-nostdin", "-y",
                    "-i", str(actual_out),
                    "-fps_mode", "passthrough",
                    str(out_path / "frame_%08d.png"),
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if unpack.returncode != 0:
                raise RuntimeError(f"FFmpeg 拆解 SeedVR2 輸出影格失敗：{unpack.stderr.decode('utf-8', 'ignore')[-400:]}")
    else:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        run_seedvr2_cli(
            python_bin=python_bin,
            cli_script=cli_script,
            input_media=in_path,
            output_media=out_path,
            model_name=args.model,
            resolution=args.resolution,
            batch_size=1,
            color_correction=args.color_correction,
            vae_tiling=args.vae_tiling,
            block_swap=args.block_swap,
            seed=args.seed,
            model_dir=model_dir,
            lora_json=args.lora_json,
        )
        if not out_path.exists():
            # Handle CLI auto-naming fallback in same parent dir
            stem_matches = sorted(out_path.parent.glob(f"{out_path.stem}*.*"))
            if stem_matches:
                shutil.move(str(stem_matches[0]), str(out_path))


if __name__ == "__main__":
    main()
