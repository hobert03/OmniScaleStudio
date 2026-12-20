#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - OpenImagingLab FlashVSR / FlashVSR+ Apple Silicon MPS Bridge.
Bridges OmniScale Studio's chunked pipeline to FlashVSR one-step streaming diffusion VSR,
using Apple Silicon MPS + generic SDPA (`--attn-kernel generic`) instead of CUDA-only Triton.
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def locate_flashvsr_entry(runtime_dir: Path) -> Path:
    candidates = [
        "inference.py",
        "infer.py",
        "examples/WanVSR/infer_flashvsr_v1.1_tiny.py",
        "examples/WanVSR/infer_flashvsr_tiny.py",
        "flashvsr_cli.py",
    ]
    for rel in candidates:
        p = runtime_dir / rel
        if p.exists():
            return p
    for p in sorted(runtime_dir.rglob("*.py")):
        if "infer" in p.stem.lower() and "flashvsr" in p.stem.lower():
            return p
    raise FileNotFoundError(
        f"找不到 FlashVSR 推論腳本（搜尋目錄：{runtime_dir}）。\n"
        "請先在 OmniScale Studio 的「引擎與模型庫」點擊安裝 FlashVSR+。"
    )


def build_mps_env() -> dict:
    env = os.environ.copy()
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
    env["FLASHVSR_ATTN_KERNEL"] = "generic"
    return env


def run_flashvsr(
    python_bin: str,
    entry_script: Path,
    input_media: Path,
    output_media: Path,
    preset: str,
    scale: int,
    temporal_compression: int,
    color_fix: bool,
    decode_every: int,
    weights_dir: Path | None,
    lora_json: str = "",
) -> None:
    env = build_mps_env()
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import lora_adapter_helper as lora_helper
    loras = lora_helper.validate_and_log_loras(lora_helper.parse_lora_json(lora_json), "FlashVSR+")
    env.update(lora_helper.build_lora_env_overlay(loras))
    cmd = [
        python_bin,
        "-B",
        str(entry_script),
        "--input", str(input_media),
        "--output", str(output_media),
        "--preset", preset,
        "--scale", str(scale),
        "--temporal-compression", str(temporal_compression),
        "--attn-kernel", "generic",
        "--decode-every", str(decode_every),
    ]
    if color_fix:
        cmd.append("--color-fix")
    if weights_dir and weights_dir.exists():
        cmd.extend(["--model-dir", str(weights_dir)])

    print(f"[FlashVSR+ MPS] 執行指令：{' '.join(cmd)}", flush=True)
    proc = subprocess.run(cmd, env=env, cwd=str(entry_script.parent))
    if proc.returncode != 0:
        raise RuntimeError(
            f"FlashVSR+ 推論失敗 (exit={proc.returncode})。\n"
            "請確認已於 FlashVSR Python 環境安裝 requirements.txt 並下載對應 FlashVSR+ 權重。"
        )


def main():
    parser = argparse.ArgumentParser(description="OmniScale Studio FlashVSR+ Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--preset", default="turbo", choices=["turbo", "base", "v1"])
    parser.add_argument("--scale", type=int, default=4)
    parser.add_argument("--temporal-compression", type=int, default=4, choices=[1, 2, 4])
    parser.add_argument("--color-fix", action="store_true")
    parser.add_argument("--decode-every", type=int, default=24)
    parser.add_argument("--model-dir", default="")
    parser.add_argument("--lora-json", default="")
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir)
    entry = locate_flashvsr_entry(runtime_dir)
    venv_py = runtime_dir / "venv" / "bin" / "python3"
    python_bin = str(venv_py) if venv_py.exists() else sys.executable
    weights_dir = Path(args.model_dir) if args.model_dir else (runtime_dir / "models")

    in_path = Path(args.input)
    out_path = Path(args.output)

    if in_path.is_dir():
        out_path.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="omniscale_flashvsr_") as tmp:
            tmp_dir = Path(tmp)
            temp_in = tmp_dir / "chunk_in.mkv"
            temp_out = tmp_dir / "chunk_out.mp4"

            pack = subprocess.run(
                [args.ffmpeg, "-nostdin", "-y", "-framerate", "24", "-i", str(in_path / "frame_%08d.png"), "-c:v", "ffv1", str(temp_in)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if pack.returncode != 0:
                raise RuntimeError(f"FFmpeg 打包 FlashVSR 暫存段失敗：{pack.stderr.decode('utf-8', 'ignore')[-400:]}")

            run_flashvsr(
                python_bin=python_bin,
                entry_script=entry,
                input_media=temp_in,
                output_media=temp_out,
                preset=args.preset,
                scale=args.scale,
                temporal_compression=args.temporal_compression,
                color_fix=args.color_fix,
                decode_every=args.decode_every,
                weights_dir=weights_dir,
                lora_json=args.lora_json,
            )

            actual = temp_out if temp_out.exists() else next(iter(sorted(tmp_dir.glob("chunk_out*.*"))), temp_out)
            if not actual.exists():
                raise RuntimeError("FlashVSR+ 執行結束但未產生輸出檔案")

            unpack = subprocess.run(
                [args.ffmpeg, "-nostdin", "-y", "-i", str(actual), "-fps_mode", "passthrough", str(out_path / "frame_%08d.png")],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if unpack.returncode != 0:
                raise RuntimeError(f"FFmpeg 拆解 FlashVSR 輸出影格失敗：{unpack.stderr.decode('utf-8', 'ignore')[-400:]}")
    else:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        run_flashvsr(
            python_bin=python_bin,
            entry_script=entry,
            input_media=in_path,
            output_media=out_path,
            preset=args.preset,
            scale=args.scale,
            temporal_compression=1,
            color_fix=args.color_fix,
            decode_every=1,
            weights_dir=weights_dir,
            lora_json=args.lora_json,
        )
        if not out_path.exists():
            matches = sorted(out_path.parent.glob(f"{out_path.stem}*.*"))
            if matches:
                shutil.move(str(matches[0]), str(out_path))


if __name__ == "__main__":
    main()
