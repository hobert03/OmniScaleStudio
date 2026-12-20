#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - Headless 2TO5.1 / 2TO7.1 Surround Audio Bridge.
Directly drives the integrated 2TO5.1-OR-2TO7.1-macos AI stem separator and
reference-grade 48kHz decorrelated 5.1 / 7.1 surround mixing engine.

Supports:
- Standalone stereo audio -> 5.1 / 7.1 FLAC / E-AC-3 / AC-3 / AAC
- Video stereo track extraction -> 5.1 / 7.1 surround track for remuxing
- Apple Silicon MPS acceleration OR CPU mode (for zero-contention concurrent video upscaling!)
- Memory-safe FFmpeg filtergraph fallback for long movies on 8GB unified memory Macs
"""

import argparse
import math
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def resolve_stem_file(stems_dir: Path, stem_name: str) -> Path | None:
    """Locate separated stem file produced by separator/inference.py."""
    for ext in (".wav", ".flac"):
        direct = stems_dir / f"{stem_name}{ext}"
        if direct.exists():
            return direct
    for p in sorted(stems_dir.rglob("*")):
        if p.is_file() and p.suffix.lower() in {".wav", ".flac"}:
            stem_lower = p.stem.lower()
            if stem_lower == stem_name.lower() or stem_lower.endswith(f"_{stem_name.lower()}"):
                return p
    return None


def export_with_ffmpeg_low_mem(
    ffmpeg: str,
    stems_dir: Path,
    channel_config: dict,
    channel_count: int,
    output_wav_or_flac: Path,
    sample_rate: int = 48000,
) -> None:
    if channel_count == 5:
        order = [
            ("left_front", "FL"),
            ("right_front", "FR"),
            ("center", "FC"),
            ("lfe", "LFE"),
            ("left_surround", "BL"),
            ("right_surround", "BR"),
        ]
        layout = "5.1"
    else:
        order = [
            ("left_front", "FL"),
            ("right_front", "FR"),
            ("center", "FC"),
            ("lfe", "LFE"),
            ("rear_left_surround", "BL"),
            ("rear_right_surround", "BR"),
            ("left_surround", "SL"),
            ("right_surround", "SR"),
        ]
        layout = "7.1"

    stem_files: dict[str, Path] = {}
    for ch_key, _ in order:
        for s in channel_config.get(ch_key, {}).get("sources", []):
            sname = s.get("source")
            if sname and sname not in stem_files:
                fpath = resolve_stem_file(stems_dir, sname)
                if fpath:
                    stem_files[sname] = fpath

    if not stem_files:
        raise FileNotFoundError(f"在 {stems_dir} 找不到任何分離後的分軌檔案")

    stem_list = list(stem_files.keys())
    stem_idx = {name: i for i, name in enumerate(stem_list)}
    filters = []
    extra_streams = []
    next_ch = len(stem_list) * 2
    pan_terms = []

    for ch_key, ff_ch in order:
        sources = channel_config.get(ch_key, {}).get("sources", [])
        valid = [s for s in sources if s.get("source") in stem_idx and float(s.get("volume", 1.0)) > 0]
        if not valid:
            pan_terms.append(f"{ff_ch}=0*c0")
            continue
        scale = 1.0 / math.sqrt(len(valid))
        exprs = []
        for s in valid:
            idx = stem_idx[s["source"]]
            vol = float(s.get("volume", 1.0)) * scale
            ctype = s.get("channel", "mono")
            lp = s.get("lowpass_hz")
            c_l = f"c{idx * 2}"
            c_r = f"c{idx * 2 + 1}"
            if lp:
                tag = f"lp{len(extra_streams)}"
                if ctype == "left":
                    ch_expr = "c0"
                elif ctype == "right":
                    ch_expr = "c1"
                elif ctype == "side":
                    ch_expr = "0.5*c0-0.5*c1"
                else:
                    ch_expr = "0.5*c0+0.5*c1"
                filters.append(f"[{idx}:a]pan=mono|c0={ch_expr},lowpass=f={int(lp)}[{tag}]")
                extra_streams.append(f"[{tag}]")
                exprs.append(f"{vol:.6f}*c{next_ch}")
                next_ch += 1
            else:
                if ctype == "left":
                    exprs.append(f"{vol:.6f}*{c_l}")
                elif ctype == "right":
                    exprs.append(f"{vol:.6f}*{c_r}")
                elif ctype == "side":
                    exprs.append(f"{0.5 * vol:.6f}*{c_l}-{0.5 * vol:.6f}*{c_r}")
                else:
                    exprs.append(f"{0.5 * vol:.6f}*{c_l}+{0.5 * vol:.6f}*{c_r}")
        pan_terms.append(f"{ff_ch}=" + "+".join(exprs))

    base_inputs = "".join(f"[{i}:a]" for i in range(len(stem_list)))
    all_inputs = base_inputs + "".join(extra_streams)
    total_inputs = len(stem_list) + len(extra_streams)
    merge_filter = (
        f"{all_inputs}amerge=inputs={total_inputs},"
        f"pan={layout}|{'|'.join(pan_terms)},"
        f"aresample={sample_rate}:resampler=soxr:async=1,"
        f"aformat=channel_layouts={layout}:sample_rates={sample_rate}[out]"
    )
    filters.append(merge_filter)

    cmd = [ffmpeg, "-nostdin", "-y"]
    for name in stem_list:
        cmd.extend(["-i", str(stem_files[name])])
    cmd.extend([
        "-filter_complex", ";".join(filters),
        "-map", "[out]",
        "-c:a", "flac",
        "-compression_level", "5",
        str(output_wav_or_flac),
    ])
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode != 0:
        raise RuntimeError(f"FFmpeg 低記憶體環繞混音失敗：{proc.stderr.decode('utf-8', 'ignore')[-500:]}")


def encode_final_audio(ffmpeg: str, src_flac: Path, dst_path: Path, codec: str, channel_count: int) -> None:
    dst_path.parent.mkdir(parents=True, exist_ok=True)
    target_layout = "7.1" if channel_count == 7 else "5.1"

    # Always normalize through FFmpeg with explicit channel layout (5.1 / 7.1) & fixed Lavc framing!
    # Raw libsndfile 8-ch FLAC lacks Lavc fixed frame_size / seektable and causes mid-playback silence when remuxed.
    # Also note: FFmpeg's built-in eac3 & ac3 encoders ONLY support up to 5.1 (never 7.1); for 7.1 cleanly fall back
    # to 7.1 AAC 640kbps (or 7.1 FLAC if output is .flac).
    ff_codec = codec
    if codec == "flac":
        extra_args = ["-c:a", "flac", "-compression_level", "5"]
    elif codec in ("eac3", "ac3"):
        if channel_count == 7:
            if dst_path.suffix.lower() == ".flac":
                ff_codec = "flac"
                extra_args = ["-c:a", "flac", "-compression_level", "5"]
                print("[2TO7.1] ℹ️ FFmpeg E-AC-3/AC-3 編碼器最高僅支援 5.1，已自動改用無損 7.1 FLAC。", flush=True)
            else:
                ff_codec = "aac"
                extra_args = ["-c:a", "aac", "-b:a", "640k"]
                print("[2TO7.1] ℹ️ FFmpeg E-AC-3/AC-3 編碼器最高僅支援 5.1，已自動改用高相容 7.1 AAC 640kbps 防止斷音。", flush=True)
        elif codec == "eac3":
            extra_args = ["-c:a", "eac3", "-b:a", "640k"]
        else:
            extra_args = ["-c:a", "ac3", "-b:a", "640k"]
    else:
        extra_args = ["-c:a", "aac", "-b:a", "640k" if channel_count == 7 else "512k"]

    tmp_norm = dst_path.with_name(f".norm_{dst_path.name}") if src_flac == dst_path else dst_path
    # If caller passed .eac3/.ac3 path for 7.1 fallback to AAC, force adts/mp4 muxer safely via extension or explicit -f adts
    if ff_codec == "aac" and tmp_norm.suffix.lower() in (".eac3", ".ac3"):
        extra_args = ["-c:a", "aac", "-b:a", "640k", "-f", "adts"]

    cmd = [
        ffmpeg, "-nostdin", "-y",
        "-i", str(src_flac),
        "-af", f"aformat=channel_layouts={target_layout}:sample_rates=48000",
        "-ar", "48000",
    ] + extra_args + [str(tmp_norm)]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if proc.returncode != 0:
        raise RuntimeError(f"FFmpeg 環繞音訊編碼失敗 ({ff_codec})：{proc.stderr.decode('utf-8', 'ignore')[-500:]}")
    if tmp_norm != dst_path:
        os.replace(tmp_norm, dst_path)


def main():
    parser = argparse.ArgumentParser(description="OmniScale Studio 2TO5.1 / 2TO7.1 Surround Audio Bridge")
    parser.add_argument("--runtime-dir", required=True, help="Path to 2TO5.1-OR-2TO7.1-macos root")
    parser.add_argument("--input", required=True, help="Input audio or video file")
    parser.add_argument("--output", required=True, help="Output surround audio path")
    parser.add_argument("--channels", type=int, choices=[5, 7], default=5, help="5 for 5.1, 7 for 7.1")
    parser.add_argument("--mode", choices=["cinematic", "music"], default="cinematic")
    parser.add_argument("--model-type", required=True, help="bandit_v2 | dbs_tiger | sfc_locoformer | bs_roformer")
    parser.add_argument("--model-file", required=True, help="Checkpoint filename inside separator/models/")
    parser.add_argument("--config-file", required=True, help="Config YAML filename inside separator/configs/")
    parser.add_argument("--extract-instrumental", action="store_true")
    parser.add_argument("--device", choices=["auto", "mps", "cpu"], default="auto")
    parser.add_argument("--codec", choices=["flac", "eac3", "ac3", "aac"], default="flac")
    parser.add_argument("--memory-safe", action="store_true")
    parser.add_argument("--audio-stream-index", type=int, default=0, help="0-based audio stream ordinal (0:a:N) for multi-track MKV/MP4")
    parser.add_argument("--stems-export-dir", default="", help="Move separated stems (*.wav/*.flac) here and delete temp")
    parser.add_argument("--ffmpeg", default="/opt/homebrew/bin/ffmpeg")
    args = parser.parse_args()

    runtime_dir = Path(args.runtime_dir).resolve()
    sys.path.insert(0, str(runtime_dir))

    # Ensure Homebrew ffmpeg is visible to pydub / librosa and redirect ALL caches
    # out of the .app bundle (which is read-only under /Applications & macOS App Translocation).
    os.environ["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + os.environ.get("PATH", "")
    os.environ["PYTHONDONTWRITEBYTECODE"] = "1"
    sys.dont_write_bytecode = True

    def _writable_cache_dir(subpath: str) -> Path:
        for base in (
            Path.home() / "Library" / "Caches" / "OmniScaleStudio",
            Path(tempfile.gettempdir()) / "OmniScaleStudio",
        ):
            target = base / subpath
            try:
                target.mkdir(parents=True, exist_ok=True)
                return target
            except OSError:
                continue
        fallback = Path(tempfile.mkdtemp(prefix=f"omniscale_{subpath}_"))
        return fallback

    mpl_cache = _writable_cache_dir("mpl_cache")
    xdg_cache = _writable_cache_dir("xdg_cache")
    numba_cache = _writable_cache_dir("numba_cache")
    joblib_tmp = _writable_cache_dir("joblib_tmp")
    os.environ["MPLCONFIGDIR"] = str(mpl_cache)
    os.environ["XDG_CACHE_HOME"] = str(xdg_cache)
    os.environ["NUMBA_CACHE_DIR"] = str(numba_cache)
    os.environ["JOBLIB_TEMP_FOLDER"] = str(joblib_tmp)

    import torch
    import soundfile as sf
    import numpy as np
    import soxr
    from pydub import AudioSegment
    from web_core.channel_layouts import get_default_channel_config
    import web_core.audio_mixing as _audio_mixing
    from web_core.audio_mixing import load_source_audio, generate_preview_audio

    # Ensure 44.1kHz -> 48kHz resampling scales to full 32-bit range when packing sample_width=4
    # (prevents -96 dB dynamic-range collapse even when updating an older .app via CodePatch.zip!)
    def _fixed_resample(audio, target_rate):
        if audio.frame_rate == target_rate:
            return audio
        channels = audio.channels
        in_scale = float(1 << (audio.sample_width * 8 - 1))
        samples = np.array(audio.get_array_of_samples(), dtype=np.float32) / in_scale
        frames = samples.reshape(-1, channels)
        resampled = soxr.resample(frames, audio.frame_rate, target_rate, quality="VHQ")
        peak = float(np.max(np.abs(resampled))) if resampled.size else 0.0
        if peak > 1.0:
            resampled = resampled / peak
        out_scale = float(1 << 31)
        rebuilt = np.clip(resampled * out_scale, -out_scale, out_scale - 1).astype(np.int32)
        return AudioSegment(data=rebuilt.tobytes(), sample_width=4, frame_rate=target_rate, channels=channels)

    _audio_mixing.resample_segment_high_quality = _fixed_resample

    use_cpu = (args.device == "cpu") or (args.device == "auto" and not torch.backends.mps.is_available())
    if args.device == "mps" and not torch.backends.mps.is_available():
        print("[2TO5.1/7.1] ⚠️ 目前環境未啟用 MPS，自動回退至 CPU 推論", flush=True)
        use_cpu = True

    device_label = "CPU" if use_cpu else "Apple Silicon MPS"
    print(f"[2TO5.1/7.1] 啟動 AI 音源分離（{args.model_file} · {args.mode} · {args.channels}.1 · 裝置：{device_label}）", flush=True)

    config_path = runtime_dir / "separator" / "configs" / args.config_file
    model_path = runtime_dir / "separator" / "models" / args.model_file
    inference_script = runtime_dir / "separator" / "inference.py"

    if not model_path.exists():
        raise FileNotFoundError(f"找不到分離模型權重：{model_path}")
    if not config_path.exists():
        raise FileNotFoundError(f"找不到分離模型設定：{config_path}")

    with tempfile.TemporaryDirectory(prefix="omniscale_surround_") as tmp:
        tmp_dir = Path(tmp)
        in_dir = tmp_dir / "in"
        stems_dir = tmp_dir / "stems"
        in_dir.mkdir(parents=True, exist_ok=True)
        stems_dir.mkdir(parents=True, exist_ok=True)

        # 1. Extract / normalize stereo 48kHz WAV from the requested audio track ordinal (supports MKV multi-audio!)
        extracted_wav = in_dir / "track.wav"
        track_idx = max(0, int(args.audio_stream_index))
        print(f"[2TO5.1/7.1] 正在擷取音訊軌 0:a:{track_idx} 並正規化為 48kHz 立體聲...", flush=True)
        ext_cmd = [
            args.ffmpeg, "-nostdin", "-y",
            "-i", args.input,
            "-map", f"0:a:{track_idx}",
            "-vn", "-sn", "-dn",
            "-ac", "2", "-ar", "48000",
            "-c:a", "pcm_s16le",
            str(extracted_wav),
        ]
        ext_proc = subprocess.run(ext_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if (ext_proc.returncode != 0 or not extracted_wav.exists()) and track_idx > 0:
            # Fallback to 0:a:0 if requested stream ordinal is out of range
            ext_cmd[5] = "0:a:0"
            ext_proc = subprocess.run(ext_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if ext_proc.returncode != 0 or not extracted_wav.exists():
            raise RuntimeError(f"擷取音訊失敗：{ext_proc.stderr.decode('utf-8', 'ignore')[-400:]}")

        # Estimate audio duration for memory guard
        info = sf.info(str(extracted_wav))
        duration_sec = info.frames / max(1, info.samplerate)
        print(f"[2TO5.1/7.1] 音訊長度 {duration_sec:.1f} 秒，開始執行 AI 分軌推論...", flush=True)

        # 2. Run separator/inference.py
        sep_cmd = [
            sys.executable, "-B", "-X", "utf8",
            str(inference_script),
            "--model_type", args.model_type,
            "--config_path", str(config_path),
            "--start_check_point", str(model_path),
            "--input_folder", str(in_dir),
            "--store_dir", str(stems_dir),
            "--disable_detailed_pbar",
        ]
        if args.extract_instrumental:
            sep_cmd.append("--extract_instrumental")
        if use_cpu:
            sep_cmd.append("--force_cpu")

        sep_proc = subprocess.run(sep_cmd, cwd=str(runtime_dir))
        if sep_proc.returncode != 0:
            raise RuntimeError(f"AI 音源分離執行失敗 (exit={sep_proc.returncode})")

        # separator/inference.py may place stems directly in stems_dir or stems_dir/track/
        effective_stems_dir = stems_dir
        nested = stems_dir / "track"
        if nested.is_dir():
            effective_stems_dir = nested

        # 3. Mix separated stems into reference-grade 5.1 / 7.1 48kHz FLAC
        channel_config = get_default_channel_config(args.channels, source_layout=args.mode)
        mixed_flac = tmp_dir / f"mixed_{args.channels}1.flac"

        # Use low-memory FFmpeg streaming mixer if memory_safe is enabled and track > 10 minutes
        if args.memory_safe and duration_sec > 600:
            print("[2TO5.1/7.1] 長片記憶體保護啟動：改用串流 FFmpeg 環繞混音引擎...", flush=True)
            export_with_ffmpeg_low_mem(
                ffmpeg=args.ffmpeg,
                stems_dir=effective_stems_dir,
                channel_config=channel_config,
                channel_count=args.channels,
                output_wav_or_flac=mixed_flac,
                sample_rate=48000,
            )
        else:
            print(f"[2TO5.1/7.1] 正在執行參考級 {args.channels}.1 去相關空間混音（soxr 48kHz + 120Hz LFE + FIR 去相關）...", flush=True)
            expected_stems = ["speech", "music", "sfx"] if args.mode == "cinematic" else [
                "vocals", "bass", "drums", "guitar", "piano", "other", "instrumental"
            ]
            source_segments = load_source_audio(str(effective_stems_dir), source_names=expected_stems)
            if not source_segments:
                raise RuntimeError(f"在 {effective_stems_dir} 讀取不到任何分軌音檔（預期：{expected_stems}）")
            multi_channel = generate_preview_audio(
                source_segments,
                channel_config,
                args.channels,
                sample_rate=48000,
            )
            sf.write(str(mixed_flac), multi_channel, 48000, format="FLAC")

        # 4. Encode to target codec (FLAC / E-AC-3 / AC-3 / AAC)
        out_path = Path(args.output)
        print(f"[2TO5.1/7.1] 正在封裝 {args.channels}.1 輸出 ({args.codec.upper()})...", flush=True)
        encode_final_audio(
            ffmpeg=args.ffmpeg,
            src_flac=mixed_flac,
            dst_path=out_path,
            codec=args.codec,
            channel_count=args.channels,
        )

        # 5. Move separated stems out of temp into a dedicated folder, then immediately delete temp folder
        if args.stems_export_dir:
            export_dir = Path(args.stems_export_dir)
            export_dir.mkdir(parents=True, exist_ok=True)
            moved_names = []
            for stem_file in sorted(effective_stems_dir.iterdir()):
                if stem_file.is_file() and stem_file.suffix.lower() in {".wav", ".flac"}:
                    dst_file = export_dir / stem_file.name
                    if dst_file.exists():
                        dst_file.unlink()
                    shutil.move(str(stem_file), str(dst_file))
                    moved_names.append(dst_file.name)
            shutil.rmtree(stems_dir, ignore_errors=True)
            if moved_names:
                print(
                    f"[2TO5.1/7.1] 📂 已將分離分軌 ({', '.join(moved_names)}) 轉移至：{export_dir}，並已自動刪除原 temp 暫存資料夾",
                    flush=True,
                )

        print(f"[2TO5.1/7.1] ✅ 環繞聲升混完成：{out_path.name}", flush=True)


if __name__ == "__main__":
    main()
