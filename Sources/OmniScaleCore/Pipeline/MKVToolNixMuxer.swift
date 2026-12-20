import Foundation

/// Native macOS ARM wrapper for **MKVToolNix** (`mkvmerge` & `mkvpropedit`).
/// Provides lossless Matroska (.mkv) multiplexing preserving Dolby Vision `BlockAdditionMapping`,
/// HDR10 static metadata, chapters, embedded ASS subtitle fonts, and multi-audio language/default tags.
public struct MKVToolNixMuxer: Sendable {
    public init() {}

    /// Locates `mkvmerge` across Homebrew ARM64/Intel, PATH, and `/Applications/MKVToolNix-*.app`.
    public static func locateMKVMerge() -> URL? {
        if let found = FFprobeService.locateBinary("mkvmerge") {
            return found
        }
        return locateInApplicationsBundle(toolName: "mkvmerge")
    }

    /// Locates `mkvpropedit` across Homebrew ARM64/Intel, PATH, and `/Applications/MKVToolNix-*.app`.
    public static func locateMKVPropedit() -> URL? {
        if let found = FFprobeService.locateBinary("mkvpropedit") {
            return found
        }
        return locateInApplicationsBundle(toolName: "mkvpropedit")
    }

    private static func locateInApplicationsBundle(toolName: String) -> URL? {
        let fm = FileManager.default
        guard let apps = try? fm.contentsOfDirectory(atPath: "/Applications") else { return nil }
        for app in apps.sorted().reversed() where app.lowercased().hasPrefix("mkvtoolnix") && app.hasSuffix(".app") {
            let candidate = "/Applications/\(app)/Contents/MacOS/\(toolName)"
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    public struct AdditionalAudioTrack: Sendable {
        public let fileURL: URL
        public let language: String
        public let trackName: String
        public let isDefault: Bool

        public init(fileURL: URL, language: String, trackName: String, isDefault: Bool) {
            self.fileURL = fileURL
            self.language = language
            self.trackName = trackName
            self.isDefault = isDefault
        }
    }

    /// Builds ordered `mkvmerge` CLI arguments (global flags first, then per-input track options right before each input).
    public static func buildMKVMergeArguments(
        videoInputURL: URL,
        originalMediaURL: URL?,
        additionalAudioTracks: [AdditionalAudioTrack],
        outputMKVURL: URL,
        settings: MKVToolNixSettings,
        keepOriginalAudio: Bool,
        keepOriginalSubtitles: Bool,
        selectedOriginalAudioStreamIndex: Int? = nil
    ) -> [String] {
        var args: [String] = ["-o", outputMKVURL.path]

        if let title = settings.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            args += ["--title", title]
        }
        if !settings.writeTrackStatisticsTags {
            args.append("--disable-track-statistics-tags")
        }

        // Input 1: Primary rendered/upgraded video stream (strip any stray audio/subtitles from temp video)
        args += ["--no-audio", "--no-subtitles", "--no-chapters", "--no-attachments", "--default-track-flag", "0:yes", videoInputURL.path]

        // Input 2..N: Generated Surround / AudioSR / FxSound audio tracks (placed first so players default to enhanced audio!)
        for track in additionalAudioTracks {
            let lang = (settings.defaultAudioLanguageOverride?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? (track.language.isEmpty ? "und" : track.language)
            args += [
                "--no-video", "--no-subtitles", "--no-chapters", "--no-attachments",
                "--language", "0:\(lang)",
                "--track-name", "0:\(track.trackName)",
                "--default-track-flag", "0:\(track.isDefault ? "yes" : "no")",
                track.fileURL.path
            ]
        }

        // Last Input: Original container supplying untouched audio tracks, subtitles, chapters & ASS font attachments!
        if let orig = originalMediaURL, keepOriginalAudio || keepOriginalSubtitles || settings.preserveChapters || settings.preserveAttachments {
            args.append("--no-video")
            if !keepOriginalAudio {
                args.append("--no-audio")
            } else if let onlyAudioIdx = selectedOriginalAudioStreamIndex {
                // Note: mkvmerge track IDs include video at 0; keeping all audio or targeting via mkvmerge's audio selector
                args += ["--audio-tracks", "\(onlyAudioIdx + 1)"]
            }
            if !keepOriginalSubtitles {
                args.append("--no-subtitles")
            }
            if !settings.preserveChapters {
                args.append("--no-chapters")
            }
            if !settings.preserveAttachments {
                args.append("--no-attachments")
            }
            args.append(orig.path)
        }

        return args
    }

    /// Executes `mkvmerge` cleanly (official MKVToolNix exit code 0 = OK, 1 = OK with non-fatal warnings, >=2 = Error).
    public func muxToMKV(
        videoInputURL: URL,
        originalMediaURL: URL?,
        additionalAudioTracks: [AdditionalAudioTrack],
        outputMKVURL: URL,
        settings: MKVToolNixSettings,
        keepOriginalAudio: Bool,
        keepOriginalSubtitles: Bool,
        selectedOriginalAudioStreamIndex: Int? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> Bool {
        guard let mkvmerge = Self.locateMKVMerge() else {
            return false
        }
        let args = Self.buildMKVMergeArguments(
            videoInputURL: videoInputURL,
            originalMediaURL: originalMediaURL,
            additionalAudioTracks: additionalAudioTracks,
            outputMKVURL: outputMKVURL,
            settings: settings,
            keepOriginalAudio: keepOriginalAudio,
            keepOriginalSubtitles: keepOriginalSubtitles,
            selectedOriginalAudioStreamIndex: selectedOriginalAudioStreamIndex
        )
        onLog?("📦 [MKVToolNix · mkvmerge] 啟動專業無損 Matroska 封裝（保留章節/字體附件/多聲軌/Dolby Vision 標頭）...")
        let res = try await ProcessRunner.run(executableURL: mkvmerge, arguments: args)
        guard (res.exitCode == 0 || res.exitCode == 1), FileManager.default.fileExists(atPath: outputMKVURL.path) else {
            onLog?("⚠️ [MKVToolNix] mkvmerge 回傳錯誤 (code=\(res.exitCode))，自動無縫回退至 FFmpeg 封裝：\(res.stderr.prefix(240))")
            return false
        }
        if res.exitCode == 1 {
            onLog?("ℹ️ [MKVToolNix] 封裝完成（附帶非致命提示，已生成標準 MKV 索引）")
        } else {
            onLog?("✅ [MKVToolNix] Matroska 無損封裝完成：\(outputMKVURL.lastPathComponent)")
        }
        return true
    }

    /// Runs `mkvpropedit` in-place to patch MKV title or default audio language without rewriting multi-GB video streams.
    public func patchMKVMetadataInPlace(
        mkvURL: URL,
        title: String? = nil,
        defaultAudioLanguage: String? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async -> Bool {
        guard let propedit = Self.locateMKVPropedit() else { return false }
        var args = [mkvURL.path]
        var hasEdits = false
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            args += ["--edit", "info", "--set", "title=\(t)"]
            hasEdits = true
        }
        if let lang = defaultAudioLanguage?.trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty {
            args += ["--edit", "track:a1", "--set", "language=\(lang)"]
            hasEdits = true
        }
        guard hasEdits else { return false }
        if let res = try? await ProcessRunner.run(executableURL: propedit, arguments: args), res.exitCode == 0 {
            onLog?("🏷️ [MKVToolNix · mkvpropedit] 已免重寫就地更新 MKV 標題/主音軌語言標籤")
            return true
        }
        return false
    }
}
