#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - SVFR (CVPR 2025, wangzhiyaoo/SVFR) Apple Silicon MPS Bridge.
Unified Framework for Generalized Video Face Restoration (Stable Video Diffusion):
- Task IDs: `0` (Blind Face Restoration), `0,1` (BFR + Colorization), `0,1,2` (BFR + Colorization + Inpainting)
- Temporally consistent sliding-window video diffusion (eliminates per-frame face flicker!)
- Supports full-frame face region auto-crop & seamless paste-back (`--crop_face_region`)
- Supports both frame-directory chunks (packed losslessly to temp video -> SVFR -> unpacked PNGs) and direct video/image input
- Redirects all caches to ~/Library/Caches/OmniScaleStudio/ (100% App Translocation read-only safe!)
- Upstream repo: https://github.com/wangzhiyaoo/SVFR
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def locate_svfr_entry(runtime_dir: Path) -> tuple[Path, Path | None]:
    entry = None
    for rel in ("infer.py", "SVFR-main/infer.py", "SVFR-master/infer.py", "inference.py"):
        p = runtime_dir / rel
        if p.exists():
            entry = p
            break
    if entry is None:
        for p in sorted(runtime_dir.rglob("infer*.py")):
            if "test" not in p.stem.lower():
                entry = p
                break
    if entry is None:
        raise FileNotFoundError(
            f"找不到 SVFR 推論腳本 infer.py（搜尋目錄：{runtime_dir}）。\n"
            "請先在 OmniScale Studio 的「引擎與模型庫」一鍵安裝 SVFR (wangzhiyaoo/SVFR)，"
            "並將權重（svd_xt / unet.pth / id_linear.pth / insightface_glint360k.pth / yoloface_v5m.pt）置於 models/ 目錄。"
        )
    repo_root = entry.parent
    cfg = None
    for rel_cfg in ("config/infer.yaml", "configs/infer.yaml", "infer.yaml"):
        c = repo_root / rel_cfg
        if c.exists():
            cfg = c
            break
    return entry, cfg


def build_mps_env() -> dict:
    env = os.environ.copy()
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
    env["PYTORCH_MPS_HIGH_WATERMARK_RATIO"] = "0.0"
    env["SVFR_ATTN_BACKEND"] = "sdpa"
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


def find_svfr_output_video(output_dir: Path) -> Path | None:
    videos = sorted(
        p for p in output_dir.rglob("*")
        if p.is_file() and p.suffix.lower() in {".mp4", ".mkv", ".mov", ".avi"}
    )
    if videos:
        # Prefer largest / non-mask final video
        videos.sort(key=lambda p: p.stat().st_size, reverse=True)
        return videos[0]
    return None


def main() -> None:
    parser = argparse.ArgumentParser(description="OmniScale Studio SVFR (CVPR 2025) Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--is-dir", action="store_true")
    parser.add_argument("--task-ids", default="0", help="0 | 0,1 | 0,1,2")
    parser.add_argument("--crop-face-region", action="store_true")
    parser.add_argument("--steps", type=int, default=25)
    parser.add_argument("--overlap", type=int, default=6)
    parser.add_argument("--guidance-scale", type=float, default=2.5)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--fp16", action="store_true")
    parser.add_argument("--mask-path", default="")
    parser.add_argument("--weights-dir", default="")
    parser.add_argument("--lora-json", default="")
    parser.add_argument("--fps", type=float, default=24.0)
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir).resolve()
    entry_script, cfg_path = locate_svfr_entry(runtime_dir)
    repo_root = entry_script.parent
    env = build_mps_env()
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import lora_adapter_helper as lora_helper
    loras = lora_helper.validate_and_log_loras(lora_helper.parse_lora_json(args.lora_json), "SVFR")
    env.update(lora_helper.build_lora_env_overlay(loras))
    if args.weights_dir:
        env["SVFR_WEIGHTS_DIR"] = str(Path(args.weights_dir).expanduser())

    in_path = Path(args.input).resolve()
    out_path = Path(args.output).resolve()
    help_text = probe_supported_flags(entry_script, env)

    with tempfile.TemporaryDirectory(prefix="omniscale_svfr_") as tmp:
        tmp_dir = Path(tmp)
        svfr_out_dir = tmp_dir / "svfr_results"
        svfr_out_dir.mkdir(parents=True, exist_ok=True)

        # Pack frame directory or single image into a lossless temporary video for SVFR's temporal diffusion pipeline
        src_frames: list[Path] = []
        if args.is_dir:
            src_frames = sorted(
                p for p in in_path.iterdir()
                if p.is_file() and p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}
            )
            if not src_frames:
                raise RuntimeError(f"SVFR 輸入資料夾為空：{in_path}")
            packed_video = tmp_dir / "chunk_in.mp4"
            pack_cmd = [
                args.ffmpeg, "-y", "-v", "error",
                "-framerate", f"{max(1.0, args.fps):.4f}",
                "-i", str(in_path / "frame_%08d.png"),
                "-c:v", "libx264", "-crf", "10", "-preset", "ultrafast", "-pix_fmt", "yuv420p",
                str(packed_video),
            ]
            if subprocess.run(pack_cmd).returncode != 0:
                # Fallback glob if filenames aren't frame_%08d.png
                lst = tmp_dir / "frames.txt"
                lst.write_text("\n".join(f"file '{p.as_posix()}'" for p in src_frames), encoding="utf-8")
                subprocess.check_call([
                    args.ffmpeg, "-y", "-v", "error",
                    "-f", "concat", "-safe", "0", "-r", f"{max(1.0, args.fps):.4f}",
                    "-i", str(lst),
                    "-c:v", "libx264", "-crf", "10", "-preset", "ultrafast", "-pix_fmt", "yuv420p",
                    str(packed_video),
                ])
            svfr_input = packed_video
        elif in_path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}:
            packed_video = tmp_dir / "single_in.mp4"
            subprocess.check_call([
                args.ffmpeg, "-y", "-v", "error",
                "-loop", "1", "-t", "0.25", "-r", "8", "-i", str(in_path),
                "-c:v", "libx264", "-crf", "10", "-preset", "ultrafast", "-pix_fmt", "yuv420p",
                str(packed_video),
            ])
            svfr_input = packed_video
        else:
            svfr_input = in_path

        cmd = [sys.executable, "-B", str(entry_script)]
        if cfg_path and "--config" in help_text:
            cmd.extend(["--config", str(cfg_path)])
        if "--task_ids" in help_text or not help_text:
            cmd.extend(["--task_ids", args.task_ids])
        cmd.extend(["--input_path", str(svfr_input), "--output_dir", str(svfr_out_dir)])
        if args.crop_face_region and ("--crop_face_region" in help_text or not help_text):
            cmd.append("--crop_face_region")
        if args.mask_path and "--mask_path" in help_text:
            cmd.extend(["--mask_path", args.mask_path])
        if "--num_inference_steps" in help_text:
            cmd.extend(["--num_inference_steps", str(args.steps)])
        elif "--steps" in help_text:
            cmd.extend(["--steps", str(args.steps)])
        if "--overlap" in help_text:
            cmd.extend(["--overlap", str(args.overlap)])
        if "--guidance_scale" in help_text:
            cmd.extend(["--guidance_scale", f"{args.guidance_scale:.2f}"])
        if "--seed" in help_text:
            cmd.extend(["--seed", str(args.seed)])
        if args.fp16 and "--fp16" in help_text:
            cmd.append("--fp16")
        cmd.extend(lora_helper.build_lora_cli_args(loras, help_text))

        print(
            f"[SVFR] 啟動統一時序視訊人臉修復 (task_ids={args.task_ids} · steps={args.steps} · overlap={args.overlap} · Apple MPS)...",
            flush=True,
        )

        # Preflight check: verify required Python packages & inject macOS ARM `decord` OpenCV shim if `decord` wheel is missing
        import importlib.util
        required_pkgs = ["torch", "diffusers", "transformers", "einops", "omegaconf", "insightface", "ultralytics", "cv2"]
        missing_pkgs = [p for p in required_pkgs if importlib.util.find_spec(p) is None]
        if missing_pkgs:
            venv_hint = repo_root / ".venv"
            raise RuntimeError(
                f"SVFR Python 環境缺少套件：{', '.join(missing_pkgs)}（目前 Python：{sys.executable}）。\n"
                f"請先於終端機建立 SVFR 獨立環境：\n"
                f"  python3 -m venv \"{venv_hint}\" && \"{venv_hint}/bin/pip\" install torch torchvision diffusers transformers einops omegaconf insightface onnxruntime ultralytics opencv-python huggingface_hub\n"
                "（OmniScale 會自動優先偵測該 .venv；若暫時不想使用 SVFR，可於「模型與參數 → 畫質/人臉/LoRA」將人臉修復設為「關閉」。）"
            )

        if importlib.util.find_spec("decord") is None:
            shim_dir = tmp_dir / "macos_shims"
            shim_dir.mkdir(parents=True, exist_ok=True)
            (shim_dir / "decord.py").write_text(
                "import cv2, numpy as np\n"
                "def cpu(idx=0): return 'cpu'\n"
                "class _NDArray:\n"
                "    def __init__(self, arr): self._arr = arr\n"
                "    def asnumpy(self): return self._arr\n"
                "class VideoReader:\n"
                "    def __init__(self, uri, ctx=None, **kw):\n"
                "        cap = cv2.VideoCapture(str(uri))\n"
                "        self._fps = cap.get(cv2.CAP_PROP_FPS) or 24.0\n"
                "        self._frames = []\n"
                "        while True:\n"
                "            ok, f = cap.read()\n"
                "            if not ok: break\n"
                "            self._frames.append(cv2.cvtColor(f, cv2.COLOR_BGR2RGB))\n"
                "        cap.release()\n"
                "    def __len__(self): return len(self._frames)\n"
                "    def get_avg_fps(self): return float(self._fps)\n"
                "    def __getitem__(self, idx): return _NDArray(self._frames[idx])\n"
                "    def get_batch(self, indices):\n"
                "        arr = np.stack([self._frames[int(i)] for i in indices], axis=0)\n"
                "        return _NDArray(arr)\n",
                encoding="utf-8",
            )
            prev_pp = env.get("PYTHONPATH", "")
            env["PYTHONPATH"] = f"{shim_dir}{os.pathsep}{prev_pp}" if prev_pp else str(shim_dir)
            print("[SVFR] 偵測到 macOS ARM 未安裝 decord，已自動啟用內建 OpenCV decord 相容層。", flush=True)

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
                f"SVFR infer.py 執行失敗 (exit={rc})：\n{detail}\n\n"
                "若為缺少權重檔，請將 SVFR 模型權重（svd_xt / unet.pth / id_linear.pth / insightface_glint360k.pth / yoloface_v5m.pt）置於 SVFR 的 models/ 目錄。"
            )

        out_vid = find_svfr_output_video(svfr_out_dir)
        if out_vid is None:
            raise RuntimeError(f"SVFR 未產出修復影片（輸出目錄：{svfr_out_dir}）")

        if args.is_dir:
            out_path.mkdir(parents=True, exist_ok=True)
            unpack_dir = tmp_dir / "unpacked"
            unpack_dir.mkdir(parents=True, exist_ok=True)
            subprocess.check_call([
                args.ffmpeg, "-y", "-v", "error",
                "-i", str(out_vid),
                "-fps_mode", "passthrough",
                "-compression_level", "0",
                str(unpack_dir / "frame_%08d.png"),
            ])
            unpacked = sorted(unpack_dir.glob("frame_*.png"))
            for idx, src in enumerate(src_frames):
                dst = out_path / src.name
                if idx < len(unpacked):
                    shutil.copy2(unpacked[idx], dst)
                else:
                    shutil.copy2(src, dst)
        elif out_path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            subprocess.check_call([
                args.ffmpeg, "-y", "-v", "error",
                "-i", str(out_vid),
                "-frames:v", "1",
                str(out_path),
            ])
        else:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(out_vid, out_path)

        print(f"[SVFR] ✅ 時序人臉修復完成：{out_path.name}", flush=True)


if __name__ == "__main__":
    main()
