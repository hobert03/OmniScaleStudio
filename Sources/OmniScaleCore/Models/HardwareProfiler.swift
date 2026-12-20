import Foundation

public struct HardwareProfile: Codable, Sendable, Equatable {
    public let chipName: String
    public let architecture: String
    public let totalMemoryGB: Int
    public let processorCount: Int
    public let availableDiskGB: Double

    public var isAppleSilicon: Bool {
        architecture.lowercased().contains("arm64")
    }

    public var isLowMemoryMac: Bool {
        totalMemoryGB <= 8
    }

    /// Optimal ncnn tile size to avoid Metal/MoltenVK OOM on Apple Silicon unified memory.
    public func recommendedTileSize(forWidth width: Int, height: Int, engine: UpscaleEngine) -> Int {
        let pixels = width * height
        if totalMemoryGB <= 8 {
            switch engine {
            case .waifu2x:
                return pixels >= 1920 * 1080 ? 128 : 200
            case .realESRGAN:
                return pixels >= 1920 * 1080 ? 128 : 200
            case .realCUGAN:
                return pixels >= 1920 * 1080 ? 160 : 256
            case .pytorchMPS, .seedVR2, .recaVSR, .relayVSR, .ltx, .flashVSR, .snowLeopardVision:
                return 256
            case .nvidiaVFX, .none:
                return 0
            }
        } else if totalMemoryGB <= 16 {
            if pixels <= 1280 * 720 { return 0 }
            return pixels >= 1920 * 1080 ? 320 : 400
        } else {
            return 0 // Auto / full frame for 24GB+ Unified Memory
        }
    }

    /// Optimal SeedVR2 quantization & causal 4n+1 batch size for Apple Silicon unified memory.
    public func recommendedSeedVR2Settings(forWidth width: Int, height: Int, mediaType: MediaType) -> SeedVR2Settings {
        let shortEdge = min(width, height)
        let targetRes: Int
        if shortEdge <= 540 {
            targetRes = 1080
        } else if shortEdge <= 1080 {
            targetRes = totalMemoryGB <= 8 ? 1080 : 1440
        } else {
            targetRes = 2160
        }

        let model: SeedVR2Model
        let batchSize: Int
        let vaeTiling: Bool

        if totalMemoryGB <= 8 {
            model = .dit3BQ4
            batchSize = 1
            vaeTiling = true
        } else if totalMemoryGB <= 16 {
            model = .dit3BQ4
            batchSize = mediaType == .image ? 1 : 5
            vaeTiling = true
        } else if totalMemoryGB <= 24 {
            model = .dit3BFP8
            batchSize = mediaType == .image ? 1 : 9
            vaeTiling = targetRes >= 1440
        } else {
            model = .dit7BQ4
            batchSize = mediaType == .image ? 1 : 13
            vaeTiling = targetRes >= 2160
        }

        return SeedVR2Settings(
            model: model,
            targetResolution: targetRes,
            batchSize: batchSize,
            colorCorrection: .lab,
            vaeTiling: vaeTiling,
            blockSwapCount: 0,
            seed: 42
        )
    }

    /// Optimal ncnn load:proc:save thread triplet tuned for Apple Silicon throughput.
    public var recommendedThreadSpec: String {
        if totalMemoryGB <= 8 {
            return "1:2:2"
        } else if totalMemoryGB >= 16 && processorCount >= 10 {
            return "4:4:4"
        } else if processorCount >= 8 {
            return "2:4:4"
        } else {
            return "2:2:2"
        }
    }

    /// Chunk frame count balances low SSD usage with minimal process-startup overhead.
    public var recommendedChunkFrames: Int {
        if availableDiskGB < 40 {
            return 120
        } else if totalMemoryGB <= 8 {
            return 180
        } else if availableDiskGB >= 80 {
            return 300
        } else {
            return 240
        }
    }

    public static func detectCurrent() -> HardwareProfile {
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let bytes = ProcessInfo.processInfo.physicalMemory
        let memGB = max(1, Int((Double(bytes) / 1_073_741_824.0).rounded()))
        let cores = ProcessInfo.processInfo.processorCount

        var availGB = 50.0
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let freeBytes = attrs[.systemFreeSize] as? NSNumber {
            availGB = freeBytes.doubleValue / 1_073_741_824.0
        }

        return HardwareProfile(
            chipName: chip,
            architecture: arch,
            totalMemoryGB: memGB,
            processorCount: cores,
            availableDiskGB: availGB
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
