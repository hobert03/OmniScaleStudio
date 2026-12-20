#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - CodeFormer (NeurIPS 2022, sczhou/CodeFormer) Apple Silicon MPS Bridge.
Codebook Lookup Transformer for Blind Face Restoration:
- Supports fidelity weight `-w` (0.0 quality-first ... 1.0 identity-first, sweet spot 0.5-0.7)
- Supports RetinaFace ResNet50 / YOLOv5l / YOLOv5n / Dlib face detectors
- Supports optional `--face_upsample`, `--bg_upsampler realesrgan`, `--only_center_face`, `--has_aligned`
- Redirects all caches to ~/Library/Caches/OmniScaleStudio/ (100% App Translocation read-only safe!)
- Upstream repo: https://github.com/sczhou/CodeFormer
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def locate_codeformer_entry(runtime_dir: Path) -> Path:
    for rel in ("inference_codeformer.py", "CodeFormer-master/inference_codeformer.py", "CodeFormer-main/inference_codeformer.py"):
        p = runtime_dir / rel
        if p.exists():
            return p
    for p in sorted(runtime_dir.rglob("inference_codeformer.py")):
        return p
    raise FileNotFoundError(
        f"找不到 CodeFormer 推論腳本 inference_codeformer.py（搜尋目錄：{runtime_dir}）。\n"
        "請先在 OmniScale Studio 的「引擎與模型庫」一鍵安裝 CodeFormer (sczhou/CodeFormer)。"
    )


def build_mps_env() -> dict:
    env = os.environ.copy()
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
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
    return env


def link_custom_weights(repo_root: Path, weights_dir: Path | None) -> None:
    if not weights_dir or not weights_dir.is_dir():
        return
    cf_weights = repo_root / "weights" / "CodeFormer"
    fl_weights = repo_root / "weights" / "facelib"
    re_weights = repo_root / "weights" / "realesrgan"
    for d in (cf_weights, fl_weights, re_weights):
        d.mkdir(parents=True, exist_ok=True)
    for f in weights_dir.rglob("*"):
        if not f.is_file() or f.suffix.lower() not in {".pth", ".pt", ".safetensors"}:
            continue
        low = f.name.lower()
        if "codeformer" in low:
            dst = cf_weights / f.name
        elif "esrgan" in low:
            dst = re_weights / f.name
        else:
            dst = fl_weights / f.name
        if not dst.exists():
            try:
                dst.symlink_to(f)
            except OSError:
                shutil.copy2(f, dst)


def collect_restored_images(results_root: Path, has_aligned: bool) -> list[Path]:
    preferred = "restored_faces" if has_aligned else "final_results"
    for sub in (preferred, "final_results", "restored_faces"):
        for d in sorted(results_root.rglob(sub)):
            if d.is_dir():
                imgs = sorted(
                    p for p in d.iterdir()
                    if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}
                )
                if imgs:
                    return imgs
    return sorted(
        p for p in results_root.rglob("*")
        if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="OmniScale Studio CodeFormer Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--is-dir", action="store_true")
    parser.add_argument("--fidelity", type=float, default=0.65)
    parser.add_argument("--upscale", type=int, default=1)
    parser.add_argument("--detector", default="retinaface_resnet50")
    parser.add_argument("--face-upsample", action="store_true")
    parser.add_argument("--bg-upsampler", action="store_true")
    parser.add_argument("--only-center-face", action="store_true")
    parser.add_argument("--has-aligned", action="store_true")
    parser.add_argument("--weights-dir", default="")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir).resolve()
    entry_script = locate_codeformer_entry(runtime_dir)
    repo_root = entry_script.parent
    env = build_mps_env()

    if args.weights_dir:
        link_custom_weights(repo_root, Path(args.weights_dir).expanduser())

    in_path = Path(args.input).resolve()
    out_path = Path(args.output).resolve()
    w = min(1.0, max(0.0, float(args.fidelity)))
    scale = args.upscale if args.upscale in (1, 2, 4) else 1

    with tempfile.TemporaryDirectory(prefix="omniscale_codeformer_") as tmp:
        results_dir = Path(tmp) / "results"
        results_dir.mkdir(parents=True, exist_ok=True)

        cmd = [
            sys.executable, "-B",
            str(entry_script),
            "-w", f"{w:.2f}",
            "-s", str(scale),
            "--input_path", str(in_path),
            "--output_path", str(results_dir),
            "--detection_model", args.detector,
            "--suffix", "cf",
        ]
        if args.has_aligned:
            cmd.append("--has_aligned")
        if args.only_center_face:
            cmd.append("--only_center_face")
        if args.face_upsample and not args.has_aligned:
            cmd.append("--face_upsample")
        if args.bg_upsampler and not args.has_aligned:
            cmd.extend(["--bg_upsampler", "realesrgan"])

        print(
            f"[CodeFormer] 啟動碼本盲人臉修復 (w={w:.2f} · detector={args.detector} · scale={scale}x · MPS Fallback 已啟用)...",
            flush=True,
        )
        proc = subprocess.Popen(
            cmd,
            cwd=str(repo_root),
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
        )
        tail_lines: list[str] = []
        assert proc.stdout is not None
        for line in proc.stdout:
            print(line, end="", flush=True)
            stripped = line.rstrip()
            if stripped:
                tail_lines.append(stripped)
                if len(tail_lines) > 25:
                    tail_lines.pop(0)
        rc = proc.wait()
        if rc != 0:
            detail = "\n".join(tail_lines[-15:]) if tail_lines else "(無進一步錯誤輸出)"
            raise RuntimeError(
                f"CodeFormer inference_codeformer.py 執行失敗 (exit={rc})：\n{detail}\n\n"
                "請確認已於 CodeFormer 獨立 .venv 安裝 torch / torchvision / basicsr / facexlib / lpips / opencv-python。"
            )

        restored = collect_restored_images(results_dir, has_aligned=args.has_aligned)
        if not restored:
            raise RuntimeError(f"CodeFormer 未產出修復圖像（結果目錄：{results_dir}）")

        if args.is_dir:
            out_path.mkdir(parents=True, exist_ok=True)
            src_frames = sorted(
                p for p in in_path.iterdir()
                if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}
            )
            # Map back to original sequential filenames (frame_00000001.png, etc.)
            restored_by_stem = {p.stem.replace("_cf", ""): p for p in restored}
            for idx, src in enumerate(src_frames):
                dst = out_path / src.name
                matched = restored_by_stem.get(src.stem) or (restored[idx] if idx < len(restored) else None)
                if matched:
                    shutil.copy2(matched, dst)
                else:
                    # Fallback if a frame had no detected face: keep original frame untouched!
                    shutil.copy2(src, dst)
        else:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(restored[0], out_path)

        print(f"[CodeFormer] ✅ 人臉修復完成（共 {len(restored)} 幀）", flush=True)


if __name__ == "__main__":
    main()
