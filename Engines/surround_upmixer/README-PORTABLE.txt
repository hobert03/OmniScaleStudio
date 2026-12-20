2TO5.1-OR-2TO7.1 Windows 便携包 / Windows portable package
版本 / Version: v4.0.0

一、解压 / Extraction
1. 本压缩包因 GitHub Release 单文件 2 GiB 限制而分为多个 7z 分卷。
   This archive is split into multiple 7z volumes because GitHub Release assets are limited to 2 GiB each.
2. 请将 *.7z.001、*.7z.002 等全部分卷放在同一目录，再用 7-Zip 解压 *.7z.001。
   Place *.7z.001, *.7z.002, and all other volumes in the same directory, then extract *.7z.001 with 7-Zip.
3. 建议解压到较短且不含特殊字符的路径，例如 D:\2TO5.1-OR-2TO7.1。
   Extract to a short path without special characters, for example D:\2TO5.1-OR-2TO7.1.

二、启动 / Startup
1. 解压完成后直接运行 start.bat。
   Run start.bat directly after extraction.
2. 不需要另行安装 Python、Conda、Node.js、pnpm、FFmpeg 或模型权重。
   You do not need to install Python, Conda, Node.js, pnpm, FFmpeg, or model weights separately.
3. input、output、temp、config 目录用于用户音频与本地配置。
   The input, output, temp, and config directories are used for user audio and local configuration.

三、GPU 要求 / GPU requirements
1. 便携环境包含 CUDA 12.9 版 PyTorch；请安装支持 CUDA 12.9 的 NVIDIA 驱动。
   The portable environment contains PyTorch built for CUDA 12.9; install an NVIDIA driver supporting CUDA 12.9.
2. 没有兼容 NVIDIA GPU 时仍可使用 CPU 模式，但分离速度会明显降低。
   CPU mode remains available without a compatible NVIDIA GPU, but separation will be much slower.

四、模型许可 / Model licenses
1. SFC-LoCoformer 权重为 CC BY-NC-SA 4.0 非商业许可，严禁商业用途。
   SFC-LoCoformer weights use the non-commercial CC BY-NC-SA 4.0 license; commercial use is prohibited.
2. DnR/Bandit 权重为 CC BY-SA 4.0；DBS-TIGER 代码与权重为 Apache-2.0。
   DnR/Bandit weights use CC BY-SA 4.0; DBS-TIGER code and weights use Apache-2.0.
3. 详细许可与上游来源见 README.md、README.en.md 及 separator/models/ 下的许可文件。
   See README.md, README.en.md, and license files under separator/models/ for details.