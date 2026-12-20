import Foundation

/// StreamEye-style per-frame bitstream record (I / P / B picture type, byte size, timestamp).
public struct StreamEyeFrameInfo: Codable, Sendable, Equatable, Identifiable {
    public let index: Int
    public let pictType: String          // "I", "P", "B", or "?"
    public let packetBytes: Int
    public let timestampSeconds: Double
    public let isKeyFrame: Bool

    public var id: Int { index }

    public init(index: Int, pictType: String, packetBytes: Int, timestampSeconds: Double, isKeyFrame: Bool) {
        self.index = index
        self.pictType = pictType
        self.packetBytes = packetBytes
        self.timestampSeconds = timestampSeconds
        self.isKeyFrame = isKeyFrame
    }
}

/// Summary of GOP structure & I/P/B bit allocation (Elecard StreamEye inspired).
public struct StreamEyeAnalysisReport: Codable, Sendable, Equatable {
    public let frames: [StreamEyeFrameInfo]
    public let iFrameCount: Int
    public let pFrameCount: Int
    public let bFrameCount: Int
    public let averageGOPSize: Double
    public let maxFrameBytes: Int
    public let averageFrameBytes: Int
    public let summary: String

    public init(
        frames: [StreamEyeFrameInfo],
        iFrameCount: Int,
        pFrameCount: Int,
        bFrameCount: Int,
        averageGOPSize: Double,
        maxFrameBytes: Int,
        averageFrameBytes: Int,
        summary: String
    ) {
        self.frames = frames
        self.iFrameCount = iFrameCount
        self.pFrameCount = pFrameCount
        self.bFrameCount = bFrameCount
        self.averageGOPSize = averageGOPSize
        self.maxFrameBytes = maxFrameBytes
        self.averageFrameBytes = averageFrameBytes
        self.summary = summary
    }
}

/// Native macOS ARM visual comparison & bitstream inspection engine inspired by:
/// - Multi-Way Visual Compare (up to 4-way timeline-synced compare, zoom/pan, A/B split)
/// - pixop/video-compare (frame-accurate split + difference heatmap + optional external SDL2 launcher)
/// - Elecard StreamEye (I/P/B frame bit allocation chart + FFmpeg codecview motion vector overlay)
public struct VisualCompareStreamEyeEngine: Sendable {
    private let ffprobe: FFprobeService

    public init(ffprobe: FFprobeService = FFprobeService()) {
        self.ffprobe = ffprobe
    }

    /// Locates optional Homebrew `video-compare` (pixop/video-compare) binary on macOS ARM.
    public static func locateVideoCompareBinary() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/video-compare",
            "/usr/local/bin/video-compare"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// Launches external `video-compare` (if installed via `brew install video-compare`) for 60fps SDL2 playback comparison.
    public static func launchExternalVideoCompare(leftURL: URL, rightURL: URL) throws {
        guard let bin = locateVideoCompareBinary() else {
            throw ProcessRunnerError.executableNotFound("video-compare（可執行 brew install video-compare 安裝）")
        }
        let proc = Process()
        proc.executableURL = bin
        proc.arguments = [leftURL.path, rightURL.path]
        try proc.run()
    }

    /// Extracts timestamp-aligned preview PNG frames from up to 4 media URLs concurrently (4-way split/quad compare),
    /// supporting optional per-slot time offsets (seconds) to align clips with differing intros.
    public func extractSyncedFrames(
        urls: [URL],
        atSeconds timestamp: Double,
        perSlotOffsets: [Double] = [],
        outputDir: URL
    ) async -> [URL?] {
        guard let ffmpeg = ffprobe.ffmpegURL else { return urls.map { _ in nil } }
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let clamped = Array(urls.prefix(4))
        let indexed: [(Int, URL?)] = await withTaskGroup(of: (Int, URL?).self) { group in
            for (i, url) in clamped.enumerated() {
                let outFile = outputDir.appendingPathComponent("slot_\(i).png")
                let mediaType = MediaType.detect(from: url)
                let slotOffset = (i < perSlotOffsets.count) ? perSlotOffsets[i] : 0.0
                let effectiveTS = max(0.0, timestamp + slotOffset)
                group.addTask {
                    if mediaType == .image {
                        try? FileManager.default.removeItem(at: outFile)
                        if (try? FileManager.default.copyItem(at: url, to: outFile)) != nil {
                            return (i, outFile)
                        }
                        return (i, url)
                    }
                    let res = try? await ProcessRunner.run(
                        executableURL: ffmpeg,
                        arguments: [
                            "-y",
                            "-ss", String(format: "%.3f", effectiveTS),
                            "-i", url.path,
                            "-frames:v", "1",
                            "-compression_level", "0",
                            "-an", "-sn",
                            outFile.path
                        ]
                    )
                    if res?.exitCode == 0, FileManager.default.fileExists(atPath: outFile.path) {
                        return (i, outFile)
                    }
                    return (i, nil)
                }
            }
            var list: [(Int, URL?)] = []
            for await item in group { list.append(item) }
            return list.sorted { $0.0 < $1.0 }
        }
        return indexed.map(\.1)
    }

    /// Renders an amplified pixel-difference heatmap between two aligned frames (video-compare diff mode).
    public func renderDifferenceHeatmap(
        frameA: URL,
        frameB: URL,
        destination: URL,
        amplification: Double = 4.0
    ) async -> URL? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        let amp = String(format: "%.1f", max(1.0, min(10.0, amplification)))
        let filter = "[0:v][1:v]scale2ref=flags=bicubic[a][b];[a][b]blend=all_mode=difference,eq=contrast=\(amp):brightness=0.04[out]"
        let res = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y",
                "-i", frameA.path,
                "-i", frameB.path,
                "-filter_complex", filter,
                "-map", "[out]",
                "-frames:v", "1",
                "-compression_level", "0",
                destination.path
            ]
        )
        if res?.exitCode == 0, FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }
        return nil
    }

    /// Renders a StreamEye-style Motion Vector (+ optional QP/Block) overlay frame using FFmpeg `codecview`.
    public func renderMotionVectorFrame(
        url: URL,
        atSeconds timestamp: Double,
        destination: URL,
        showQPBlocks: Bool = false
    ) async -> URL? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        let vf = showQPBlocks ? "codecview=mv=pf+bf+bb:qp=1:block=1" : "codecview=mv=pf+bf+bb"
        let res = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y",
                "-flags2", "+export_mvs",
                "-ss", String(format: "%.3f", max(0.0, timestamp)),
                "-i", url.path,
                "-vf", vf,
                "-frames:v", "1",
                "-compression_level", "0",
                "-an", "-sn",
                destination.path
            ]
        )
        if res?.exitCode == 0, FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }
        // Fallback without qp/block if codec (e.g. HEVC/AV1) doesn't export H.264 macroblock QP
        if showQPBlocks {
            return await renderMotionVectorFrame(url: url, atSeconds: timestamp, destination: destination, showQPBlocks: false)
        }
        return nil
    }

    /// Probes up to `maxFrames` frames from `startSeconds` using FFprobe to analyze I/P/B bit allocation & GOP size (StreamEye style).
    public func analyzeStreamEye(
        url: URL,
        startSeconds: Double = 0.0,
        windowSeconds: Double = 8.0,
        maxFrames: Int = 180
    ) async -> StreamEyeAnalysisReport? {
        guard let ffprobeBin = ffprobe.ffprobeURL else { return nil }
        let readInterval = String(format: "%.2f%%+%.2f", max(0.0, startSeconds), max(1.0, windowSeconds))
        let res = try? await ProcessRunner.run(
            executableURL: ffprobeBin,
            arguments: [
                "-v", "quiet",
                "-select_streams", "v:0",
                "-read_intervals", readInterval,
                "-show_frames",
                "-show_entries", "frame=pict_type,pkt_size,best_effort_timestamp_time,key_frame",
                "-of", "csv=p=0",
                url.path
            ]
        )
        guard let out = res?.stdout, !out.isEmpty else { return nil }
        return Self.parseStreamEyeCSV(out, maxFrames: maxFrames)
    }

    /// Pure deterministic CSV parser for FFprobe frame output (`key_frame,best_effort_timestamp_time,pkt_size,pict_type`).
    public static func parseStreamEyeCSV(_ csv: String, maxFrames: Int = 180) -> StreamEyeAnalysisReport {
        var frames: [StreamEyeFrameInfo] = []
        var iCount = 0
        var pCount = 0
        var bCount = 0
        var keyIndices: [Int] = []

        for rawLine in csv.split(whereSeparator: \.isNewline) {
            if frames.count >= maxFrames { break }
            let cols = rawLine.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 4 else { continue }
            // FFprobe csv field order matches internal struct order: key_frame, best_effort_timestamp_time, pkt_size, pict_type
            // Handle flexible ordering safely by identifying pict_type ("I"/"P"/"B")
            let pict: String
            let bytes: Int
            let ts: Double
            let isKey: Bool

            if ["I", "P", "B"].contains(cols[3].uppercased()) {
                isKey = (cols[0] == "1")
                ts = Double(cols[1]) ?? Double(frames.count) / 24.0
                bytes = Int(cols[2]) ?? 0
                pict = cols[3].uppercased()
            } else {
                // Fallback heuristic if ffprobe reorders columns
                pict = cols.first(where: { ["I", "P", "B"].contains($0.uppercased()) })?.uppercased() ?? "?"
                isKey = (cols.first == "1") || (pict == "I")
                let ints = cols.compactMap { Int($0) }
                bytes = ints.max() ?? 0
                ts = cols.compactMap { Double($0) }.first(where: { $0.truncatingRemainder(dividingBy: 1) != 0 }) ?? (Double(frames.count) / 24.0)
            }

            let idx = frames.count
            frames.append(StreamEyeFrameInfo(index: idx, pictType: pict, packetBytes: max(0, bytes), timestampSeconds: ts, isKeyFrame: isKey))
            switch pict {
            case "I":
                iCount += 1
                keyIndices.append(idx)
            case "P": pCount += 1
            case "B": bCount += 1
            default: break
            }
        }

        let maxBytes = frames.map(\.packetBytes).max() ?? 0
        let avgBytes = frames.isEmpty ? 0 : frames.map(\.packetBytes).reduce(0, +) / frames.count
        var gopGaps: [Int] = []
        if keyIndices.count >= 2 {
            for k in 1..<keyIndices.count {
                gopGaps.append(keyIndices[k] - keyIndices[k - 1])
            }
        }
        let avgGOP = gopGaps.isEmpty
            ? Double(frames.count)
            : Double(gopGaps.reduce(0, +)) / Double(gopGaps.count)

        let summary = String(
            format: "共取樣 %d 幀 · I=%d / P=%d / B=%d · 平均 GOP=%.1f 幀 · 平均幀大小=%.1f KB · 峰值幀=%.1f KB",
            frames.count, iCount, pCount, bCount, avgGOP, Double(avgBytes) / 1024.0, Double(maxBytes) / 1024.0
        )

        return StreamEyeAnalysisReport(
            frames: frames,
            iFrameCount: iCount,
            pFrameCount: pCount,
            bFrameCount: bCount,
            averageGOPSize: avgGOP,
            maxFrameBytes: maxBytes,
            averageFrameBytes: avgBytes,
            summary: summary
        )
    }

    // MARK: - FFmpeg libvmaf + SSIM + PSNR Objective Full-Reference Scoring

    public struct VMAFComparisonReport: Codable, Sendable, Equatable {
        public let vmafScore: Double?          // 0 ... 100 (nil if libvmaf unavailable)
        public let ssimScore: Double?          // 0 ... 1
        public let psnrDB: Double?             // dB
        public let detailedGrade: DetailedQualityGrade
        public let sampledSeconds: Double
        public let summary: String

        public init(
            vmafScore: Double?,
            ssimScore: Double?,
            psnrDB: Double?,
            detailedGrade: DetailedQualityGrade,
            sampledSeconds: Double,
            summary: String
        ) {
            self.vmafScore = vmafScore
            self.ssimScore = ssimScore
            self.psnrDB = psnrDB
            self.detailedGrade = detailedGrade
            self.sampledSeconds = sampledSeconds
            self.summary = summary
        }
    }

    /// Runs native FFmpeg `libvmaf` + `ssim` + `psnr` between distorted (Slot B) and reference (Slot A) videos.
    /// Samples up to `maxSeconds` (default 20s) with `n_subsample=2` so 1080p/4K evaluation finishes in seconds!
    public func measureVMAFAndSSIM(
        distortedURL: URL,
        referenceURL: URL,
        startSeconds: Double = 0.0,
        maxSeconds: Double = 20.0
    ) async -> VMAFComparisonReport? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        let tmpJSON = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_vmaf_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpJSON) }

        let safeStart = max(0.0, startSeconds)
        let safeDur = max(2.0, min(60.0, maxSeconds))
        let refMeta = try? await ffprobe.probeMetadata(for: referenceURL)
        let is4K = (refMeta?.height ?? 0) >= 1800
        let vmafModelArg = is4K ? ":model=version=vmaf_4k_v0.6.1" : ""
        let escapedLog = tmpJSON.path.replacingOccurrences(of: ":", with: "\\:")

        // Single-pass filter_complex: align resolution via scale2ref -> split into libvmaf + ssim + psnr!
        let filter = """
        [0:v][1:v]scale2ref=flags=bicubic[dist][ref];\
        [dist]split=3[d1][d2][d3];\
        [ref]split=3[r1][r2][r3];\
        [d1][r1]libvmaf=log_fmt=json:log_path='\(escapedLog)':n_threads=4:n_subsample=2\(vmafModelArg)[vmafout];\
        [d2][r2]ssim[ssimout];\
        [d3][r3]psnr[psnrout]
        """

        var args = ["-y"]
        if safeStart > 0.1 {
            args += ["-ss", String(format: "%.2f", safeStart)]
        }
        args += ["-t", String(format: "%.2f", safeDur), "-i", distortedURL.path]
        if safeStart > 0.1 {
            args += ["-ss", String(format: "%.2f", safeStart)]
        }
        args += [
            "-t", String(format: "%.2f", safeDur), "-i", referenceURL.path,
            "-filter_complex", filter,
            "-map", "[vmafout]", "-map", "[ssimout]", "-map", "[psnrout]",
            "-an", "-sn", "-f", "null", "-"
        ]

        let res = try? await ProcessRunner.run(executableURL: ffmpeg, arguments: args)
        let stderr = res?.stderr ?? ""

        var vmaf: Double? = nil
        if let data = try? Data(contentsOf: tmpJSON), let text = String(data: data, encoding: .utf8) {
            vmaf = Self.parseVMAFJSON(text)
        }
        let (ssim, psnr) = Self.parseSSIMPSNRLog(stderr)
        guard vmaf != nil || ssim != nil || psnr != nil else { return nil }

        let composite: Double
        if let v = vmaf {
            composite = v
        } else if let s = ssim {
            composite = min(100.0, max(5.0, (s - 0.70) / 0.30 * 100.0))
        } else {
            composite = min(100.0, max(5.0, ((psnr ?? 30.0) - 22.0) / 24.0 * 100.0))
        }
        let grade = DetailedQualityGrade.from(score: composite)
        var parts: [String] = []
        if let v = vmaf { parts.append(String(format: "VMAF %.2f/100", v)) }
        if let s = ssim { parts.append(String(format: "SSIM %.4f", s)) }
        if let p = psnr { parts.append(String(format: "PSNR %.2f dB", p)) }
        let summary = "客觀參考評測（\(grade.rawValue) 級 · 取樣 \(Int(safeDur))s）：" + parts.joined(separator: " · ")

        return VMAFComparisonReport(
            vmafScore: vmaf,
            ssimScore: ssim,
            psnrDB: psnr,
            detailedGrade: grade,
            sampledSeconds: safeDur,
            summary: summary
        )
    }

    public static func parseVMAFJSON(_ jsonText: String) -> Double? {
        guard let data = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let pooled = root["pooled_metrics"] as? [String: Any],
           let vmafObj = pooled["vmaf"] as? [String: Any],
           let mean = vmafObj["mean"] as? Double {
            return mean
        }
        return nil
    }

    public static func parseSSIMPSNRLog(_ stderr: String) -> (ssim: Double?, psnr: Double?) {
        var ssimVal: Double? = nil
        var psnrVal: Double? = nil
        if let regex = try? NSRegularExpression(pattern: #"All:([0-9]+\.[0-9]+)"#),
           let m = regex.firstMatch(in: stderr, range: NSRange(stderr.startIndex..., in: stderr)),
           let r = Range(m.range(at: 1), in: stderr) {
            ssimVal = Double(stderr[r])
        }
        if let regex = try? NSRegularExpression(pattern: #"average:([0-9]+\.[0-9]+|inf)"#),
           let m = regex.firstMatch(in: stderr, range: NSRange(stderr.startIndex..., in: stderr)),
           let r = Range(m.range(at: 1), in: stderr) {
            let token = String(stderr[r])
            psnrVal = (token == "inf") ? 99.0 : Double(token)
        }
        return (ssimVal, psnrVal)
    }

    // MARK: - MediaInfo Deep Metadata Inspector (with automatic ffprobe fallback)

    public struct MediaInfoReport: Codable, Sendable, Equatable {
        public let usedMediaInfoCLI: Bool
        public let containerFormat: String
        public let writingApp: String
        public let videoSummary: String
        public let hdrFormat: String
        public let encodingSettings: String
        public let audioSummaries: [String]
        public let subtitleCount: Int

        public init(
            usedMediaInfoCLI: Bool,
            containerFormat: String,
            writingApp: String,
            videoSummary: String,
            hdrFormat: String,
            encodingSettings: String,
            audioSummaries: [String],
            subtitleCount: Int
        ) {
            self.usedMediaInfoCLI = usedMediaInfoCLI
            self.containerFormat = containerFormat
            self.writingApp = writingApp
            self.videoSummary = videoSummary
            self.hdrFormat = hdrFormat
            self.encodingSettings = encodingSettings
            self.audioSummaries = audioSummaries
            self.subtitleCount = subtitleCount
        }
    }

    public static func locateMediaInfoBinary() -> URL? {
        for path in ["/opt/homebrew/bin/mediainfo", "/usr/local/bin/mediainfo"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Extracts per-track bitrate (bps) and commercial audio format from `mediainfo --Output=JSON` when installed.
    public static func extractMediaInfoAudioTrackDetails(url: URL) async -> [(bitrateBps: Int64, commercialFormat: String)] {
        guard let miBin = locateMediaInfoBinary(),
              let res = try? await ProcessRunner.run(executableURL: miBin, arguments: ["--Output=JSON", url.path]),
              res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let media = root["media"] as? [String: Any],
              let tracks = media["track"] as? [[String: Any]] else {
            return []
        }
        return tracks
            .filter { ($0["@type"] as? String) == "Audio" }
            .map { a in
                let br = Int64(Double((a["BitRate"] as? String) ?? "0") ?? 0)
                let fmt = (a["Format_Commercial_IfAny"] as? String) ?? (a["Format"] as? String) ?? ""
                return (br, fmt)
            }
    }

    public func inspectMediaInfo(url: URL) async -> MediaInfoReport? {
        if let miBin = Self.locateMediaInfoBinary(),
           let res = try? await ProcessRunner.run(executableURL: miBin, arguments: ["--Output=JSON", url.path]),
           res.exitCode == 0,
           let parsed = Self.parseMediaInfoJSON(res.stdout) {
            return parsed
        }
        // Clean automatic fallback via ffprobe when mediainfo CLI is not installed
        guard let meta = try? await ffprobe.probeMetadata(for: url) else { return nil }
        let hdrDesc = meta.isHDR ? "HDR (\(meta.colorSpace) · \(meta.bitDepth)-bit)" : "SDR (\(meta.colorSpace) · \(meta.bitDepth)-bit)"
        let vDesc = "\(meta.codecName.uppercased()) · \(meta.resolutionLabel) · \(String(format: "%.2f", meta.fps)) fps · \(meta.pixelFormat) · \(meta.bitrateMbpsString)"
        let aList = meta.audioTracks.isEmpty
            ? (meta.audioStreamCount > 0 ? ["\(meta.audioCodec.uppercased()) · \(meta.audioLayoutLabel) · \(meta.audioSampleRate / 1000)kHz"] : [])
            : meta.audioTracks.map(\.displayLabel)
        return MediaInfoReport(
            usedMediaInfoCLI: false,
            containerFormat: url.pathExtension.uppercased(),
            writingApp: "ffprobe 回退解析（可執行 brew install media-info 啟用完整 MediaInfo）",
            videoSummary: vDesc,
            hdrFormat: hdrDesc,
            encodingSettings: "",
            audioSummaries: aList,
            subtitleCount: meta.subtitleStreamCount
        )
    }

    public static func parseMediaInfoJSON(_ jsonText: String) -> MediaInfoReport? {
        guard let data = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let media = root["media"] as? [String: Any],
              let tracks = media["track"] as? [[String: Any]] else {
            return nil
        }
        let general = tracks.first(where: { ($0["@type"] as? String) == "General" })
        let video = tracks.first(where: { ($0["@type"] as? String) == "Video" })
        let audios = tracks.filter { ($0["@type"] as? String) == "Audio" }
        let texts = tracks.filter { ($0["@type"] as? String) == "Text" }

        let container = (general?["Format"] as? String) ?? "Unknown"
        let writingApp = (general?["Encoded_Application"] as? String) ?? (general?["Encoded_Library"] as? String) ?? ""

        let vCodec = (video?["Format"] as? String) ?? ""
        let vProfile = (video?["Format_Profile"] as? String) ?? ""
        let vW = (video?["Width"] as? String) ?? ""
        let vH = (video?["Height"] as? String) ?? ""
        let vFPS = (video?["FrameRate"] as? String) ?? ""
        let vBitDepth = (video?["BitDepth"] as? String) ?? "8"
        let vSummary = [vCodec, vProfile, vW.isEmpty ? "" : "\(vW)×\(vH)", vFPS.isEmpty ? "" : "\(vFPS) fps", "\(vBitDepth)-bit"]
            .filter { !$0.isEmpty }.joined(separator: " · ")

        let hdrFormat = (video?["HDR_Format_String"] as? String)
            ?? (video?["HDR_Format"] as? String)
            ?? (video?["transfer_characteristics"] as? String)
            ?? "SDR"
        let encSettings = (video?["Encoded_Library_Settings"] as? String) ?? ""

        let audioSummaries: [String] = audios.enumerated().map { idx, a in
            let fmt = (a["Format_Commercial_IfAny"] as? String) ?? (a["Format"] as? String) ?? "Audio"
            let lang = (a["Language"] as? String)?.uppercased() ?? ""
            let title = (a["Title"] as? String) ?? ""
            let ch = (a["Channels"] as? String) ?? ""
            let brRaw = Double((a["BitRate"] as? String) ?? "0") ?? 0
            let br = brRaw > 0 ? String(format: "%.0f kbps", brRaw / 1000.0) : ""
            return ["軌 #\(idx + 1)", lang, title, fmt, ch.isEmpty ? "" : "\(ch)ch", br]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }

        return MediaInfoReport(
            usedMediaInfoCLI: true,
            containerFormat: container,
            writingApp: writingApp,
            videoSummary: vSummary,
            hdrFormat: hdrFormat,
            encodingSettings: encSettings,
            audioSummaries: audioSummaries,
            subtitleCount: texts.count
        )
    }

    // MARK: - Offline Tencent Cloud MPS-Style Anomaly Timeline Inspection (blackdetect / freezedetect / cropdetect / silencedetect)

    public enum MPSAnomalyKind: String, Codable, Sendable {
        case blackFrame = "黑屏 / 黑場"
        case freezeFrame = "靜幀 / 畫面卡頓"
        case audioSilence = "音訊無聲片段"
        case letterboxBorder = "黑邊偵測 (可裁切)"
        case exposureAbnormal = "過曝 / 過暗異常"
    }

    public struct MPSAnomalyEvent: Codable, Sendable, Equatable, Identifiable {
        public let id: String
        public let kind: MPSAnomalyKind
        public let startSeconds: Double
        public let durationSeconds: Double
        public let detail: String

        public init(kind: MPSAnomalyKind, startSeconds: Double, durationSeconds: Double, detail: String) {
            self.id = "\(kind.rawValue)_\(String(format: "%.2f", startSeconds))"
            self.kind = kind
            self.startSeconds = startSeconds
            self.durationSeconds = durationSeconds
            self.detail = detail
        }

        public var timestampLabel: String {
            let s = Int(startSeconds.rounded())
            return String(format: "%02d:%02d", s / 60, s % 60)
        }
    }

    public struct MPSQualityInspectionReport: Codable, Sendable, Equatable {
        public let events: [MPSAnomalyEvent]
        public let blackFrameCount: Int
        public let freezeFrameCount: Int
        public let silenceSegmentCount: Int
        public let detectedCropSpec: String?
        public let suggestedCropTopBottomPx: Int
        public let summary: String

        public init(
            events: [MPSAnomalyEvent],
            blackFrameCount: Int,
            freezeFrameCount: Int,
            silenceSegmentCount: Int,
            detectedCropSpec: String?,
            suggestedCropTopBottomPx: Int,
            summary: String
        ) {
            self.events = events
            self.blackFrameCount = blackFrameCount
            self.freezeFrameCount = freezeFrameCount
            self.silenceSegmentCount = silenceSegmentCount
            self.detectedCropSpec = detectedCropSpec
            self.suggestedCropTopBottomPx = suggestedCropTopBottomPx
            self.summary = summary
        }
    }

    /// Runs a 100% offline Tencent Cloud MPS-style multi-anomaly scan
    /// (`blackdetect` + `freezedetect` + `cropdetect` + `signalstats` luma exposure + `silencedetect`).
    public func runOfflineMPSInspection(
        url: URL,
        maxScanSeconds: Double = 120.0
    ) async -> MPSQualityInspectionReport? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        let meta = try? await ffprobe.probeMetadata(for: url)
        let scanDur = min(max(5.0, meta?.durationSeconds ?? maxScanSeconds), maxScanSeconds)

        var args = [
            "-y",
            "-t", String(format: "%.1f", scanDur),
            "-i", url.path,
            "-vf", "blackdetect=d=0.4:pix_th=0.10,freezedetect=n=0.003:d=1.2,cropdetect=24:16:0,signalstats,metadata=mode=print:key=lavfi.signalstats.YAVG"
        ]
        if (meta?.audioStreamCount ?? 0) > 0 {
            args += ["-af", "silencedetect=noise=-45dB:d=2.0"]
        } else {
            args += ["-an"]
        }
        args += ["-f", "null", "-"]

        let res = try? await ProcessRunner.run(executableURL: ffmpeg, arguments: args)
        guard let stderr = res?.stderr else { return nil }
        return Self.parseMPSFilterLog(stderr, sourceHeight: meta?.height ?? 0)
    }

    /// Pure deterministic parser for FFmpeg `blackdetect`, `freezedetect`, `cropdetect`, `signalstats` YAVG exposure, and `silencedetect` logs.
    public static func parseMPSFilterLog(_ stderr: String, sourceHeight: Int = 0) -> MPSQualityInspectionReport {
        var events: [MPSAnomalyEvent] = []
        var blackCount = 0
        var freezeCount = 0
        var silenceCount = 0
        var exposureCount = 0
        var lastCropSpec: String? = nil
        var cropTopBottomPx = 0

        let blackRe = try? NSRegularExpression(pattern: #"black_start:([0-9.]+)\s+black_end:([0-9.]+)\s+black_duration:([0-9.]+)"#)
        let freezeStartRe = try? NSRegularExpression(pattern: #"freeze_start:\s*([0-9.]+)"#)
        let freezeDurRe = try? NSRegularExpression(pattern: #"freeze_duration:\s*([0-9.]+)"#)
        let silenceEndRe = try? NSRegularExpression(pattern: #"silence_end:\s*([0-9.]+)\s*\|\s*silence_duration:\s*([0-9.]+)"#)
        let cropRe = try? NSRegularExpression(pattern: #"crop=([0-9]+):([0-9]+):([0-9]+):([0-9]+)"#)
        let ptsTimeRe = try? NSRegularExpression(pattern: #"pts_time:([0-9.]+)"#)
        let yavgRe = try? NSRegularExpression(pattern: #"YAVG[=:]\s*([0-9.]+)"#)

        var pendingFreezeStart: Double? = nil
        var currentPtsTime: Double = 0.0
        var lastExposureEventTime: Double = -10.0

        for line in stderr.split(whereSeparator: \.isNewline).map(String.init) {
            let range = NSRange(line.startIndex..., in: line)
            if let m = ptsTimeRe?.firstMatch(in: line, range: range),
               let rPts = Range(m.range(at: 1), in: line),
               let pts = Double(line[rPts]) {
                currentPtsTime = pts
            }
            if let m = yavgRe?.firstMatch(in: line, range: range),
               let rVal = Range(m.range(at: 1), in: line),
               let yavg = Double(line[rVal]) {
                if (yavg > 235.0 || (yavg >= 4.0 && yavg < 16.0)) && (currentPtsTime - lastExposureEventTime) >= 4.0 {
                    lastExposureEventTime = currentPtsTime
                    exposureCount += 1
                    let desc = yavg > 235.0
                        ? String(format: "畫面嚴重過曝 (YAVG=%.1f > 235)", yavg)
                        : String(format: "畫面嚴重欠曝/過暗 (YAVG=%.1f < 16)", yavg)
                    events.append(MPSAnomalyEvent(
                        kind: .exposureAbnormal,
                        startSeconds: currentPtsTime,
                        durationSeconds: 0.5,
                        detail: desc
                    ))
                }
            }
            if let m = blackRe?.firstMatch(in: line, range: range),
               let rStart = Range(m.range(at: 1), in: line),
               let rDur = Range(m.range(at: 3), in: line),
               let start = Double(line[rStart]), let dur = Double(line[rDur]) {
                blackCount += 1
                events.append(MPSAnomalyEvent(
                    kind: .blackFrame,
                    startSeconds: start,
                    durationSeconds: dur,
                    detail: String(format: "偵測到黑場 %.1f 秒", dur)
                ))
            }
            if let m = freezeStartRe?.firstMatch(in: line, range: range),
               let rStart = Range(m.range(at: 1), in: line) {
                pendingFreezeStart = Double(line[rStart])
            }
            if let m = freezeDurRe?.firstMatch(in: line, range: range),
               let rDur = Range(m.range(at: 1), in: line),
               let dur = Double(line[rDur]) {
                freezeCount += 1
                let st = pendingFreezeStart ?? 0.0
                pendingFreezeStart = nil
                events.append(MPSAnomalyEvent(
                    kind: .freezeFrame,
                    startSeconds: st,
                    durationSeconds: dur,
                    detail: String(format: "畫面靜止/卡頓 %.1f 秒", dur)
                ))
            }
            if let m = silenceEndRe?.firstMatch(in: line, range: range),
               let rEnd = Range(m.range(at: 1), in: line),
               let rDur = Range(m.range(at: 2), in: line),
               let end = Double(line[rEnd]), let dur = Double(line[rDur]) {
                silenceCount += 1
                events.append(MPSAnomalyEvent(
                    kind: .audioSilence,
                    startSeconds: max(0.0, end - dur),
                    durationSeconds: dur,
                    detail: String(format: "無聲片段 %.1f 秒 (<-45dB)", dur)
                ))
            }
            if let m = cropRe?.firstMatch(in: line, range: range),
               let rW = Range(m.range(at: 1), in: line),
               let rH = Range(m.range(at: 2), in: line),
               let rX = Range(m.range(at: 3), in: line),
               let rY = Range(m.range(at: 4), in: line) {
                let cw = String(line[rW]), ch = String(line[rH]), cx = String(line[rX]), cy = String(line[rY])
                lastCropSpec = "\(cw):\(ch):\(cx):\(cy)"
                if let yPx = Int(cy), let hPx = Int(ch), sourceHeight > 0, (sourceHeight - hPx) >= 32 {
                    cropTopBottomPx = max(yPx, (sourceHeight - hPx) / 2)
                }
            }
        }

        if cropTopBottomPx >= 16, let spec = lastCropSpec {
            events.append(MPSAnomalyEvent(
                kind: .letterboxBorder,
                startSeconds: 0.0,
                durationSeconds: 0.0,
                detail: "偵測上下黑邊約 \(cropTopBottomPx) px (crop=\(spec)，可套用於 Dolby Vision Level 5)"
            ))
        }

        events.sort { $0.startSeconds < $1.startSeconds }
        let summary: String
        if events.isEmpty {
            summary = "✅ 離線 MPS 全維度質檢通過：未偵測到黑屏、靜幀卡頓、過曝/欠曝、無聲段或明顯黑邊異常。"
        } else {
            let expText = exposureCount > 0 ? " · 曝光異常 \(exposureCount) 次" : ""
            summary = "⚠️ 離線 MPS 質檢檢出 \(events.count) 項事件：黑屏 \(blackCount) 次 · 靜幀 \(freezeCount) 次 · 無聲 \(silenceCount) 段\(expText)\(cropTopBottomPx >= 16 ? " · 上下黑邊 \(cropTopBottomPx)px" : "")"
        }

        return MPSQualityInspectionReport(
            events: events,
            blackFrameCount: blackCount,
            freezeFrameCount: freezeCount,
            silenceSegmentCount: silenceCount,
            detectedCropSpec: lastCropSpec,
            suggestedCropTopBottomPx: cropTopBottomPx,
            summary: summary
        )
    }
}
