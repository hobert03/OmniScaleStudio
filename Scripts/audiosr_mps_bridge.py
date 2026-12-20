#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - AudioSR (haoheliu/versatile_audio_super_resolution) Apple Silicon MPS Bridge.
48 kHz Versatile Diffusion Audio Super-Resolution:
- Supports `basic` (general music/SFX/movie audio) and `speech` (vocals & Cantonese/Mandarin/Japanese dialogue)
- Preserves true Stereo imaging by running L & R channels independently when `--preserve-stereo` is set
- Automatically slices long audio/movies into 10.24s overlapping windows with smooth Hann crossfade to prevent OOM
- Uses Apple Silicon MPS (`-d mps`) with `PYTORCH_ENABLE_MPS_FALLBACK=1`
- Redirects all caches to ~/Library/Caches/OmniScaleStudio/ (100% App Translocation read-only safe!)
- Upstream repo: https://github.com/haoheliu/versatile_audio_super_resolution
"""

import argparse
import math
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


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


def resolve_audiosr_runner(runtime_dir: Path, env: dict) -> tuple[list[str], dict]:
    """Finds `audiosr` CLI or module inside runtime_dir / venv / PATH."""
    for cand in (
        runtime_dir / ".venv" / "bin" / "audiosr",
        runtime_dir / "venv" / "bin" / "audiosr",
    ):
        if cand.is_file() and os.access(cand, os.X_OK):
            return [str(cand)], env

    sys_cli = shutil.which("audiosr", path=env.get("PATH", ""))
    if sys_cli:
        return [sys_cli], env

    # Add downloaded repo to PYTHONPATH for `python3 -B -m audiosr`
    for sub in (runtime_dir, runtime_dir / "versatile_audio_super_resolution-main", runtime_dir / "versatile_audio_super_resolution-master"):
        if (sub / "audiosr").is_dir():
            prev = env.get("PYTHONPATH", "")
            env["PYTHONPATH"] = f"{sub}{os.pathsep}{prev}" if prev else str(sub)
            return [sys.executable, "-B", "-m", "audiosr"], env

    raise FileNotFoundError(
        f"找不到 AudioSR 執行程式或套件（搜尋目錄：{runtime_dir}）。\n"
        "請先於「引擎與模型庫」安裝 AudioSR，或於 Python 環境執行 `pip install audiosr`。"
    )


def probe_duration_and_channels(ffmpeg: str, audio_path: Path) -> tuple[float, int]:
    ffprobe = str(Path(ffmpeg).with_name("ffprobe"))
    if not Path(ffprobe).exists():
        ffprobe = shutil.which("ffprobe") or "ffprobe"
    res = subprocess.run(
        [
            ffprobe, "-v", "error", "-select_streams", "a:0",
            "-show_entries", "stream=channels,duration",
            "-of", "default=noprint_wrappers=1",
            str(audio_path),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    channels = 2
    duration = 10.0
    for line in res.stdout.splitlines():
        if line.startswith("channels="):
            try:
                channels = int(line.split("=", 1)[1].strip())
            except ValueError:
                pass
        elif line.startswith("duration="):
            try:
                val = float(line.split("=", 1)[1].strip())
                if val > 0:
                    duration = val
            except ValueError:
                pass
    return duration, channels


def run_audiosr_on_mono_wav(
    runner_cmd: list[str],
    env: dict,
    ffmpeg: str,
    mono_wav: Path,
    out_wav: Path,
    model_name: str,
    device: str,
    ddim_steps: int,
    guidance_scale: float,
    seed: int,
    chunk_seconds: float,
    work_dir: Path,
) -> None:
    duration, _ = probe_duration_and_channels(ffmpeg, mono_wav)
    overlap = 0.40 if duration > chunk_seconds + 0.5 else 0.0
    step = max(2.0, chunk_seconds - overlap)
    num_chunks = max(1, math.ceil(max(0.1, duration - overlap) / step)) if duration > chunk_seconds + 0.5 else 1

    if num_chunks == 1:
        save_dir = work_dir / f"sr_{mono_wav.stem}"
        save_dir.mkdir(parents=True, exist_ok=True)
        cmd = runner_cmd + [
            "-i", str(mono_wav),
            "-s", str(save_dir),
            "--model_name", model_name,
            "-d", device,
            "--ddim_steps", str(ddim_steps),
            "-gs", f"{guidance_scale:.2f}",
            "--seed", str(seed),
        ]
        proc = subprocess.run(cmd, env=env)
        if proc.returncode != 0:
            raise RuntimeError(f"AudioSR 推論失敗 (exit={proc.returncode})")
        produced = sorted(save_dir.rglob("*.wav"), key=lambda p: p.stat().st_size, reverse=True)
        if not produced:
            raise RuntimeError("AudioSR 未輸出 48 kHz WAV 檔案")
        shutil.copy2(produced[0], out_wav)
        return

    # Long audio: chunk -> AudioSR -> smooth acrossfade stitch via FFmpeg!
    chunk_outputs: list[Path] = []
    for idx in range(num_chunks):
        t0 = idx * step
        seg_dur = min(chunk_seconds, max(0.5, duration - t0))
        seg_in = work_dir / f"{mono_wav.stem}_seg{idx:04d}.wav"
        save_dir = work_dir / f"{mono_wav.stem}_out{idx:04d}"
        save_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            [
                ffmpeg, "-y", "-v", "error",
                "-ss", f"{t0:.4f}", "-t", f"{seg_dur:.4f}",
                "-i", str(mono_wav),
                "-ar", "48000", "-ac", "1", "-c:a", "pcm_s24le",
                str(seg_in),
            ],
            check=True,
        )
        print(f"🎵 [AudioSR] 處理分段 {idx + 1}/{num_chunks} ({t0:.1f}s–{t0 + seg_dur:.1f}s)...", flush=True)
        cmd = runner_cmd + [
            "-i", str(seg_in),
            "-s", str(save_dir),
            "--model_name", model_name,
            "-d", device,
            "--ddim_steps", str(ddim_steps),
            "-gs", f"{guidance_scale:.2f}",
            "--seed", str(seed),
        ]
        proc = subprocess.run(cmd, env=env)
        if proc.returncode != 0:
            raise RuntimeError(f"AudioSR 分段 {idx + 1} 推論失敗 (exit={proc.returncode})")
        produced = sorted(save_dir.rglob("*.wav"), key=lambda p: p.stat().st_size, reverse=True)
        if not produced:
            raise RuntimeError(f"AudioSR 分段 {idx + 1} 未產生 WAV 輸出")
        chunk_outputs.append(produced[0])

    # Crossfade-stitch all chunks back into a seamless 48 kHz mono WAV
    cur = chunk_outputs[0]
    for i in range(1, len(chunk_outputs)):
        nxt = chunk_outputs[i]
        merged = work_dir / f"{mono_wav.stem}_stitch_{i:04d}.wav"
        subprocess.run(
            [
                ffmpeg, "-y", "-v", "error",
                "-i", str(cur), "-i", str(nxt),
                "-filter_complex", f"[0:a][1:a]acrossfade=d={overlap:.3f}:c1=tri:c2=tri",
                "-ar", "48000", "-ac", "1", "-c:a", "pcm_s24le",
                str(merged),
            ],
            check=True,
        )
        cur = merged
    shutil.copy2(cur, out_wav)


def main() -> None:
    parser = argparse.ArgumentParser(description="OmniScale Studio AudioSR 48 kHz Apple Silicon MPS Bridge")
    parser.add_argument("--runtime-dir", required=True)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--audio-stream-index", type=int, default=0)
    parser.add_argument("--model-name", default="basic", choices=["basic", "speech"])
    parser.add_argument("--device", default="mps", choices=["auto", "mps", "cpu"])
    parser.add_argument("--ddim-steps", type=int, default=50)
    parser.add_argument("--guidance-scale", type=float, default=3.5)
    parser.add_argument("--chunk-seconds", type=float, default=10.24)
    parser.add_argument("--preserve-stereo", action="store_true")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir).resolve()
    env = build_mps_env()
    runner_cmd, env = resolve_audiosr_runner(runtime_dir, env)
    device = "mps" if args.device in {"auto", "mps"} else "cpu"

    in_path = Path(args.input).resolve()
    out_path = Path(args.output).resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)

    print(
        f"🎧 [AudioSR · Apple Silicon {device.upper()}] 啟動 48 kHz AI 音訊超分辨率："
        f"model={args.model_name} | steps={args.ddim_steps} | gs={args.guidance_scale:.1f} | stereo={args.preserve_stereo}",
        flush=True,
    )

    with tempfile.TemporaryDirectory(prefix="omniscale_audiosr_") as tmp_s:
        tmp_dir = Path(tmp_s)
        extracted = tmp_dir / "extracted.wav"
        subprocess.run(
            [
                args.ffmpeg, "-y", "-v", "error",
                "-i", str(in_path),
                "-map", f"0:a:{args.audio_stream_index}",
                "-ar", "48000", "-c:a", "pcm_s24le",
                str(extracted),
            ],
            check=True,
        )

        _, ch = probe_duration_and_channels(args.ffmpeg, extracted)
        if args.preserve_stereo and ch >= 2:
            left_in = tmp_dir / "ch_L.wav"
            right_in = tmp_dir / "ch_R.wav"
            left_out = tmp_dir / "ch_L_sr.wav"
            right_out = tmp_dir / "ch_R_sr.wav"
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-i", str(extracted),
                    "-filter_complex", "[0:a]channelsplit=channel_layout=stereo[FL][FR]",
                    "-map", "[FL]", "-c:a", "pcm_s24le", str(left_in),
                    "-map", "[FR]", "-c:a", "pcm_s24le", str(right_in),
                ],
                check=True,
            )
            run_audiosr_on_mono_wav(
                runner_cmd, env, args.ffmpeg, left_in, left_out,
                args.model_name, device, args.ddim_steps, args.guidance_scale, args.seed, args.chunk_seconds, tmp_dir,
            )
            run_audiosr_on_mono_wav(
                runner_cmd, env, args.ffmpeg, right_in, right_out,
                args.model_name, device, args.ddim_steps, args.guidance_scale, args.seed, args.chunk_seconds, tmp_dir,
            )
            final_wav = tmp_dir / "stereo_48k.wav"
            subprocess.run(
                [
                    args.ffmpeg, "-y", "-v", "error",
                    "-i", str(left_out), "-i", str(right_out),
                    "-filter_complex", "[0:a][1:a]join=inputs=2:channel_layout=stereo[a]",
                    "-map", "[a]", "-ar", "48000", "-c:a", "pcm_s24le",
                    str(final_wav),
                ],
                check=True,
            )
        else:
            mono_in = tmp_dir / "mono_in.wav"
            final_wav = tmp_dir / "mono_48k.wav"
            subprocess.run(
                [args.ffmpeg, "-y", "-v", "error", "-i", str(extracted), "-ac", "1", "-ar", "48000", "-c:a", "pcm_s24le", str(mono_in)],
                check=True,
            )
            run_audiosr_on_mono_wav(
                runner_cmd, env, args.ffmpeg, mono_in, final_wav,
                args.model_name, device, args.ddim_steps, args.guidance_scale, args.seed, args.chunk_seconds, tmp_dir,
            )

        ext = out_path.suffix.lower()
        codec_args = ["-c:a", "flac", "-compression_level", "5"] if ext == ".flac" else ["-c:a", "pcm_s24le"]
        subprocess.run(
            [args.ffmpeg, "-y", "-v", "error", "-i", str(final_wav), "-ar", "48000", *codec_args, str(out_path)],
            check=True,
        )
        print(f"✅ [AudioSR] 48 kHz AI 音訊超分完成：{out_path.name}", flush=True)


if __name__ == "__main__":
    main()
