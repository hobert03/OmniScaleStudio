#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - Lightricks LTX (LTX-2 / LTX-2.5 & LTX-Video) Apple Silicon MPS Bridge.
Supports:
- LTX-2 / LTX-2.5 Monorepo (`packages/ltx-pipelines/src/ltx_pipelines/{ic_lora.py, dfr_pipeline.py, ti2vid_two_stages.py}`)
- Pixel Spatial Upscaler IC-LoRA (`--detailing-lora`) & Latent Spatial Upsampler (`--spatial-upsampler-path`)
- Spatial Tiling (`--tile --tile-height --tile-width`) for Apple Silicon Unified Memory
- Legacy LTX-Video 0.9.x (`inference.py`)
- Multi-LoRA stacking & trigger prompt merging via `lora_adapter_helper.py` (`--lora-json`)
- Redirects all caches to ~/Library/Caches/OmniScaleStudio/ (100% App Translocation read-only safe!)
- Upstream repo: https://github.com/Lightricks/LTX-2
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


def locate_ltx_repo(runtime_dir: Path) -> tuple[Path, list[Path], Path | None]:
    """
    Returns (repo_root, extra_pythonpaths, legacy_inference_py).
    Auto-detects both Lightricks/LTX-2 monorepo and legacy Lightricks/LTX-Video.
    """
    extra_paths: list[Path] = []
    repo_root = runtime_dir
    for candidate in (runtime_dir, runtime_dir / "LTX-2-main", runtime_dir / "LTX-2-master", runtime_dir / "LTX-Video-main"):
        if candidate.is_dir():
            ltx_pipes = candidate / "packages" / "ltx-pipelines" / "src"
            ltx_core = candidate / "packages" / "ltx-core" / "src"
            if ltx_pipes.is_dir():
                repo_root = candidate
                extra_paths.append(ltx_pipes)
                if ltx_core.is_dir():
                    extra_paths.append(ltx_core)
                break
            if (candidate / "inference.py").is_file():
                repo_root = candidate
                break

    if not extra_paths:
        for p in sorted(runtime_dir.rglob("ltx_pipelines")):
            if p.is_dir():
                extra_paths.append(p.parent)
                repo_root = p.parents[3] if len(p.parents) >= 4 else p.parent
                break
        for p in sorted(runtime_dir.rglob("ltx_core")):
            if p.is_dir():
                extra_paths.append(p.parent)
                break

    legacy_entry = None
    for rel in ("inference.py", "LTX-Video-main/inference.py", "packages/ltx-trainer/scripts/inference.py"):
        c = repo_root / rel
        if c.is_file():
            legacy_entry = c
            break
    if legacy_entry is None:
        for c in sorted(runtime_dir.rglob("inference.py")):
            legacy_entry = c
            break

    if not extra_paths and legacy_entry is None:
        raise FileNotFoundError(
            f"找不到 LTX-2 (`ltx_pipelines`) 或 LTX-Video (`inference.py`)（搜尋目錄：{runtime_dir}）。\n"
            "請先在 OmniScale Studio 的「引擎與模型庫」一鍵安裝 LTX (Lightricks/LTX-2)。"
        )
    return repo_root, extra_paths, legacy_entry


def build_mps_env(extra_pythonpaths: list[Path], loras: list[lora_helper.LoRASpec]) -> dict:
    env = os.environ.copy()
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + env.get("PATH", "")
    if extra_pythonpaths:
        joined = os.pathsep.join(str(p) for p in extra_pythonpaths)
        prev = env.get("PYTHONPATH", "")
        env["PYTHONPATH"] = f"{joined}{os.pathsep}{prev}" if prev else joined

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


def probe_help(base_cmd: list[str], cwd: Path, env: dict) -> str:
    try:
        res = subprocess.run(
            base_cmd + ["--help"],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            cwd=str(cwd),
            env=env,
            timeout=25,
        )
        return res.stdout.decode("utf-8", "ignore")
    except Exception:
        return ""


def discover_weight_file(search_roots: list[Path], keywords: tuple[str, ...]) -> Path | None:
    for root in search_roots:
        if not root.is_dir():
            continue
        for f in sorted(root.rglob("*.safetensors")):
            low = f.name.lower()
            if all(kw in low for kw in keywords):
                return f
    return None


def main() -> None:
    parser = argparse.ArgumentParser(description="OmniScale Studio Lightricks LTX Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--is-dir", action="store_true")
    parser.add_argument("--pipeline-mode", default="ic_lora", choices=["ic_lora", "dfr_pipeline", "latent_upscaler", "ltx_video_legacy"])
    parser.add_argument("--variant", default="ltxv-2b-0.9.8-distilled")
    parser.add_argument("--scale", type=int, default=2)
    parser.add_argument("--steps", type=int, default=8)
    parser.add_argument("--guidance-scale", type=float, default=1.0)
    parser.add_argument("--denoise-strength", type=float, default=0.35)
    parser.add_argument("--tile", action="store_true")
    parser.add_argument("--tile-pixels", type=int, default=512)
    parser.add_argument("--fp16", action="store_true")
    parser.add_argument("--prompt", default="high resolution, sharp natural details, faithful video restoration")
    parser.add_argument("--detailing-lora", default="")
    parser.add_argument("--spatial-upsampler", default="")
    parser.add_argument("--weights-dir", default="")
    parser.add_argument("--lora-json", default="")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--fps", type=float, default=24.0)
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir).resolve()
    repo_root, extra_paths, legacy_entry = locate_ltx_repo(runtime_dir)

    loras = lora_helper.validate_and_log_loras(lora_helper.parse_lora_json(args.lora_json), "LTX")
    if args.detailing_lora:
        p_det = Path(args.detailing_lora).expanduser()
        if p_det.exists() and not any(l.path == str(p_det) for l in loras):
            loras.insert(0, lora_helper.LoRASpec(name=p_det.stem, path=str(p_det), strength=1.0, role="ic_lora_upscaler"))

    env = build_mps_env(extra_paths, loras)
    merged_prompt = lora_helper.merge_trigger_prompts(args.prompt, loras)

    search_roots = [repo_root / "models", repo_root / "checkpoints", runtime_dir / "models"]
    if args.weights_dir:
        wdir = Path(args.weights_dir).expanduser().resolve()
        search_roots.insert(0, wdir)
        env["LTX_WEIGHTS_DIR"] = str(wdir)

    # Choose execution entrypoint matching user's pipeline mode and installed repo layout
    if extra_paths and args.pipeline_mode != "ltx_video_legacy":
        module_map = {
            "ic_lora": "ltx_pipelines.ic_lora",
            "dfr_pipeline": "ltx_pipelines.dfr_pipeline",
            "latent_upscaler": "ltx_pipelines.ti2vid_two_stages",
        }
        mod_name = module_map.get(args.pipeline_mode, "ltx_pipelines.ic_lora")
        base_cmd = [sys.executable, "-B", "-m", mod_name]
    elif legacy_entry is not None:
        base_cmd = [sys.executable, "-B", str(legacy_entry)]
    else:
        base_cmd = [sys.executable, "-B", "-m", "ltx_pipelines.ic_lora"]

    help_text = probe_help(base_cmd, repo_root, env)
    print(
        f"🎬 [LTX · Apple Silicon MPS] 啟動 {args.pipeline_mode} ({args.variant})："
        f"steps={args.steps} | cfg={args.guidance_scale:.1f} | denoise={args.denoise_strength:.2f} | LoRA={len(loras)} 組",
        flush=True,
    )

    in_path = Path(args.input).resolve()
    out_path = Path(args.output).resolve()

    with tempfile.TemporaryDirectory(prefix="omniscale_ltx_") as tmp_s:
        tmp_dir = Path(tmp_s)
        is_dir_mode = args.is_dir or in_path.is_dir()
        is_image_mode = (not is_dir_mode) and in_path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}

        if is_dir_mode:
            src_frames = sorted(p for p in in_path.iterdir() if p.is_file() and p.suffix.lower() == ".png")
            if not src_frames:
                raise RuntimeError(f"LTX 輸入目錄無 PNG 影格：{in_path}")
            packed_in = tmp_dir / "ltx_in.mp4"
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-framerate", f"{max(1.0, args.fps):.4f}",
                    "-i", str(in_path / "frame_%08d.png"),
                    "-c:v", "libx264", "-crf", "0", "-pix_fmt", "yuv420p",
                    str(packed_in),
                ],
                check=True,
            )
            cond_input = packed_in
            ltx_out_video = tmp_dir / "ltx_out.mp4"
            frame_count = len(src_frames)
        elif is_image_mode:
            cond_input = in_path
            ltx_out_video = tmp_dir / "ltx_out.mp4"
            frame_count = 1
        else:
            cond_input = in_path
            ltx_out_video = out_path
            frame_count = 25

        cmd = list(base_cmd)

        # Input conditioning argument
        if is_image_mode and "--input_image_path" in help_text:
            cmd += ["--input_image_path", str(cond_input)]
        elif "--video-conditioning" in help_text:
            cmd += ["--video-conditioning", str(cond_input)]
        elif "--input_media_path" in help_text:
            cmd += ["--input_media_path", str(cond_input)]
        elif "--input-video" in help_text:
            cmd += ["--input-video", str(cond_input)]
        elif "--input" in help_text:
            cmd += ["--input", str(cond_input)]

        # Output path argument
        if "--output-path" in help_text:
            cmd += ["--output-path", str(ltx_out_video)]
        elif "--output_path" in help_text:
            cmd += ["--output_path", str(ltx_out_video)]
        else:
            cmd += ["--output", str(ltx_out_video)]

        # Optional checkpoint / spatial upsampler auto-discovery
        upsampler = Path(args.spatial_upsampler).expanduser() if args.spatial_upsampler else discover_weight_file(search_roots, ("upscaler",))
        if upsampler and upsampler.exists() and "--spatial-upsampler-path" in help_text:
            cmd += ["--spatial-upsampler-path", str(upsampler)]

        ckpt = discover_weight_file(search_roots, ("distilled",)) or discover_weight_file(search_roots, ("ltx",))
        if ckpt and ckpt.exists():
            if "--checkpoint-path" in help_text:
                cmd += ["--checkpoint-path", str(ckpt)]
            elif "--transformer-path" in help_text:
                cmd += ["--transformer-path", str(ckpt)]

        # Prompt, seed, steps, tiling, LoRA flags
        if merged_prompt and "--prompt" in help_text:
            cmd += ["--prompt", merged_prompt]
        if "--seed" in help_text:
            cmd += ["--seed", str(args.seed)]
        if "--num-frames" in help_text and frame_count > 1:
            cmd += ["--num-frames", str(frame_count)]
        elif "--num_frames" in help_text and frame_count > 1:
            cmd += ["--num_frames", str(frame_count)]
        if "--num-inference-steps" in help_text:
            cmd += ["--num-inference-steps", str(args.steps)]
        elif "--num_inference_steps" in help_text:
            cmd += ["--num_inference_steps", str(args.steps)]
        if "--guidance-scale" in help_text:
            cmd += ["--guidance-scale", f"{args.guidance_scale:.2f}"]
        if args.tile:
            if "--tile" in help_text:
                cmd.append("--tile")
            if "--tile-height" in help_text:
                cmd += ["--tile-height", str(args.tile_pixels)]
            if "--tile-width" in help_text:
                cmd += ["--tile-width", str(args.tile_pixels)]

        cmd += lora_helper.build_lora_cli_args(loras, help_text)

        proc = subprocess.run(cmd, cwd=str(repo_root), env=env)
        if proc.returncode != 0:
            raise RuntimeError(
                f"LTX 管線執行失敗 (exit={proc.returncode})。\n"
                "請確認已於 LTX 權重目錄放置對應的 LTX-2/2.5 或 LTX-Video 權重（及空間超分器 / IC-LoRA .safetensors），並已安裝 `ltx-core` 與 `ltx-pipelines` 依賴。"
            )

        if not ltx_out_video.exists():
            cands = sorted(tmp_dir.rglob("*.mp4"), key=lambda p: p.stat().st_size, reverse=True)
            if cands:
                ltx_out_video = cands[0]
            else:
                raise RuntimeError("LTX 管線執行結束但未找到輸出視訊檔。")

        if is_dir_mode:
            out_path.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-i", str(ltx_out_video),
                    "-compression_level", "0",
                    str(out_path / "frame_%08d.png"),
                ],
                check=True,
            )
            out_pngs = sorted(out_path.glob("frame_*.png"))
            print(f"✅ [LTX] 已完成 {len(out_pngs)} 幀空間超分與 IC-LoRA 細節再生", flush=True)
        elif is_image_mode:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-i", str(ltx_out_video),
                    "-frames:v", "1",
                    str(out_path),
                ],
                check=True,
            )
            print(f"✅ [LTX] 靜態圖像修復完成：{out_path.name}", flush=True)
        else:
            print(f"✅ [LTX] 影片輸出完成：{out_path.name}", flush=True)


if __name__ == "__main__":
    main()
