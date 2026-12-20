#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - USTC ReCaVSR Apple Silicon MPS Streaming Bridge.
One-Step Streaming Diffusion Video Super-Resolution with:
- Recycled Latents (recurrent temporal SR conditioning)
- Learned Layer-Wise Cache Routing (memory-bounded KV cache for Apple unified memory)
- FlashDecoder (LR-conditioned streaming VAE decoder)
- Automatic PyTorch SDPA fallback (bypasses CUDA-only SageAttention on Apple Silicon)
- Upstream repo: https://github.com/kopperx/ReCaVSR | Weights: https://huggingface.co/kopper/ReCaVSR
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def locate_recavsr_entry(runtime_dir: Path) -> Path:
    candidates = [
        "inference.py",
        "infer.py",
        "infer_recavsr.py",
        "scripts/inference.py",
        "recavsr_cli.py",
        "run.py",
    ]
    for rel in candidates:
        p = runtime_dir / rel
        if p.exists():
            return p
    for p in sorted(runtime_dir.rglob("*.py")):
        low = p.stem.lower()
        if ("infer" in low or "recavsr" in low) and "test" not in low:
            return p
    raise FileNotFoundError(
        f"找不到 ReCaVSR 推論腳本（搜尋目錄：{runtime_dir}）。\n"
        "請先在 OmniScale Studio 的「引擎與模型庫」一鍵安裝 ReCaVSR (kopperx/ReCaVSR)，"
        "並從 HuggingFace kopper/ReCaVSR 下載 transformer.safetensors 與 flashdecoder.safetensors。"
    )


def build_mps_env() -> dict:
    env = os.environ.copy()
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
    # Force standard PyTorch SDPA instead of CUDA-only SageAttention / FlashAttention kernels on macOS ARM
    env["RECAVSR_ATTN_BACKEND"] = "sdpa"
    env["DISABLE_SAGE_ATTENTION"] = "1"
    cache_root = Path.home() / "Library" / "Caches" / "OmniScaleStudio"
    for k, sub in (("XDG_CACHE_HOME", "xdg_cache"), ("HF_HOME", "hf_cache"), ("TORCH_HOME", "torch_cache")):
        d = cache_root / sub
        try:
            d.mkdir(parents=True, exist_ok=True)
        except OSError:
            d = Path(tempfile.gettempdir()) / "OmniScaleStudio" / sub
            d.mkdir(parents=True, exist_ok=True)
        env.setdefault(k, str(d))
    return env


def probe_supported_flags(python_bin: str, entry_script: Path, env: dict) -> str:
    try:
        res = subprocess.run(
            [python_bin, "-B", str(entry_script), "--help"],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            env=env,
            cwd=str(entry_script.parent),
            timeout=15,
        )
        return res.stdout.decode("utf-8", "ignore")
    except Exception:
        return ""


def run_recavsr(
    python_bin: str,
    entry_script: Path,
    input_media: Path,
    output_media: Path,
    scale: int,
    decoder_mode: str,
    cache_budget: str,
    block_frames: int,
    recycled_latents: bool,
    use_fp16: bool,
    color_fix: bool,
    weights_dir: Path | None,
    lora_json: str = "",
) -> None:
    env = build_mps_env()
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import lora_adapter_helper as lora_helper
    loras = lora_helper.validate_and_log_loras(lora_helper.parse_lora_json(lora_json), "ReCaVSR")
    env.update(lora_helper.build_lora_env_overlay(loras))
    help_text = probe_supported_flags(python_bin, entry_script, env)

    cmd = [python_bin, "-B", str(entry_script)]
    if "--input_path" in help_text:
        cmd.extend(["--input_path", str(input_media)])
    else:
        cmd.extend(["--input", str(input_media)])

    if "--output_path" in help_text:
        cmd.extend(["--output_path", str(output_media)])
    else:
        cmd.extend(["--output", str(output_media)])

    if "--scale" in help_text:
        cmd.extend(["--scale", str(scale)])
    if "--block_size" in help_text:
        cmd.extend(["--block_size", str(block_frames)])
    elif "--block-frames" in help_text:
        cmd.extend(["--block-frames", str(block_frames)])

    if decoder_mode == "flash_decoder":
        if "--use_flash_decoder" in help_text:
            cmd.append("--use_flash_decoder")
        elif "--decoder" in help_text:
            cmd.extend(["--decoder", "flash"])
    elif "--decoder" in help_text:
        cmd.extend(["--decoder", "vae"])

    if "--cache_budget" in help_text:
        cmd.extend(["--cache_budget", cache_budget])
    if not recycled_latents and "--disable_recycled_latents" in help_text:
        cmd.append("--disable_recycled_latents")
    if use_fp16 and "--dtype" in help_text:
        cmd.extend(["--dtype", "fp16"])
    if color_fix and "--color_fix" in help_text:
        cmd.append("--color_fix")
    elif color_fix and "--color-fix" in help_text:
        cmd.append("--color-fix")

    if weights_dir and weights_dir.exists():
        if "--checkpoint_dir" in help_text:
            cmd.extend(["--checkpoint_dir", str(weights_dir)])
        elif "--model_dir" in help_text:
            cmd.extend(["--model_dir", str(weights_dir)])
        elif "--model-dir" in help_text:
            cmd.extend(["--model-dir", str(weights_dir)])
    cmd.extend(lora_helper.build_lora_cli_args(loras, help_text))

    print(
        f"[ReCaVSR MPS] 啟動一步流式擴散（Wan2.2 · decoder={decoder_mode} · cache={cache_budget} · block={block_frames} · recycled_latents={recycled_latents}）",
        flush=True,
    )
    print(f"[ReCaVSR MPS] 執行指令：{' '.join(cmd)}", flush=True)
    proc = subprocess.run(cmd, env=env, cwd=str(entry_script.parent))
    if proc.returncode != 0:
        raise RuntimeError(
            f"ReCaVSR 推論失敗 (exit={proc.returncode})。\n"
            "請確認已於 ReCaVSR Python 環境安裝相依套件，並已下載 kopper/ReCaVSR 權重（transformer.safetensors + flashdecoder.safetensors）。"
        )


def main():
    parser = argparse.ArgumentParser(description="OmniScale Studio ReCaVSR Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--scale", type=int, default=4)
    parser.add_argument("--decoder", default="flash_decoder", choices=["flash_decoder", "stock_vae"])
    parser.add_argument("--cache-budget", default="balanced", choices=["low_memory", "balanced", "high_consistency"])
    parser.add_argument("--block-frames", type=int, default=8)
    parser.add_argument("--recycled-latents", action="store_true")
    parser.add_argument("--fp16", action="store_true")
    parser.add_argument("--color-fix", action="store_true")
    parser.add_argument("--model-dir", default="")
    parser.add_argument("--lora-json", default="")
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir)
    entry = locate_recavsr_entry(runtime_dir)
    for venv_name in (".venv", "venv"):
        cand = runtime_dir / venv_name / "bin" / "python3"
        if cand.exists():
            python_bin = str(cand)
            break
    else:
        python_bin = sys.executable

    weights_dir = Path(args.model_dir) if args.model_dir else (runtime_dir / "models")
    in_path = Path(args.input)
    out_path = Path(args.output)

    if in_path.is_dir():
        out_path.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="omniscale_recavsr_") as tmp:
            tmp_dir = Path(tmp)
            temp_in = tmp_dir / "chunk_in.mkv"
            temp_out = tmp_dir / "chunk_out.mp4"

            pack = subprocess.run(
                [args.ffmpeg, "-nostdin", "-y", "-framerate", "24", "-i", str(in_path / "frame_%08d.png"), "-c:v", "ffv1", str(temp_in)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if pack.returncode != 0:
                raise RuntimeError(f"FFmpeg 打包 ReCaVSR 暫存段失敗：{pack.stderr.decode('utf-8', 'ignore')[-400:]}")

            run_recavsr(
                python_bin=python_bin,
                entry_script=entry,
                input_media=temp_in,
                output_media=temp_out,
                scale=args.scale,
                decoder_mode=args.decoder,
                cache_budget=args.cache_budget,
                block_frames=args.block_frames,
                recycled_latents=args.recycled_latents,
                use_fp16=args.fp16,
                color_fix=args.color_fix,
                weights_dir=weights_dir,
                lora_json=args.lora_json,
            )

            actual = temp_out if temp_out.exists() else next(iter(sorted(tmp_dir.glob("chunk_out*.*"))), temp_out)
            if not actual.exists():
                raise RuntimeError("ReCaVSR 執行結束但未產生輸出檔案")

            unpack = subprocess.run(
                [
                    args.ffmpeg, "-nostdin", "-y",
                    "-i", str(actual),
                    "-fps_mode", "passthrough",
                    "-compression_level", "0",
                    str(out_path / "frame_%08d.png"),
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if unpack.returncode != 0:
                raise RuntimeError(f"FFmpeg 拆解 ReCaVSR 輸出影格失敗：{unpack.stderr.decode('utf-8', 'ignore')[-400:]}")
    else:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        run_recavsr(
            python_bin=python_bin,
            entry_script=entry,
            input_media=in_path,
            output_media=out_path,
            scale=args.scale,
            decoder_mode=args.decoder,
            cache_budget=args.cache_budget,
            block_frames=1,
            recycled_latents=False,
            use_fp16=args.fp16,
            color_fix=args.color_fix,
            weights_dir=weights_dir,
            lora_json=args.lora_json,
        )
        if not out_path.exists():
            matches = sorted(out_path.parent.glob(f"{out_path.stem}*.*"))
            if matches:
                shutil.move(str(matches[0]), str(out_path))


if __name__ == "__main__":
    main()
