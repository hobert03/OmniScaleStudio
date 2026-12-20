#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - RelayVSR (USTC · ICLR 2027 · kopperx/RelayVSR) Apple Silicon MPS Bridge.
Sparse Generative Relay Video Super-Resolution:
- Stage 1: Distilled Wan model generates high-fidelity sparse keyframe references (`wan.safetensors`)
- Stage 2: Lightweight Dual-Memory Video Transformer reconstructs all intermediate frames (`flash.safetensors`)
- Supports frame directories (packed losslessly or passed directly), direct video, and single images
- Integrates unified OmniScale LoRA adapters (`--lora-json`) via `lora_adapter_helper.py`
- Redirects all caches to ~/Library/Caches/OmniScaleStudio/ (100% App Translocation read-only safe!)
- Upstream repo: https://github.com/kopperx/RelayVSR (Weights: https://huggingface.co/kopper/RelayVSR)
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lora_adapter_helper as lora_helper


def locate_relayvsr_entry(runtime_dir: Path) -> Path:
    for rel in (
        "inference.py",
        "RelayVSR-main/inference.py",
        "RelayVSR-master/inference.py",
        "infer.py",
        "RelayVSR-main/infer.py",
    ):
        p = runtime_dir / rel
        if p.exists():
            return p
    for p in sorted(runtime_dir.rglob("infer*.py")):
        if "test" not in p.stem.lower():
            return p
    raise FileNotFoundError(
        f"找不到 RelayVSR 推論腳本 inference.py（搜尋目錄：{runtime_dir}）。\n"
        "請先在 OmniScale Studio 的「引擎與模型庫」一鍵安裝 RelayVSR (kopperx/RelayVSR)，\n"
        "並將 HuggingFace kopper/RelayVSR 的 wan.safetensors 與 flash.safetensors 放入 weights/ 目錄。"
    )


def build_mps_env(loras: list[lora_helper.LoRASpec]) -> dict:
    env = os.environ.copy()
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
    env["RELAYVSR_ATTN_BACKEND"] = "sdpa"
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + env.get("PATH", "")
    cache_root = Path.home() / "Library" / "Caches" / "OmniScaleStudio"
    for k, sub in (
        ("XDG_CACHE_HOME", "xdg_cache"),
        ("HF_HOME", "hf_cache"),
        ("TORCH_HOME", "torch_cache"),
        ("MPLCONFIGDIR", "mpl_cache"),
    ):
        d = cache_root / sub
        try:
            d.mkdir(parents=True, exist_ok=True)
        except OSError:
            d = Path(tempfile.gettempdir()) / "OmniScaleStudio" / sub
            d.mkdir(parents=True, exist_ok=True)
        env.setdefault(k, str(d))
    env.update(lora_helper.build_lora_env_overlay(loras))
    return env


def link_custom_weights(repo_root: Path, weights_dir: Path | None) -> None:
    if not weights_dir or not weights_dir.is_dir():
        return
    dst_dir = repo_root / "weights"
    dst_dir.mkdir(parents=True, exist_ok=True)
    for f in weights_dir.rglob("*"):
        if not f.is_file() or f.suffix.lower() not in {".safetensors", ".pth", ".pt", ".ckpt"}:
            continue
        dst = dst_dir / f.name
        if not dst.exists():
            try:
                dst.symlink_to(f)
            except OSError:
                shutil.copy2(f, dst)


def probe_supported_flags(entry_script: Path, env: dict) -> str:
    try:
        res = subprocess.run(
            [sys.executable, "-B", str(entry_script), "--help"],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            env=env,
            cwd=str(entry_script.parent),
            timeout=20,
        )
        return res.stdout.decode("utf-8", "ignore")
    except Exception:
        return ""


def main() -> None:
    parser = argparse.ArgumentParser(description="OmniScale Studio RelayVSR (ICLR 2027) Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--is-dir", action="store_true")
    parser.add_argument("--scale", type=int, default=4)
    parser.add_argument("--stride", type=int, default=15, help="Sparse keyframe relay stride (8/15/24/30)")
    parser.add_argument("--memory-mode", default="balanced", choices=["low_memory", "balanced", "high_fidelity"])
    parser.add_argument("--tile-overlap", type=int, default=32)
    parser.add_argument("--fp16", action="store_true")
    parser.add_argument("--color-fix", action="store_true")
    parser.add_argument("--weights-dir", default="")
    parser.add_argument("--lora-json", default="")
    parser.add_argument("--fps", type=float, default=24.0)
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir).resolve()
    entry_script = locate_relayvsr_entry(runtime_dir)
    repo_root = entry_script.parent

    loras = lora_helper.validate_and_log_loras(lora_helper.parse_lora_json(args.lora_json), "RelayVSR")
    env = build_mps_env(loras)
    if args.weights_dir:
        wdir = Path(args.weights_dir).expanduser().resolve()
        link_custom_weights(repo_root, wdir)
        env["RELAYVSR_WEIGHTS_DIR"] = str(wdir)

    in_path = Path(args.input).resolve()
    out_path = Path(args.output).resolve()
    help_text = probe_supported_flags(entry_script, env)

    print(
        f"⚡ [RelayVSR · Apple Silicon MPS] 啟動稀疏關鍵幀接力擴散："
        f"stride={args.stride} | scale={args.scale}x | mem={args.memory_mode} | tile_overlap={args.tile_overlap}",
        flush=True,
    )

    with tempfile.TemporaryDirectory(prefix="omniscale_relayvsr_") as tmp_s:
        tmp_dir = Path(tmp_s)
        is_dir_mode = args.is_dir or in_path.is_dir()
        is_image_mode = (not is_dir_mode) and in_path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}

        if is_dir_mode:
            src_frames = sorted(p for p in in_path.iterdir() if p.is_file() and p.suffix.lower() == ".png")
            if not src_frames:
                raise RuntimeError(f"RelayVSR 輸入目錄無 PNG 影格：{in_path}")
            # RelayVSR accepts ordered image directory OR video file; pack to lossless FFV1 MKV/MP4 if needed
            if "--fps" in help_text:
                input_arg = in_path
            else:
                packed = tmp_dir / "relay_in.mp4"
                subprocess.run(
                    [
                        args.ffmpeg, "-y", "-v", "error",
                        "-framerate", f"{max(1.0, args.fps):.4f}",
                        "-i", str(in_path / "frame_%08d.png"),
                        "-c:v", "libx264", "-crf", "0", "-pix_fmt", "yuv420p",
                        str(packed),
                    ],
                    check=True,
                )
                input_arg = packed
            out_video = tmp_dir / "relay_out.mp4"
        elif is_image_mode:
            single_dir = tmp_dir / "img_in"
            single_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy2(in_path, single_dir / "frame_00000001.png")
            packed = tmp_dir / "relay_img.mp4"
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-loop", "1", "-t", "0.25", "-i", str(in_path),
                    "-vf", "fps=4", "-c:v", "libx264", "-crf", "0", "-pix_fmt", "yuv420p",
                    str(packed),
                ],
                check=True,
            )
            input_arg = packed
            out_video = tmp_dir / "relay_out.mp4"
        else:
            input_arg = in_path
            out_video = out_path

        cmd = [sys.executable, "-B", str(entry_script), "--input", str(input_arg), "--output", str(out_video)]
        if "--fps" in help_text and is_dir_mode:
            cmd += ["--fps", f"{max(1.0, args.fps):.4f}"]
        if "--scale" in help_text:
            cmd += ["--scale", str(max(2, args.scale))]
        for flag in ("--stride", "--relay_stride", "--keyframe_interval", "--keyframe-interval"):
            if flag in help_text:
                cmd += [flag, str(args.stride)]
                break
        if args.memory_mode == "low_memory" and "--tile" in help_text:
            cmd.append("--tile")
        if args.tile_overlap > 0:
            for flag in ("--tile_overlap", "--tile-overlap"):
                if flag in help_text:
                    cmd += [flag, str(args.tile_overlap)]
                    break
        if args.fp16 and "--fp16" in help_text:
            cmd.append("--fp16")
        if args.color_fix:
            for flag in ("--color_fix", "--color-fix"):
                if flag in help_text:
                    cmd.append(flag)
                    break
        cmd += lora_helper.build_lora_cli_args(loras, help_text)

        proc = subprocess.run(cmd, cwd=str(repo_root), env=env)
        if proc.returncode != 0:
            raise RuntimeError(
                f"RelayVSR inference.py 執行失敗 (exit={proc.returncode})。\n"
                "請確認已下載 kopper/RelayVSR 的 wan.safetensors 與 flash.safetensors 至 weights/，並已安裝 PyTorch MPS 依賴。"
            )

        if not out_video.exists():
            # Some RelayVSR forks append _x4 or save into a sibling folder
            cands = sorted(tmp_dir.rglob("*.mp4"), key=lambda p: p.stat().st_size, reverse=True)
            if cands:
                out_video = cands[0]
            else:
                raise RuntimeError("RelayVSR 執行結束但未找到輸出影片。")

        if is_dir_mode:
            out_path.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-i", str(out_video),
                    "-compression_level", "0",
                    str(out_path / "frame_%08d.png"),
                ],
                check=True,
            )
            out_pngs = sorted(out_path.glob("frame_*.png"))
            print(f"✅ [RelayVSR] 已完成 {len(out_pngs)} 幀稀疏關鍵幀接力超分輸出", flush=True)
        elif is_image_mode:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-i", str(out_video),
                    "-frames:v", "1",
                    str(out_path),
                ],
                check=True,
            )
            print(f"✅ [RelayVSR] 單圖超分完成：{out_path.name}", flush=True)
        else:
            print(f"✅ [RelayVSR] 影片輸出完成：{out_path.name}", flush=True)


if __name__ == "__main__":
    main()
