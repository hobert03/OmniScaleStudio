# Third-Party Licenses & Attributions

OmniScale Studio integrates, orchestrates, or bridges the following open-source projects and model ecosystems. All copyrights and original license terms remain with their respective authors:

| Project | Repository | Role in OmniScale Studio | Upstream License |
| :--- | :--- | :--- | :--- |
| **Real-CUGAN** | https://github.com/bilibili/ailab/tree/main/Real-CUGAN | Anime super-resolution (`models-pro`, `models-se`, `models-nose`) | MIT |
| **realcugan-ncnn-vulkan** | https://github.com/nihui/realcugan-ncnn-vulkan | macOS ARM Metal/MoltenVK inference binary | MIT |
| **SVFI / Squirrel-RIFE** | https://github.com/Justin62628/Squirrel-RIFE | Frame interpolation design, scene-cut detection & anime dedup | GPL-3.0 |
| **rife-ncnn-vulkan** | https://github.com/nihui/rife-ncnn-vulkan | macOS ARM RIFE inference binary | MIT |
| **Waifu2x-Extension-GUI** | https://github.com/AaronFeng753/Waifu2x-Extension-GUI | Multi-format & multi-engine desktop workflow inspiration | AGPL-3.0 / MIT |
| **waifu2x-ncnn-vulkan** | https://github.com/nihui/waifu2x-ncnn-vulkan | macOS ARM Waifu2x CUnet / UpConv7 binary | MIT |
| **Real-ESRGAN** | https://github.com/xinntao/Real-ESRGAN | `realesrgan-x4plus-anime`, `x4plus`, `animevideov3` | BSD-3-Clause |
| **Video2X** | https://github.com/k4yt3x/video2x | Chunked video pipeline & audio/subtitle remux architecture | AGPL-3.0 / GPL-3.0 |
| **ByteDance SeedVR2** | https://github.com/ByteDance-Seed/SeedVR | One-step diffusion restoration (`3B` / `7B` GGUF/FP8 via MPS) | Apache-2.0 |
| **ComfyUI-SeedVR2_VideoUpscaler** | https://github.com/numz/ComfyUI-SeedVR2_VideoUpscaler | Apple Silicon MPS-patched standalone `inference_cli.py` | Apache-2.0 |
| **SnowLeopard-Vision (SLV)** | https://github.com/SnowLeopard-Elysia/SnowLeopard-Vision | `NomosUni SPAN` / `RealPLKSR` ONNX CoreML & MPS bridge | Upstream License |
| **ReCaVSR (USTC)** | https://github.com/kopperx/ReCaVSR (weights: https://huggingface.co/kopper/ReCaVSR) | Wan2.2 TI2V-5B one-step streaming diffusion VSR (`Recycled Latents`, `Cache Routing`, `FlashDecoder`) | Apache-2.0 / Upstream License |
| **FlashVSR / FlashVSR+** | https://github.com/OpenImagingLab/FlashVSR | One-step streaming diffusion VSR (`turbo`/`base`/`v1`) | Apache-2.0 |
| **NVIDIA Maxine VFX Samples** | https://github.com/NVIDIA-Maxine/nvidia-vfx-python-samples | VFX effect pipeline semantics (`ArtifactReduction`/`Denoise`/`SR`) | MIT (SDK proprietary on CUDA; macOS ARM uses open FFmpeg DSP port) |
| **2TO5.1-OR-2TO7.1** | https://github.com/ChanTrail/2TO5.1-OR-2TO7.1 | Embedded macOS ARM port of 2.0 → 5.1/7.1 AI stem separation & decorrelated mixing | GPL-3.0 (`SFC-LoCoformer` weights are **CC BY-NC-SA 4.0 non-commercial only**) |
| **SDR2HDR Desktop** | https://github.com/helo060228/sdr2hdr-desktop | Native Swift macOS ARM port of 4 SDR→HDR10 LUT styles (`balanced`/`adaptive`/`natural`/`vivid`) & Dolby Vision lossless RPU strip | MIT |
| **dovi_tool** | https://github.com/quietvoid/dovi_tool | Dolby Vision Profile 8.1 RPU generation (`CMv2.9`/`CMv4.0`) and lossless HEVC BL+RPU injection | MIT |
| **SVFR (CVPR 2025)** | https://github.com/wangzhiyaoo/SVFR | Unified Stable Video Diffusion temporally-consistent video face restoration / colorization / inpainting (`infer.py` via MPS bridge) | Apache-2.0 / Upstream Research License |
| **CodeFormer (NeurIPS 2022)** | https://github.com/sczhou/CodeFormer | Codebook Lookup Transformer blind face restoration (`inference_codeformer.py` via MPS bridge) | S-Lab License 1.0 (non-commercial research / personal use) |
| **RelayVSR (USTC · ICLR 2027)** | https://github.com/kopperx/RelayVSR (weights: https://huggingface.co/kopper/RelayVSR) | Sparse Generative Relay VSR (`wan.safetensors` + `flash.safetensors` via MPS bridge) | Apache-2.0 / Upstream License |
| **Lightricks LTX-2 / LTX-Video & IC-LoRA** | https://github.com/Lightricks/LTX-2 (and https://github.com/Lightricks/LTX-Video) | LTX-2/2.5 Spatial Upscaler, DFR pipeline, Pixel Spatial IC-LoRA & LoRA adapters via MPS bridge | LTX Community License / Apache-2.0 |
| **AudioSR** | https://github.com/haoheliu/versatile_audio_super_resolution | 48 kHz versatile diffusion audio super-resolution (`basic` / `speech` via Apple MPS bridge) | MIT |
| **FxSound (`DfxDsp`)** | https://github.com/fxsound2/fxsound-app | Native macOS ARM FFmpeg DSP port of FxSound 5-slider enhancer, 9-band EQ & presets | AGPL-3.0 |
| **MKVToolNix** | https://mkvtoolnix.download / https://codeberg.org/mbunkus/mkvtoolnix | External Matroska multiplexing (`mkvmerge` / `mkvpropedit`) preserving Dolby Vision, chapters & font attachments | GPL-2.0 |
