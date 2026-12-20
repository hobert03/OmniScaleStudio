import Foundation
import ImageIO

public enum FFprobeError: LocalizedError {
    case ffprobeNotFound
    case ffmpegNotFound
    case invalidJSON
    case noVisualStream

    public var errorDescription: String? {
        switch self {
        case .ffprobeNotFound: return "未找到 ffprobe，請確認已安裝 FFmpeg（brew install ffmpeg）"
        case .ffmpegNotFound: return "未找到 ffmpeg，請確認已安裝 FFmpeg（brew install ffmpeg）"
        case .invalidJSON: return "無法解析媒體中繼資料"
        case .noVisualStream: return "檔案中不包含有效的影像或影片軌"
        }
    }
}

public struct FFprobeService: Sendable {
    public let ffmpegURL: URL?
    public let ffprobeURL: URL?

    public init(ffmpegURL: URL? = nil, ffprobeURL: URL? = nil) {
        self.ffmpegURL = ffmpegURL ?? Self.locateBinary("ffmpeg")
        self.ffprobeURL = ffprobeURL ?? Self.locateBinary("ffprobe")
    }

    public static func locateBinary(_ name: String) -> URL? {
        let appSupportBin = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OmniScaleStudio/engines/bin/\(name)")
        let bundleBin = Bundle.main.resourceURL?.appendingPathComponent("engines/bin/\(name)")

        let candidates: [URL?] = [
            bundleBin,
            appSupportBin,
            URL(fileURLWithPath: "/opt/homebrew/bin/\(name)"),
            URL(fileURLWithPath: "/usr/local/bin/\(name)"),
            URL(fileURLWithPath: "/usr/bin/\(name)")
        ]
        for candidate in candidates.compactMap({ $0 }) {
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public func probeMetadata(for url: URL) async throws -> MediaMetadata {
        let mediaType = MediaType.detect(from: url)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        // Fast native path for standard static images when ffprobe isn't required or as fallback
        if mediaType == .image, ffprobeURL == nil {
            return try probeStaticImageNative(url: url, fileSize: fileSize)
        }

        guard let ffprobe = ffprobeURL else {
            if mediaType == .image {
                return try probeStaticImageNative(url: url, fileSize: fileSize)
            }
            throw FFprobeError.ffprobeNotFound
        }

        let res = try await ProcessRunner.run(
            executableURL: ffprobe,
            arguments: [
                "-v", "quiet",
                "-print_format", "json",
                "-show_format",
                "-show_streams",
                url.path
            ]
        )

        guard res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if mediaType == .image {
                return try probeStaticImageNative(url: url, fileSize: fileSize)
            }
            throw FFprobeError.invalidJSON
        }

        let streams = json["streams"] as? [[String: Any]] ?? []
        let format = json["format"] as? [String: Any] ?? [:]

        let audioStreams = streams.filter { ($0["codec_type"] as? String) == "audio" }
        let audioTracks: [AudioTrackInfo] = audioStreams.enumerated().map { (ord, s) in
            let tags = s["tags"] as? [String: Any] ?? [:]
            let disp = s["disposition"] as? [String: Any] ?? [:]
            let lang = (tags["language"] as? String) ?? (tags["LANGUAGE"] as? String) ?? ""
            let title = (tags["title"] as? String) ?? (tags["TITLE"] as? String) ?? ""
            let isDef = (disp["default"] as? Int ?? 0) == 1
            let br = Int64((s["bit_rate"] as? String) ?? "0") ?? 0
            return AudioTrackInfo(
                audioIndex: ord,
                streamIndex: s["index"] as? Int ?? ord,
                codecName: s["codec_name"] as? String ?? "",
                channels: s["channels"] as? Int ?? 0,
                channelLayout: s["channel_layout"] as? String ?? "",
                sampleRate: Int((s["sample_rate"] as? String) ?? "0") ?? 0,
                language: lang,
                title: title,
                isDefault: isDef,
                bitrateBps: br
            )
        }
        let primaryAudio = audioStreams.first
        let audioCount = audioStreams.count
        let audioChannels = primaryAudio?["channels"] as? Int ?? 0
        let audioLayout = primaryAudio?["channel_layout"] as? String ?? ""
        let audioCodec = primaryAudio?["codec_name"] as? String ?? ""
        let audioSampleRate = Int((primaryAudio?["sample_rate"] as? String) ?? "0") ?? 0
        let subtitleCount = streams.filter { ($0["codec_type"] as? String) == "subtitle" }.count

        if mediaType == .audio {
            guard let audioStream = primaryAudio else {
                throw FFprobeError.noVisualStream
            }
            let durStr = (audioStream["duration"] as? String) ?? (format["duration"] as? String) ?? "0"
            let duration = Double(durStr) ?? 0
            let brStr = (audioStream["bit_rate"] as? String) ?? (format["bit_rate"] as? String) ?? "0"
            let bitrate = Int64(brStr) ?? 0
            return MediaMetadata(
                width: 0,
                height: 0,
                fps: 0,
                rFrameRate: 0,
                isVFR: false,
                durationSeconds: duration,
                frameCount: 0,
                bitrateBps: bitrate,
                codecName: audioCodec.isEmpty ? url.pathExtension.lowercased() : audioCodec,
                pixelFormat: "audio",
                bitDepth: 16,
                colorSpace: "audio",
                isHDR: false,
                isInterlaced: false,
                audioStreamCount: audioCount,
                subtitleStreamCount: subtitleCount,
                audioChannels: audioChannels,
                audioChannelLayout: audioLayout,
                audioCodec: audioCodec,
                audioSampleRate: audioSampleRate,
                audioTracks: audioTracks,
                fileSizeBytes: fileSize
            )
        }

        guard let videoStream = streams.first(where: { ($0["codec_type"] as? String) == "video" }) else {
            throw FFprobeError.noVisualStream
        }

        let width = videoStream["width"] as? Int ?? 0
        let height = videoStream["height"] as? Int ?? 0
        let avgFPS = parseRationalFPS(videoStream["avg_frame_rate"] as? String)
        let rFPS = parseRationalFPS(videoStream["r_frame_rate"] as? String)
        let fps = avgFPS > 0 ? avgFPS : (rFPS > 0 ? rFPS : 24.0)
        let isVFR = (avgFPS > 0 && rFPS > 0 && abs(avgFPS - rFPS) > 0.5 && mediaType == .video)

        let durationStr = (videoStream["duration"] as? String) ?? (format["duration"] as? String) ?? "0"
        let duration = Double(durationStr) ?? 0

        let nbFramesStr = videoStream["nb_frames"] as? String
        let frameCount: Int
        if let nStr = nbFramesStr, let n = Int(nStr), n > 0 {
            frameCount = n
        } else if mediaType == .image {
            frameCount = 1
        } else {
            frameCount = max(1, Int((duration * fps).rounded()))
        }

        let bitRateStr = (videoStream["bit_rate"] as? String) ?? (format["bit_rate"] as? String) ?? "0"
        var bitrate = Int64(bitRateStr) ?? 0
        if bitrate == 0 && duration > 0 && fileSize > 0 {
            bitrate = Int64(Double(fileSize * 8) / duration)
        }

        let codecName = videoStream["codec_name"] as? String ?? "unknown"
        let pixFmt = videoStream["pix_fmt"] as? String ?? "yuv420p"
        let bitDepth = inferBitDepth(from: pixFmt, rawBits: videoStream["bits_per_raw_sample"] as? String)
        let colorSpace = (videoStream["color_space"] as? String) ?? (videoStream["color_primaries"] as? String) ?? "bt709"
        let colorTransfer = (videoStream["color_transfer"] as? String)?.lowercased() ?? ""
        let isHDR = colorTransfer.contains("smpte2084") || colorTransfer.contains("arib-std-b67") || colorSpace.lowercased().contains("bt2020")

        let fieldOrder = (videoStream["field_order"] as? String)?.lowercased() ?? "progressive"
        var isInterlaced = ["tt", "bb", "tb", "bt"].contains(fieldOrder)

        // Optional quick idet check for suspicious DVD/SD videos (<= 576p)
        if !isInterlaced && mediaType == .video && height <= 576 && duration > 2.0, let ffmpeg = ffmpegURL {
            isInterlaced = await detectInterlacingViaIdet(url: url, ffmpeg: ffmpeg, startSec: min(duration * 0.25, 10.0))
        }

        return MediaMetadata(
            width: width,
            height: height,
            fps: mediaType == .image ? 0 : fps,
            rFrameRate: mediaType == .image ? 0 : rFPS,
            isVFR: isVFR,
            durationSeconds: duration,
            frameCount: frameCount,
            bitrateBps: bitrate,
            codecName: codecName,
            pixelFormat: pixFmt,
            bitDepth: bitDepth,
            colorSpace: colorSpace,
            isHDR: isHDR,
            isInterlaced: isInterlaced,
            audioStreamCount: audioCount,
            subtitleStreamCount: subtitleCount,
            audioChannels: audioChannels,
            audioChannelLayout: audioLayout,
            audioCodec: audioCodec,
            audioSampleRate: audioSampleRate,
            audioTracks: audioTracks,
            fileSizeBytes: fileSize
        )
    }

    public func extractThumbnail(for url: URL, to destination: URL, duration: Double) async -> Bool {
        let mediaType = MediaType.detect(from: url)
        if mediaType == .image {
            try? FileManager.default.removeItem(at: destination)
            return (try? FileManager.default.copyItem(at: url, to: destination)) != nil
        }
        guard let ffmpeg = ffmpegURL else { return false }
        let seekTime = max(0, min(duration * 0.2, 15.0))
        let res = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y",
                "-ss", String(format: "%.2f", seekTime),
                "-i", url.path,
                "-frames:v", "1",
                "-vf", "scale='min(960,iw)':-2",
                destination.path
            ]
        )
        return res?.exitCode == 0 && FileManager.default.fileExists(atPath: destination.path)
    }

    private func probeStaticImageNative(url: URL, fileSize: Int64) throws -> MediaMetadata {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            throw FFprobeError.noVisualStream
        }
        let width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let depth = props[kCGImagePropertyDepth] as? Int ?? 8
        return MediaMetadata(
            width: width,
            height: height,
            fps: 0,
            rFrameRate: 0,
            isVFR: false,
            durationSeconds: 0,
            frameCount: 1,
            bitrateBps: 0,
            codecName: url.pathExtension.lowercased(),
            pixelFormat: "rgba",
            bitDepth: depth,
            colorSpace: "srgb",
            isHDR: false,
            isInterlaced: false,
            audioStreamCount: 0,
            subtitleStreamCount: 0,
            fileSizeBytes: fileSize
        )
    }

    private func detectInterlacingViaIdet(url: URL, ffmpeg: URL, startSec: Double) async -> Bool {
        guard let res = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-ss", String(format: "%.2f", startSec),
                "-i", url.path,
                "-vf", "idet",
                "-frames:v", "60",
                "-an", "-f", "null", "-"
            ]
        ) else { return false }

        // Parse Multi frame detection line: TFF: X BFF: Y Progressive: Z
        let lines = res.stderr.components(separatedBy: .newlines)
        guard let multiLine = lines.last(where: { $0.contains("Multi frame detection:") }) else {
            return false
        }
        let tff = extractInt(after: "TFF:", in: multiLine)
        let bff = extractInt(after: "BFF:", in: multiLine)
        let prog = extractInt(after: "Progressive:", in: multiLine)
        let interlaced = tff + bff
        return interlaced > 10 && interlaced > prog
    }

    private func extractInt(after marker: String, in text: String) -> Int {
        guard let range = text.range(of: marker) else { return 0 }
        let suffix = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let digits = suffix.prefix(while: { $0.isNumber })
        return Int(digits) ?? 0
    }

    private func parseRationalFPS(_ str: String?) -> Double {
        guard let str = str, !str.isEmpty else { return 0 }
        let parts = str.split(separator: "/")
        if parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den > 0 {
            return num / den
        }
        return Double(str) ?? 0
    }

    private func inferBitDepth(from pixFmt: String, rawBits: String?) -> Int {
        if let raw = rawBits, let b = Int(raw), b > 0 {
            return b
        }
        let lower = pixFmt.lowercased()
        if lower.contains("12le") || lower.contains("12be") || lower.contains("p12") { return 12 }
        if lower.contains("10le") || lower.contains("10be") || lower.contains("p010") || lower.contains("10") { return 10 }
        return 8
    }
}
