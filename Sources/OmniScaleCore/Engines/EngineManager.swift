import Foundation

public enum EngineKind: String, CaseIterable, Identifiable, Sendable {
    case realcugan = "realcugan-ncnn-vulkan"
    case snowLeopardVision = "slv-span"
    case recaVSR = "recavsr-mps"
    case relayVSR = "relayvsr-mps"
    case ltx = "ltx-mps"
    case flashVSR = "flashvsr-mps"
    case seedvr2 = "seedvr2-mps"
    case svfr = "svfr-mps"
    case codeFormer = "codeformer-mps"
    case nvidiaVFX = "nvidia-vfx-port"
    case surroundUpmixer = "surround_upmixer"
    case audioSR = "audiosr-mps"
    case fxSound = "fxsound-dsp-port"
    case doviTool = "dovi_tool"
    case waifu2x = "waifu2x-ncnn-vulkan"
    case realesrgan = "realesrgan-ncnn-vulkan"
    case rife = "rife-ncnn-vulkan"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .realcugan: return "Real-CUGAN (B站二次元超分)"
        case .snowLeopardVision: return "SLV 雪豹視覺 (NomosUni SPAN / RealPLKSR · CoreML/MPS)"
        case .recaVSR: return "ReCaVSR (USTC Wan2.2 循環潛變量流式擴散 · FlashDecoder/MPS)"
        case .relayVSR: return "RelayVSR (USTC ICLR 2027 · 稀疏關鍵幀接力擴散 · wan/flash MPS)"
        case .ltx: return "LTX (Lightricks LTX-2/2.5 空間超分 + IC-LoRA 細節再生 · MPS)"
        case .flashVSR: return "FlashVSR+ (OpenImagingLab 實時流式擴散超分)"
        case .seedvr2: return "SeedVR2 (字節跳動一步擴散修復 · MPS/GGUF)"
        case .svfr: return "SVFR (CVPR 2025 · SVD 統一時序視訊人臉修復/上色/補全 · MPS)"
        case .codeFormer: return "CodeFormer (NeurIPS 2022 · 碼本盲人臉高保真修復 · MPS)"
        case .nvidiaVFX: return "NVIDIA Maxine VFX (App Core 內建 macOS ARM 高速移植版)"
        case .surroundUpmixer: return "2TO5.1 / 2TO7.1 (已內置 macOS ARM 移植版 · 免下載 · 2.0→5.1/7.1)"
        case .audioSR: return "AudioSR (48 kHz AI 音訊超分辨率 · basic/speech · MPS)"
        case .fxSound: return "FxSound (App Core 內建 macOS ARM 原生 DSP 移植版 · 5 滑桿 + 9 段 EQ)"
        case .doviTool: return "Dolby Vision 8.1 RPU 引擎 (quietvoid/dovi_tool · HDR10→杜比視界)"
        case .waifu2x: return "Waifu2x (動漫/插畫降噪超分)"
        case .realesrgan: return "Real-ESRGAN (實拍/3D/影片超分)"
        case .rife: return "RIFE (SVFI 光流補幀)"
        }
    }

    /// Official macOS/source release URL, or `nil` for built-in/locally ported engines.
    public var downloadURL: URL? {
        switch self {
        case .realcugan:
            return URL(string: "https://github.com/nihui/realcugan-ncnn-vulkan/releases/download/20220728/realcugan-ncnn-vulkan-20220728-macos.zip")!
        case .snowLeopardVision:
            return URL(string: "https://github.com/SnowLeopard-Elysia/SnowLeopard-Vision/archive/refs/heads/main.zip")!
        case .recaVSR:
            return URL(string: "https://github.com/kopperx/ReCaVSR/archive/refs/heads/main.zip")!
        case .relayVSR:
            return URL(string: "https://github.com/kopperx/RelayVSR/archive/refs/heads/main.zip")!
        case .ltx:
            return URL(string: "https://github.com/Lightricks/LTX-2/archive/refs/heads/main.zip")!
        case .flashVSR:
            return URL(string: "https://github.com/OpenImagingLab/FlashVSR/archive/refs/heads/main.zip")!
        case .seedvr2:
            return URL(string: "https://github.com/numz/ComfyUI-SeedVR2_VideoUpscaler/archive/refs/heads/main.zip")!
        case .svfr:
            return URL(string: "https://github.com/wangzhiyaoo/SVFR/archive/refs/heads/main.zip")!
        case .codeFormer:
            return URL(string: "https://github.com/sczhou/CodeFormer/archive/refs/heads/master.zip")!
        case .nvidiaVFX:
            return URL(string: "https://github.com/NVIDIA-Maxine/nvidia-vfx-python-samples/archive/refs/heads/main.zip")!
        case .surroundUpmixer:
            return nil // Windows-only upstream; integrated from local macOS ARM port
        case .audioSR:
            return URL(string: "https://github.com/haoheliu/versatile_audio_super_resolution/archive/refs/heads/main.zip")!
        case .fxSound:
            return URL(string: "https://github.com/fxsound2/fxsound-app/archive/refs/heads/main.zip")!
        case .doviTool:
            return URL(string: "https://github.com/quietvoid/dovi_tool/releases/download/2.3.4/dovi_tool-2.3.4-universal-macOS.zip")!
        case .waifu2x:
            return URL(string: "https://github.com/nihui/waifu2x-ncnn-vulkan/releases/download/20220728/waifu2x-ncnn-vulkan-20220728-macos.zip")!
        case .realesrgan:
            return URL(string: "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-macos.zip")!
        case .rife:
            return URL(string: "https://github.com/nihui/rife-ncnn-vulkan/releases/download/20221029/rife-ncnn-vulkan-20221029-macos.zip")!
        }
    }

    public var isLocalPortedEngine: Bool {
        downloadURL == nil
    }

    public var expectedExecutableName: String {
        switch self {
        case .seedvr2: return "inference_cli.py"
        case .surroundUpmixer: return "web_mixer.py"
        case .snowLeopardVision: return "README.md"
        case .recaVSR: return "README.md"
        case .relayVSR: return "inference.py"
        case .ltx: return "README.md"
        case .flashVSR: return "README.md"
        case .svfr: return "infer.py"
        case .codeFormer: return "inference_codeformer.py"
        case .nvidiaVFX: return "nvidia_vfx_bridge.py"
        case .audioSR: return "README.md"
        case .fxSound: return "FxSoundDSPEngine"
        case .doviTool: return "dovi_tool"
        default: return rawValue
        }
    }
}

public struct EngineInstallStatus: Identifiable, Sendable {
    public let kind: EngineKind
    public let isInstalled: Bool
    public let executableURL: URL?
    public let modelsDirectoryURL: URL?
    public let availableModels: [String]

    public var id: String { kind.rawValue }
}

public enum EngineManagerError: LocalizedError {
    case downloadFailed(String)
    case extractionFailed(String)
    case engineNotInstalled(EngineKind)

    public var errorDescription: String? {
        switch self {
        case .downloadFailed(let msg): return "下載引擎失敗：\(msg)"
        case .extractionFailed(let msg): return "解壓引擎失敗：\(msg)"
        case .engineNotInstalled(let kind): return "引擎 \(kind.displayName) 尚未安裝，請先至「引擎管理」一鍵下載安裝。"
        }
    }
}

public final class EngineManager: @unchecked Sendable {
    public static let shared = EngineManager()

    public let rootDirectory: URL
    public let enginesDirectory: URL
    public let customModelsDirectory: URL
    public let lorasDirectory: URL
    public let scriptsDirectory: URL

    public init(customRoot: URL? = nil) {
        let appSupport = customRoot ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("OmniScaleStudio")
        self.rootDirectory = appSupport
        self.enginesDirectory = appSupport.appendingPathComponent("engines")
        self.customModelsDirectory = appSupport.appendingPathComponent("custom_models")
        self.lorasDirectory = appSupport.appendingPathComponent("loras")
        self.scriptsDirectory = appSupport.appendingPathComponent("scripts")

        try? FileManager.default.createDirectory(at: enginesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: customModelsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: lorasDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: scriptsDirectory, withIntermediateDirectories: true)
    }

    public func status(for kind: EngineKind) -> EngineInstallStatus {
        // NVIDIA VFX macOS ARM Port is natively built right into App Core (requires only FFmpeg + bundled bridge!)
        if kind == .nvidiaVFX, let vfxBridge = nvidiaVFXBridgeURL(), ffmpegAvailable() {
            return EngineInstallStatus(
                kind: .nvidiaVFX,
                isInstalled: true,
                executableURL: vfxBridge,
                modelsDirectoryURL: vfxBridge.deletingLastPathComponent(),
                availableModels: ["ArtifactReduction (Mode 0/1)", "DENOISE_HIGH", "SuperResolution (Apple DSP/CAS Port)"]
            )
        }

        // FxSound DfxDsp macOS ARM Port is natively built right into App Core (zero external download required!)
        if kind == .fxSound, let ffmpegURL = FFprobeService.locateBinary("ffmpeg") {
            return EngineInstallStatus(
                kind: .fxSound,
                isInstalled: true,
                executableURL: ffmpegURL,
                modelsDirectoryURL: ffmpegURL.deletingLastPathComponent(),
                availableModels: ["Clarity · Ambience · Surround · Dynamic Boost · Bass Boost · 9-Band EQ (Native macOS Port)"]
            )
        }

        // Also detect pip-installed `audiosr` CLI automatically!
        if kind == .audioSR, let sysAudioSR = FFprobeService.locateBinary("audiosr") {
            return EngineInstallStatus(
                kind: .audioSR,
                isInstalled: true,
                executableURL: sysAudioSR,
                modelsDirectoryURL: sysAudioSR.deletingLastPathComponent(),
                availableModels: ["basic (48 kHz 通用音樂/影視)", "speech (48 kHz 人聲對白)"]
            )
        }

        // Also detect Homebrew / system-installed dovi_tool automatically (`brew install dovi_tool`)!
        if kind == .doviTool, let sysDovi = FFprobeService.locateBinary("dovi_tool") {
            return EngineInstallStatus(
                kind: .doviTool,
                isInstalled: true,
                executableURL: sysDovi,
                modelsDirectoryURL: sysDovi.deletingLastPathComponent(),
                availableModels: ["Profile 8.1 (CMv2.9 / CMv4.0) · Dynamic L1 RPU Injection"]
            )
        }

        // Check embedded .app/Contents/Resources/engines/ first (self-contained, zero download!),
        // then sibling workspace Engines/, then Application Support.
        let embeddedResourcesEngines = Bundle.main.executableURL?
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .appendingPathComponent("Resources/engines/\(kind.rawValue)")
        let bundleSibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Engines/\(kind.rawValue)")
        let cwdEngines = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Engines/\(kind.rawValue)")
        let execParentEngines = Bundle.main.executableURL?
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // .app
            .deletingLastPathComponent() // Project dir
            .appendingPathComponent("Engines/\(kind.rawValue)")

        let searchRoots: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("engines/\(kind.rawValue)"),
            embeddedResourcesEngines,
            bundleSibling,
            execParentEngines,
            cwdEngines,
            enginesDirectory.appendingPathComponent(kind.rawValue)
        ].compactMap { $0 }

        for root in searchRoots {
            if let execURL = findExecutable(named: kind.expectedExecutableName, under: root) {
                let modelDir = execURL.deletingLastPathComponent()
                let models = discoverModels(in: modelDir, kind: kind)
                return EngineInstallStatus(
                    kind: kind,
                    isInstalled: true,
                    executableURL: execURL,
                    modelsDirectoryURL: modelDir,
                    availableModels: models
                )
            }
        }

        return EngineInstallStatus(
            kind: kind,
            isInstalled: false,
            executableURL: nil,
            modelsDirectoryURL: nil,
            availableModels: []
        )
    }

    public func allStatuses() -> [EngineInstallStatus] {
        EngineKind.allCases.map { status(for: $0) }
    }

    public func ffmpegAvailable() -> Bool {
        FFprobeService.locateBinary("ffmpeg") != nil && FFprobeService.locateBinary("ffprobe") != nil
    }

    public func pytorchMPSBridgeURL() -> URL? {
        locateBridgeScript(named: "pytorch_mps_bridge.py")
    }

    public func seedVR2BridgeURL() -> URL? {
        locateBridgeScript(named: "seedvr2_mps_bridge.py")
    }

    public func surroundBridgeURL() -> URL? {
        locateBridgeScript(named: "surround_upmix_bridge.py")
    }

    public func slvBridgeURL() -> URL? {
        locateBridgeScript(named: "slv_mps_bridge.py")
    }

    public func recaVSRBridgeURL() -> URL? {
        locateBridgeScript(named: "recavsr_mps_bridge.py")
    }

    public func relayVSRBridgeURL() -> URL? {
        locateBridgeScript(named: "relayvsr_mps_bridge.py")
    }

    public func ltxBridgeURL() -> URL? {
        locateBridgeScript(named: "ltx_mps_bridge.py")
    }

    public func loraHelperURL() -> URL? {
        locateBridgeScript(named: "lora_adapter_helper.py")
    }

    public func flashVSRBridgeURL() -> URL? {
        locateBridgeScript(named: "flashvsr_mps_bridge.py")
    }

    public func nvidiaVFXBridgeURL() -> URL? {
        locateBridgeScript(named: "nvidia_vfx_bridge.py")
    }

    public func codeFormerBridgeURL() -> URL? {
        locateBridgeScript(named: "codeformer_mps_bridge.py")
    }

    public func svfrBridgeURL() -> URL? {
        locateBridgeScript(named: "svfr_mps_bridge.py")
    }

    public func audioSRBridgeURL() -> URL? {
        locateBridgeScript(named: "audiosr_mps_bridge.py")
    }

    private func locateBridgeScript(named filename: String) -> URL? {
        let embeddedResourcesScript = Bundle.main.executableURL?
            .deletingLastPathComponent() // MacOS
            .deletingLastPathComponent() // Contents
            .appendingPathComponent("Resources/scripts/\(filename)")
        let bundleSiblingScript = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Scripts/\(filename)")
        let cwdScript = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Scripts/\(filename)")
        let execParentScript = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Scripts/\(filename)")
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("scripts/\(filename)"),
            embeddedResourcesScript,
            bundleSiblingScript,
            execParentScript,
            cwdScript,
            scriptsDirectory.appendingPathComponent(filename)
        ]
        for c in candidates.compactMap({ $0 }) {
            if FileManager.default.fileExists(atPath: c.path) {
                return c
            }
        }
        return nil
    }

    public func surroundPythonExecutable(runtimeRoot: URL) -> URL {
        let venvPython = runtimeRoot.appendingPathComponent(".venv/bin/python3")
        if FileManager.default.isExecutableFile(atPath: venvPython.path) {
            return venvPython
        }
        // Fallback across Macs where .venv symlink points to a different Python 3.9 path
        let pyCandidates = [
            "/opt/homebrew/bin/python3.9",
            "/usr/local/bin/python3.9",
            "/Library/Frameworks/Python.framework/Versions/3.9/bin/python3.9",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ]
        for p in pyCandidates where FileManager.default.isExecutableFile(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        return URL(fileURLWithPath: "/usr/bin/python3")
    }

    public func surroundPythonEnvironment(runtimeRoot: URL) -> [String: String] {
        var env: [String: String] = [
            "PYTHONDONTWRITEBYTECODE": "1"
        ]
        let sitePackages = runtimeRoot.appendingPathComponent(".venv/lib/python3.9/site-packages")
        if FileManager.default.fileExists(atPath: sitePackages.path) {
            let existing = ProcessInfo.processInfo.environment["PYTHONPATH"] ?? ""
            env["PYTHONPATH"] = existing.isEmpty ? sitePackages.path : "\(sitePackages.path):\(existing)"
        }
        let cacheBase = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("OmniScaleStudio")
        let mplCache = cacheBase.appendingPathComponent("mpl_cache")
        let xdgCache = cacheBase.appendingPathComponent("xdg_cache")
        let numbaCache = cacheBase.appendingPathComponent("numba_cache")
        for dir in [mplCache, xdgCache, numbaCache] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        env["MPLCONFIGDIR"] = mplCache.path
        env["XDG_CACHE_HOME"] = xdgCache.path
        env["NUMBA_CACHE_DIR"] = numbaCache.path
        return env
    }

    public func listCustomModels() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: customModelsDirectory, includingPropertiesForKeys: nil)) ?? []
        return items.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public func importCustomModel(from sourceURL: URL) throws -> URL {
        let dest = customModelsDirectory.appendingPathComponent(sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return dest
    }

    public func listLocalLoRAs() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: lorasDirectory, includingPropertiesForKeys: nil)) ?? []
        return items
            .filter { !$0.lastPathComponent.hasPrefix(".") && ["safetensors", "pt", "pth", "ckpt", "bin"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public func importLoRA(from sourceURL: URL) throws -> URL {
        let dest = lorasDirectory.appendingPathComponent(sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return dest
    }

    public func installEngine(
        _ kind: EngineKind,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> EngineInstallStatus {
        guard let url = kind.downloadURL else {
            throw EngineManagerError.downloadFailed("\(kind.displayName) 無官方 macOS 下載來源，請改用「匯入本地移植包 (.zip / 資料夾)」功能。")
        }

        let targetDir = enginesDirectory.appendingPathComponent(kind.rawValue)
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(kind.rawValue)-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: tempZip) }

        onLog?("正在下載 \(kind.displayName)：\(url.absoluteString)")
        var (downloadedURL, response) = try await URLSession.shared.download(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode == 404 {
            // Auto-retry alternate GitHub default branch (main.zip <-> master.zip) before failing!
            let raw = url.absoluteString
            let altRaw: String?
            if raw.hasSuffix("/archive/refs/heads/main.zip") {
                altRaw = raw.replacingOccurrences(of: "/archive/refs/heads/main.zip", with: "/archive/refs/heads/master.zip")
            } else if raw.hasSuffix("/archive/refs/heads/master.zip") {
                altRaw = raw.replacingOccurrences(of: "/archive/refs/heads/master.zip", with: "/archive/refs/heads/main.zip")
            } else {
                altRaw = nil
            }
            if let altStr = altRaw, let altURL = URL(string: altStr) {
                try? FileManager.default.removeItem(at: downloadedURL)
                onLog?("主分支回傳 HTTP 404，自動切換備用分支重試：\(altStr)")
                (downloadedURL, response) = try await URLSession.shared.download(from: altURL)
            }
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EngineManagerError.downloadFailed("HTTP \(http.statusCode)")
        }

        try? FileManager.default.removeItem(at: tempZip)
        try FileManager.default.moveItem(at: downloadedURL, to: tempZip)

        onLog?("下載完成，正在解壓並配置 Apple Metal / MoltenVK 執行權限...")
        if FileManager.default.fileExists(atPath: targetDir.path) {
            try FileManager.default.removeItem(at: targetDir)
        }
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let unzipRes = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/unzip"),
            arguments: ["-o", "-q", tempZip.path, "-d", targetDir.path]
        )
        guard unzipRes.exitCode == 0 else {
            throw EngineManagerError.extractionFailed(unzipRes.stderr)
        }

        // Remove macOS Gatekeeper quarantine attributes so downloaded binaries execute smoothly
        _ = try? await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-dr", "com.apple.quarantine", targetDir.path]
        )

        guard let execURL = findExecutable(named: kind.expectedExecutableName, under: targetDir) else {
            throw EngineManagerError.extractionFailed("壓縮包中找不到執行檔 \(kind.expectedExecutableName)")
        }

        _ = try? await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/chmod"),
            arguments: ["+x", execURL.path]
        )

        onLog?("✅ \(kind.displayName) 安裝成功：\(execURL.path)")
        return status(for: kind)
    }

    public func installAllMissing(
        onProgress: (@Sendable (EngineKind, Int, Int, String) -> Void)? = nil
    ) async throws {
        let missing = EngineKind.allCases.filter { !$0.isLocalPortedEngine && !status(for: $0).isInstalled }
        for (idx, kind) in missing.enumerated() {
            onProgress?(kind, idx, missing.count, "安裝 \(kind.displayName) (\(idx + 1)/\(missing.count))...")
            _ = try await installEngine(kind) { msg in
                onProgress?(kind, idx, missing.count, msg)
            }
        }
    }

    /// Imports a locally ported 2TO5.1-OR-2TO7.1 macOS `.zip` or folder, removes Gatekeeper quarantine, and re-signs `.venv` dylibs.
    public func importSurroundPort(
        from sourceURL: URL,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> EngineInstallStatus {
        let targetDir = enginesDirectory.appendingPathComponent(EngineKind.surroundUpmixer.rawValue)
        if FileManager.default.fileExists(atPath: targetDir.path) {
            try FileManager.default.removeItem(at: targetDir)
        }
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir)

        if isDir.boolValue {
            onLog?("正在複製本地 2TO5.1 / 2TO7.1 macOS 移植資料夾...")
            try FileManager.default.removeItem(at: targetDir)
            try FileManager.default.copyItem(at: sourceURL, to: targetDir)
        } else if sourceURL.pathExtension.lowercased() == "zip" {
            onLog?("正在解壓本地 2TO5.1 / 2TO7.1 macOS 移植壓縮包...")
            let unzipRes = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/unzip"),
                arguments: ["-o", "-q", sourceURL.path, "-d", targetDir.path, "-x", "__MACOSX/*", "*/.DS_Store"]
            )
            guard unzipRes.exitCode == 0 else {
                throw EngineManagerError.extractionFailed(unzipRes.stderr)
            }
        } else {
            throw EngineManagerError.extractionFailed("請選擇 2TO5.1-OR-2TO7.1-macos 的 .zip 壓縮包或資料夾")
        }

        try await repairSurroundRuntimePermissions(at: targetDir, onLog: onLog)
        return status(for: .surroundUpmixer)
    }

    /// Removes macOS quarantine attributes and ad-hoc signs `.dylib`/`.so` inside the ported `.venv` so Apple Silicon loads PyTorch cleanly.
    public func repairSurroundRuntimePermissions(
        at customDir: URL? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws {
        guard let root = customDir ?? status(for: .surroundUpmixer).modelsDirectoryURL else {
            throw EngineManagerError.engineNotInstalled(.surroundUpmixer)
        }
        onLog?("正在清除 Gatekeeper 隔離屬性並重新簽署 .venv macOS ARM 動態庫...")
        _ = try? await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-dr", "com.apple.quarantine", root.path]
        )
        let venvLib = root.appendingPathComponent(".venv/lib")
        if FileManager.default.fileExists(atPath: venvLib.path) {
            _ = try? await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/find"),
                arguments: [venvLib.path, "-type", "f", "(", "-name", "*.dylib", "-o", "-name", "*.so", ")", "-exec", "/usr/bin/codesign", "--force", "--sign", "-", "{}", ";"]
            )
        }
        onLog?("✅ 本地移植版 2TO5.1 / 2TO7.1 macOS 執行權限與簽署修復完成")
    }

    private func findExecutable(named name: String, under root: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: root.path) else { return nil }
        let direct = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let fileURL as URL in enumerator {
            if fileURL.lastPathComponent == name {
                return fileURL
            }
        }
        return nil
    }

    private func discoverModels(in dir: URL, kind: EngineKind) -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        switch kind {
        case .realcugan, .waifu2x, .rife:
            return items
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .map(\.lastPathComponent)
                .filter { $0.hasPrefix("models") || $0.hasPrefix("rife") }
                .sorted()
        case .realesrgan:
            let modelsSub = dir.appendingPathComponent("models")
            let subItems = (try? FileManager.default.contentsOfDirectory(at: modelsSub, includingPropertiesForKeys: nil)) ?? []
            return subItems
                .filter { $0.pathExtension == "param" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .sorted()
        case .seedvr2:
            var found: [String] = []
            for searchDir in [dir.appendingPathComponent("models"), customModelsDirectory] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["gguf", "safetensors"].contains($0.pathExtension.lowercased()) && $0.lastPathComponent.lowercased().contains("seedvr2") }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty ? ["支援自動從 HuggingFace 下載 3B/7B (GGUF/FP8/FP16)"] : Array(Set(found)).sorted()
        case .surroundUpmixer:
            let modelsSub = dir.appendingPathComponent("separator/models")
            let sub = (try? FileManager.default.contentsOfDirectory(at: modelsSub, includingPropertiesForKeys: nil)) ?? []
            return sub
                .filter { ["ckpt", "pth", "pt", "safetensors"].contains($0.pathExtension.lowercased()) }
                .map(\.lastPathComponent)
                .sorted()
        case .snowLeopardVision:
            var found: [String] = []
            for searchDir in [dir.appendingPathComponent("models"), customModelsDirectory] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["onnx", "pth", "safetensors"].contains($0.pathExtension.lowercased()) }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty ? ["支援匯入 NomosUni SPAN / AnimeJaNai / RealPLKSR (.onnx/.pth)"] : Array(Set(found)).sorted()
        case .recaVSR:
            var found: [String] = []
            for searchDir in [dir.appendingPathComponent("models"), dir.appendingPathComponent("checkpoints"), customModelsDirectory] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["safetensors", "pth", "ckpt", "gguf"].contains($0.pathExtension.lowercased()) }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty
                ? ["Wan2.2 TI2V-5B + FlashDecoder (HuggingFace: kopper/ReCaVSR)"]
                : Array(Set(found)).sorted()
        case .relayVSR:
            var found: [String] = []
            for searchDir in [dir.appendingPathComponent("weights"), dir.appendingPathComponent("models"), customModelsDirectory] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["safetensors", "pth", "ckpt"].contains($0.pathExtension.lowercased()) }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty
                ? ["wan.safetensors + flash.safetensors (HuggingFace: kopper/RelayVSR)"]
                : Array(Set(found)).sorted()
        case .ltx:
            var found: [String] = []
            for searchDir in [
                dir.appendingPathComponent("models"),
                dir.appendingPathComponent("checkpoints"),
                lorasDirectory,
                customModelsDirectory
            ] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["safetensors", "gguf", "pt", "ckpt"].contains($0.pathExtension.lowercased()) && ($0.lastPathComponent.lowercased().contains("ltx") || $0.lastPathComponent.lowercased().contains("lora")) }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty
                ? ["LTX-2/2.5 Distilled + Spatial Upscaler + IC-LoRA (支援多組自訂 LoRA 掛載)"]
                : Array(Set(found)).sorted()
        case .flashVSR:
            return ["FlashVSR+ Turbo", "FlashVSR+ Base", "FlashVSR v1.1 (MPS Generic SDPA)"]
        case .svfr:
            var found: [String] = []
            for searchDir in [dir.appendingPathComponent("models"), dir.appendingPathComponent("checkpoints"), customModelsDirectory] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["pth", "pt", "safetensors", "ckpt"].contains($0.pathExtension.lowercased()) }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty
                ? ["SVD-XT + SVFR unet.pth / id_linear.pth / insightface_glint360k.pth / yoloface_v5m.pt"]
                : Array(Set(found)).sorted()
        case .codeFormer:
            var found: [String] = []
            for searchDir in [
                dir.appendingPathComponent("weights/CodeFormer"),
                dir.appendingPathComponent("weights/facelib"),
                dir.appendingPathComponent("weights"),
                customModelsDirectory
            ] {
                let sub = (try? FileManager.default.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: nil)) ?? []
                found += sub
                    .filter { ["pth", "pt", "safetensors"].contains($0.pathExtension.lowercased()) }
                    .map(\.lastPathComponent)
            }
            return found.isEmpty
                ? ["codeformer.pth + RetinaFace ResNet50 / YOLOv5l (首次推論自動下載權重)"]
                : Array(Set(found)).sorted()
        case .nvidiaVFX:
            return ["ArtifactReduction (Mode 0/1)", "DENOISE_HIGH", "SuperResolution (macOS ARM Port)"]
        case .audioSR:
            return ["basic (48 kHz 音樂/影視)", "speech (48 kHz 人聲對白 · Apple MPS)"]
        case .fxSound:
            return ["Clarity · Ambience · Surround · Dynamic Boost · Bass Boost · 9-Band EQ"]
        case .doviTool:
            return ["Profile 8.1 (CMv2.9 / CMv4.0) · Dynamic L1 RPU Injection"]
        }
    }
}
