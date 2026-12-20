#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - OmniDSP Artifact Reduction, Temporal Denoise & Fast Sharpen Engine.
Pure clean-room FFmpeg DSP filter chain (`deblock` + `deband` + `hqdn3d` + `lanczos` + `cas` + `unsharp`)
optimized for zero-dependency real-time execution on Apple Silicon (macOS ARM64):
  - ar_and_sr          (Deblock + Deband + Temporal Denoise -> Lanczos/CAS Upscale)
  - artifact_reduction (H.264/MPEG macro-block & mosquito noise removal, level 0/1)
  - denoise_high       (Native-resolution spatial-temporal hqdn3d denoising)
  - super_resolution   (Real-time edge-sharpened 2x/3x/4x Lanczos + CAS scaling)
"""

import argparse
import subprocess
import sys
from pathlib import Path


def build_omnidsp_filter(mode: str, ar_mode: int, strength: float, denoise_strength: float, scale: int) -> str:
    filters: list[str] = []

    if mode in ("artifact_reduction", "ar_and_sr"):
        if ar_mode >= 1:
            filters.append("deblock=filter=strong:block=8:alpha=0.14:beta=0.07")
            filters.append("deband=1thr=0.025:2thr=0.025:3thr=0.025:blur=1")
        else:
            filters.append("deblock=filter=weak:block=8")

    if mode in ("denoise_high", "ar_and_sr"):
        d = max(0.15, denoise_strength) if mode == "denoise_high" else denoise_strength
        if d > 0.05:
            luma = f"{d * 5.0:.2f}"
            chroma = f"{d * 3.5:.2f}"
            temp = f"{d * 6.0:.2f}"
            filters.append(f"hqdn3d={luma}:{chroma}:{temp}:{temp}")

    if mode in ("super_resolution", "ar_and_sr") and scale > 1:
        filters.append(f"scale=iw*{scale}:ih*{scale}:flags=lanczos+accurate_rnd+full_chroma_int")
        cas_s = min(0.95, max(0.20, strength * 0.85))
        unsharp_a = min(1.0, max(0.15, strength * 0.60))
        filters.append(f"cas=strength={cas_s:.2f}")
        filters.append(f"unsharp=5:5:{unsharp_a:.2f}:5:5:0.0")

    return ",".join(filters) if filters else "null"


def main():
    parser = argparse.ArgumentParser(description="OmniScale Studio OmniDSP FFmpeg Filter Bridge")
    parser.add_argument("--input", required=True, help="Input image file or PNG frames directory")
    parser.add_argument("--output", required=True, help="Output image file or PNG frames directory")
    parser.add_argument("--mode", default="ar_and_sr", choices=["ar_and_sr", "artifact_reduction", "denoise_high", "super_resolution"])
    parser.add_argument("--ar-mode", type=int, default=1, choices=[0, 1])
    parser.add_argument("--strength", type=float, default=0.65)
    parser.add_argument("--denoise-strength", type=float, default=0.35)
    parser.add_argument("--scale", type=int, default=2)
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    print(f"[OmniDSP · FFmpeg Filter] 執行原生高速 DSP 去偽影與濾鏡鏈 ({args.mode}, scale={args.scale}x)", flush=True)

    vf = build_omnidsp_filter(args.mode, args.ar_mode, args.strength, args.denoise_strength, args.scale)
    in_path = Path(args.input)
    out_path = Path(args.output)

    if in_path.is_dir():
        out_path.mkdir(parents=True, exist_ok=True)
        cmd = [
            args.ffmpeg, "-nostdin", "-y",
            "-framerate", "24",
            "-i", str(in_path / "frame_%08d.png"),
            "-vf", vf,
            "-compression_level", "1",
            str(out_path / "frame_%08d.png"),
        ]
    else:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        cmd = [
            args.ffmpeg, "-nostdin", "-y",
            "-i", str(in_path),
            "-vf", vf,
            str(out_path),
        ]

    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode != 0:
        print(proc.stderr.decode("utf-8", "ignore")[-500:], file=sys.stderr)
        sys.exit(proc.returncode)


if __name__ == "__main__":
    main()
