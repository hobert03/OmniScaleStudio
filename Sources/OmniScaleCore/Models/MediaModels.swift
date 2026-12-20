import Foundation

public enum MediaType: String, Codable, CaseIterable, Sendable {
    case video
    case image
    case animatedImage
    case audio

    public var displayName: String {
        switch self {
        case .video: return "影片"
        case .image: return "圖片"
        case .animatedImage: return "動圖 (GIF/WebP)"
        case .audio: return "音訊"
        }
    }

    public var iconName: String {
        switch self {
        case .video: return "film"
        case .image: return "photo"
        case .animatedImage: return "sparkles.rectangle.stack"
        case .audio: return "waveform.circle"
        }
    }

    public static func detect(from url: URL) -> MediaType {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "gif", "apng":
            return .animatedImage
        case "png", "jpg", "jpeg", "bmp", "tiff", "tif", "heic", "heif", "webp":
            if ext == "webp", isAnimatedWebP(url: url) {
                return .animatedImage
            }
            return .image
        case "mp3", "flac", "wav", "m4a", "aac", "ogg", "opus", "alac", "aiff", "aif", "wma":
            return .audio
        default:
            return .video
        }
    }

    private static func isAnimatedWebP(url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 32 else {
            return false
        }
        return data.range(of: Data("ANIM".utf8)) != nil
    }
}

public enum ContentType: String, Codable, CaseIterable, Sendable {
    case anime2D
    case liveAction
    case cg3D
    case illustration
    case audioTrack

    public var displayName: String {
        switch self {
        case .anime2D: return "2D 動漫 / 番劇"
        case .liveAction: return "實拍影像 / 真人"
        case .cg3D: return "3D CG / 遊戲錄屏"
        case .illustration: return "二次元插畫 / 漫畫"
        case .audioTrack: return "純音訊 / 音樂曲目"
        }
    }

    public var badgeColorName: String {
        switch self {
        case .anime2D: return "purple"
        case .liveAction: return "blue"
        case .cg3D: return "cyan"
        case .illustration: return "pink"
        case .audioTrack: return "green"
        }
    }
}

public enum QualityGrade: String, Codable, Sendable {
    case s = "S"
    case a = "A"
    case b = "B"
    case c = "C"
    case d = "D"

    public var description: String {
        switch self {
        case .s: return "極致母帶 / 高碼率藍光"
        case .a: return "優良片源 / 清晰穩定"
        case .b: return "標準串流 / 輕微壓縮"
        case .c: return "較低畫質 / 明顯壓縮或模糊"
        case .d: return "低清劣化 / 嚴重噪點或塊效應"
        }
    }
}

public enum AnimationCadence: String, Codable, Sendable {
    case fullMotion = "全幀流暢 (1s / 實拍)"
    case animeTwos = "動漫一拍二 (2s)"
    case animeThrees = "動漫一拍三 (3s / 低幀動畫)"
    case highFPS = "高幀率片源 (≥48fps)"
    case staticImage = "靜態圖像"

    public var needsDedup: Bool {
        self == .animeTwos || self == .animeThrees
    }
}

public struct AudioTrackInfo: Codable, Sendable, Equatable, Identifiable {
    public var audioIndex: Int         // 0-based audio stream ordinal (ffmpeg 0:a:<audioIndex>)
    public var streamIndex: Int        // Global container stream index
    public var codecName: String
    public var channels: Int
    public var channelLayout: String
    public var sampleRate: Int
    public var language: String
    public var title: String
    public var isDefault: Bool
    public var bitrateBps: Int64

    public var id: Int { audioIndex }

    public init(
        audioIndex: Int,
        streamIndex: Int = 0,
        codecName: String = "",
        channels: Int = 2,
        channelLayout: String = "",
        sampleRate: Int = 48000,
        language: String = "",
        title: String = "",
        isDefault: Bool = false,
        bitrateBps: Int64 = 0
    ) {
        self.audioIndex = audioIndex
        self.streamIndex = streamIndex
        self.codecName = codecName
        self.channels = channels
        self.channelLayout = channelLayout
        self.sampleRate = sampleRate
        self.language = language
        self.title = title
        self.isDefault = isDefault
        self.bitrateBps = bitrateBps
    }

    public var isStereoOrMono: Bool {
        channels > 0 && channels <= 2
    }

    public var channelBadge: String {
        switch channels {
        case 1: return "1.0"
        case 2: return "2.0"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return channelLayout.isEmpty ? "\(channels)ch" : channelLayout
        }
    }

    public var displayLabel: String {
        var parts: [String] = ["軌 #\(audioIndex + 1)"]
        if !language.isEmpty && language.lowercased() != "und" {
            parts.append(language.uppercased())
        }
        if !title.isEmpty {
            parts.append(title)
        }
        let codecPart = codecName.isEmpty ? "" : "\(codecName.uppercased()) · "
        let srPart = sampleRate > 0 ? " · \(sampleRate / 1000)kHz" : ""
        parts.append("(\(codecPart)\(channelBadge)\(srPart))")
        if isDefault {
            parts.append("[預設]")
        }
        return parts.joined(separator: " ")
    }
}

public struct MediaMetadata: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var fps: Double
    public var rFrameRate: Double
    public var isVFR: Bool
    public var durationSeconds: Double
    public var frameCount: Int
    public var bitrateBps: Int64
    public var codecName: String
    public var pixelFormat: String
    public var bitDepth: Int
    public var colorSpace: String
    public var isHDR: Bool
    public var isInterlaced: Bool
    public var audioStreamCount: Int
    public var subtitleStreamCount: Int
    public var audioChannels: Int
    public var audioChannelLayout: String
    public var audioCodec: String
    public var audioSampleRate: Int
    public var audioTracks: [AudioTrackInfo]
    public var fileSizeBytes: Int64

    public init(
        width: Int = 0,
        height: Int = 0,
        fps: Double = 0,
        rFrameRate: Double = 0,
        isVFR: Bool = false,
        durationSeconds: Double = 0,
        frameCount: Int = 1,
        bitrateBps: Int64 = 0,
        codecName: String = "unknown",
        pixelFormat: String = "unknown",
        bitDepth: Int = 8,
        colorSpace: String = "bt709",
        isHDR: Bool = false,
        isInterlaced: Bool = false,
        audioStreamCount: Int = 0,
        subtitleStreamCount: Int = 0,
        audioChannels: Int = 0,
        audioChannelLayout: String = "",
        audioCodec: String = "",
        audioSampleRate: Int = 0,
        audioTracks: [AudioTrackInfo] = [],
        fileSizeBytes: Int64 = 0
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.rFrameRate = rFrameRate
        self.isVFR = isVFR
        self.durationSeconds = durationSeconds
        self.frameCount = frameCount
        self.bitrateBps = bitrateBps
        self.codecName = codecName
        self.pixelFormat = pixelFormat
        self.bitDepth = bitDepth
        self.colorSpace = colorSpace
        self.isHDR = isHDR
        self.isInterlaced = isInterlaced
        self.audioStreamCount = audioStreamCount
        self.subtitleStreamCount = subtitleStreamCount
        self.audioChannels = audioChannels
        self.audioChannelLayout = audioChannelLayout
        self.audioCodec = audioCodec
        self.audioSampleRate = audioSampleRate
        self.audioTracks = audioTracks
        self.fileSizeBytes = fileSizeBytes
    }

    public var isStereoAudio: Bool {
        audioStreamCount > 0 && audioChannels > 0 && audioChannels <= 2
    }

    public var audioLayoutLabel: String {
        guard audioStreamCount > 0 else { return "無音訊" }
        switch audioChannels {
        case 1: return "1.0 單聲道"
        case 2: return "2.0 立體聲"
        case 6: return "5.1 環繞聲"
        case 8: return "7.1 環繞聲"
        default:
            return audioChannelLayout.isEmpty ? "\(audioChannels) ch" : audioChannelLayout
        }
    }

    /// Bits per pixel per frame (BPPF): industry metric for compression adequacy.
    public var bitsPerPixelPerFrame: Double {
        let pixels = Double(max(1, width * height))
        let effectiveFPS = max(1.0, fps)
        guard bitrateBps > 0 else { return 0 }
        return Double(bitrateBps) / (pixels * effectiveFPS)
    }

    public var resolutionLabel: String {
        "\(width)×\(height)"
    }

    public var bitrateMbpsString: String {
        guard bitrateBps > 0 else { return "N/A" }
        return String(format: "%.2f Mbps", Double(bitrateBps) / 1_000_000.0)
    }

    public var durationFormatted: String {
        guard durationSeconds > 0 else { return "靜態" }
        let total = Int(durationSeconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

public enum AudioDefectKind: String, Codable, Sendable {
    case clippingDistortion = "削波破音 (True Peak 過高)"
    case loudnessDrop = "響度嚴重衰減 / 音量過低"
    case overCompressed = "動態過度壓縮 / 響度過載"
    case deadSurroundChannel = "環繞或中置聲道無聲 / 分離異常"
    case channelMismatch = "輸出聲道數與目標佈局不符"
    case lowBitrateCompression = "音訊碼率偏低 / 壓縮損耗"
    case sampleRateDegraded = "取樣率低於標準 (<44.1kHz)"
}

public enum AudioQualityGrade: String, Codable, CaseIterable, Sendable {
    case s = "S"
    case aPlus = "A+"
    case a = "A"
    case aMinus = "A-"
    case bPlus = "B+"
    case b = "B"
    case bMinus = "B-"
    case c = "C"

    public static func from(score: Double) -> AudioQualityGrade {
        switch score {
        case 92...: return .s
        case 86..<92: return .aPlus
        case 81..<86: return .a
        case 76..<81: return .aMinus
        case 70..<76: return .bPlus
        case 63..<70: return .b
        case 55..<63: return .bMinus
        default: return .c
        }
    }

    public var legacyQualityGrade: QualityGrade {
        switch self {
        case .s: return .s
        case .aPlus, .a, .aMinus: return .a
        case .bPlus, .b, .bMinus: return .b
        case .c: return .c
        }
    }

    public var videoDescription: String {
        switch self {
        case .s: return "極致母帶 / 4K HDR 或高碼率藍光"
        case .aPlus: return "頂尖高清 / 1080p 優良高碼率"
        case .a: return "優良清晰 / 穩定乾淨片源"
        case .aMinus: return "良好可用 / 標準 720p–1080p 串流"
        case .bPlus: return "中等畫質 / 輕微壓縮或解析度有限"
        case .b: return "標準標清 / 明顯壓縮或 480p 老片"
        case .bMinus: return "偏低畫質 / 糊化、噪點或塊效應較多"
        case .c: return "劣化片源 / 嚴重糊化、高噪或嚴重壓縮"
        }
    }
}

public typealias DetailedQualityGrade = AudioQualityGrade

public struct AudioQualityReport: Codable, Sendable, Equatable, Identifiable {
    public let trackIndex: Int                   // 0-based audio stream ordinal (0:a:N)
    public let trackLanguage: String             // e.g. "yue", "chi", "jpn"
    public let trackTitle: String                // e.g. "粵語配音"
    public let isOutputCheck: Bool
    public let passed: Bool
    public let score: Double                     // 0 ... 100
    public let grade: QualityGrade               // Legacy coarse grade (S/A/B/C/D)
    public let audioGrade: AudioQualityGrade     // Fine-grained 8-tier audio grade (S, A+, A, A-, B+, B, B-, C)
    public let channels: Int
    public let channelLayout: String
    public let sampleRate: Int
    public let codecName: String
    public let bitrateKbps: Int
    public let integratedLUFS: Double            // EBU R128 Integrated Loudness
    public let loudnessRangeLU: Double           // LRA
    public let truePeakDBTP: Double              // True Peak (dBTP)
    public let dynamicRangeDB: Double            // Peak - RMS
    public let activeChannelCount: Int           // Channels with RMS > -72 dB
    public let detectedDefects: [AudioDefectKind]
    public let suggestedFixes: [String]
    public let summary: String

    public var id: Int { trackIndex }

    public var trackDisplayName: String {
        var parts: [String] = ["軌 #\(trackIndex + 1)"]
        if !trackLanguage.isEmpty && trackLanguage.lowercased() != "und" {
            parts.append(trackLanguage.uppercased())
        }
        if !trackTitle.isEmpty {
            parts.append(trackTitle)
        }
        return parts.joined(separator: " · ")
    }

    public init(
        trackIndex: Int = 0,
        trackLanguage: String = "",
        trackTitle: String = "",
        isOutputCheck: Bool,
        passed: Bool,
        score: Double,
        grade: QualityGrade,
        audioGrade: AudioQualityGrade? = nil,
        channels: Int,
        channelLayout: String,
        sampleRate: Int,
        codecName: String,
        bitrateKbps: Int,
        integratedLUFS: Double,
        loudnessRangeLU: Double,
        truePeakDBTP: Double,
        dynamicRangeDB: Double,
        activeChannelCount: Int,
        detectedDefects: [AudioDefectKind],
        suggestedFixes: [String] = [],
        summary: String
    ) {
        self.trackIndex = trackIndex
        self.trackLanguage = trackLanguage
        self.trackTitle = trackTitle
        self.isOutputCheck = isOutputCheck
        self.passed = passed
        self.score = score
        self.grade = grade
        self.audioGrade = audioGrade ?? AudioQualityGrade.from(score: score)
        self.channels = channels
        self.channelLayout = channelLayout
        self.sampleRate = sampleRate
        self.codecName = codecName
        self.bitrateKbps = bitrateKbps
        self.integratedLUFS = integratedLUFS
        self.loudnessRangeLU = loudnessRangeLU
        self.truePeakDBTP = truePeakDBTP
        self.dynamicRangeDB = dynamicRangeDB
        self.activeChannelCount = activeChannelCount
        self.detectedDefects = detectedDefects
        self.suggestedFixes = suggestedFixes
        self.summary = summary
    }
}

public struct QualityAnalysisReport: Codable, Sendable, Equatable {
    public var mediaType: MediaType
    public var metadata: MediaMetadata

    // Content Classification
    public var contentType: ContentType
    public var animeConfidence: Double        // 0...1
    public var liveActionConfidence: Double   // 0...1
    public var cg3DConfidence: Double         // 0...1

    // Objective CV Quality Scores (0...100)
    public var overallScore: Double           // Higher is better
    public var qualityGrade: QualityGrade
    public var sharpnessScore: Double         // 0=very blurry, 100=razor sharp
    public var noiseScore: Double             // 0=clean, 100=heavy grain/noise
    public var blockinessScore: Double        // 0=clean, 100=heavy DCT/compression blocks
    public var bandingScore: Double           // 0=smooth gradients, 100=heavy color banding
    public var flatRegionRatio: Double        // 0...1
    public var lineArtRatio: Double           // 0...1

    // Temporal / Motion Analysis (SVFI intelligence)
    public var duplicateFrameRatio: Double    // 0...1
    public var cadence: AnimationCadence
    public var averageMotionScore: Double     // 0...100
    public var detectedSceneCuts: Int
    public var suggestedSceneThreshold: Double

    // Diagnostic Summary
    public var audioInputQuality: AudioQualityReport?
    public var audioInputTracks: [AudioQualityReport]
    public var diagnosticTags: [String]
    public var summaryNotes: [String]
    public var analyzedAt: Date

    /// Unified 8-tier quality grade (S, A+, A, A-, B+, B, B-, C) matching audio grading.
    public var detailedGrade: DetailedQualityGrade {
        DetailedQualityGrade.from(score: overallScore)
    }

    public init(
        mediaType: MediaType,
        metadata: MediaMetadata,
        contentType: ContentType,
        animeConfidence: Double,
        liveActionConfidence: Double,
        cg3DConfidence: Double,
        overallScore: Double,
        qualityGrade: QualityGrade,
        sharpnessScore: Double,
        noiseScore: Double,
        blockinessScore: Double,
        bandingScore: Double,
        flatRegionRatio: Double,
        lineArtRatio: Double,
        duplicateFrameRatio: Double,
        cadence: AnimationCadence,
        averageMotionScore: Double,
        detectedSceneCuts: Int,
        suggestedSceneThreshold: Double,
        audioInputQuality: AudioQualityReport? = nil,
        audioInputTracks: [AudioQualityReport] = [],
        diagnosticTags: [String],
        summaryNotes: [String],
        analyzedAt: Date = Date()
    ) {
        self.mediaType = mediaType
        self.metadata = metadata
        self.contentType = contentType
        self.animeConfidence = animeConfidence
        self.liveActionConfidence = liveActionConfidence
        self.cg3DConfidence = cg3DConfidence
        self.overallScore = overallScore
        self.qualityGrade = qualityGrade
        self.sharpnessScore = sharpnessScore
        self.noiseScore = noiseScore
        self.blockinessScore = blockinessScore
        self.bandingScore = bandingScore
        self.flatRegionRatio = flatRegionRatio
        self.lineArtRatio = lineArtRatio
        self.duplicateFrameRatio = duplicateFrameRatio
        self.cadence = cadence
        self.averageMotionScore = averageMotionScore
        self.detectedSceneCuts = detectedSceneCuts
        self.suggestedSceneThreshold = suggestedSceneThreshold
        self.audioInputQuality = audioInputQuality ?? audioInputTracks.first
        self.audioInputTracks = audioInputTracks.isEmpty ? (audioInputQuality.map { [$0] } ?? []) : audioInputTracks
        self.diagnosticTags = diagnosticTags
        self.summaryNotes = summaryNotes
        self.analyzedAt = analyzedAt
    }
}

public enum TaskStatus: String, Codable, Sendable {
    case idle = "待分析"
    case analyzing = "智能分析中"
    case ready = "就緒"
    case processing = "處理中"
    case completed = "已完成"
    case failed = "失敗"
    case cancelled = "已取消"
}

public struct MediaTaskItem: Identifiable, Sendable {
    public let id: UUID
    public var inputURL: URL
    public var outputURL: URL?
    public var mediaType: MediaType
    public var status: TaskStatus
    public var progress: Double
    public var stageDescription: String
    public var currentFPS: Double
    public var etaSeconds: Double?
    public var analysis: QualityAnalysisReport?
    public var recommendation: AutoRecommendation?
    public var qcReport: OutputQCReport?
    public var audioOutputQC: AudioQualityReport?
    public var config: ProcessingConfig
    public var autoPilotEnabled: Bool
    public var errorMessage: String?
    public var previewImagePath: URL?

    public init(
        id: UUID = UUID(),
        inputURL: URL,
        config: ProcessingConfig = ProcessingConfig()
    ) {
        self.id = id
        self.inputURL = inputURL
        self.outputURL = nil
        self.mediaType = MediaType.detect(from: inputURL)
        self.status = .idle
        self.progress = 0
        self.stageDescription = "等待分析"
        self.currentFPS = 0
        self.etaSeconds = nil
        self.analysis = nil
        self.recommendation = nil
        self.qcReport = nil
        self.audioOutputQC = nil
        self.config = config
        self.autoPilotEnabled = true
        self.errorMessage = nil
        self.previewImagePath = nil
    }

    public var fileName: String {
        inputURL.lastPathComponent
    }
}
