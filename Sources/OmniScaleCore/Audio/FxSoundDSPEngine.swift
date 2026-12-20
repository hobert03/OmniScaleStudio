import Foundation

/// Native macOS ARM Swift DSP port of open-source **FxSound** (`fxsound2/fxsound-app` · `DfxDsp`).
/// Maps FxSound's 5 signature enhancement sliders (Clarity, Ambience, Surround Sound, Dynamic Boost, Bass Boost),
/// 9-band graphic equalizer (60 Hz – 16 kHz), and anti-clipping True-Peak limiter directly onto FFmpeg DSP chains.
public struct FxSoundDSPEngine: Sendable {
    public init() {}

    /// Builds a deterministic, broadcast-safe FFmpeg `-af` audio filtergraph faithfully reproducing FxSound DSP stages.
    /// Automatically skips `extrastereo` when `isMultichannel == true` (5.1/7.1) to keep discrete surround channels intact.
    public func buildFFmpegAudioFilterGraph(
        settings: FxSoundSettings,
        isMultichannel: Bool = false
    ) -> String? {
        guard settings.enabled else { return nil }

        var filters: [String] = []

        // 1. Bass Boost (0..10 -> gentle warm sub-bass shelf at 90 Hz, max +6.5 dB)
        if settings.bassBoost > 0.1 {
            let bassGain = (settings.bassBoost / 10.0) * 6.5
            filters.append(String(format: "bass=g=%.2f:f=90:w=0.65:t=q", bassGain))
        }

        // 2. Clarity (0..10 -> harmonic high-frequency restoration via crystalizer + 4.5 kHz presence shelf)
        if settings.clarity > 0.1 {
            let crystStrength = min(4.0, (settings.clarity / 10.0) * 3.2)
            let highGain = (settings.clarity / 10.0) * 4.2
            filters.append(String(format: "crystalizer=i=%.2f:c=1", crystStrength))
            filters.append(String(format: "highshelf=f=4500:g=%.2f:t=q:w=0.70", highGain))
        }

        // 3. 9-Band FxSound Graphic Equalizer (60, 170, 310, 600, 1k, 3k, 6k, 12k, 16k Hz)
        let freqs = FxSoundSettings.eqBandFrequenciesHz
        for (idx, freq) in freqs.enumerated() where idx < settings.eqBandsDB.count {
            let gain = settings.eqBandsDB[idx]
            if abs(gain) >= 0.15 {
                // Q=1.4 gives smooth musical band overlap matching graphic EQs
                filters.append(String(format: "equalizer=f=%d:t=q:w=1.4:g=%.2f", freq, gain))
            }
        }

        // 4. Surround Sound (0..10 -> stereo soundstage expansion; stereo-only so 5.1/7.1 channels stay pure)
        if !isMultichannel && settings.surroundSound > 0.1 {
            let m = 1.0 + (settings.surroundSound / 10.0) * 0.75
            filters.append(String(format: "extrastereo=m=%.2f:c=1", m))
        }

        // 5. Ambience (0..10 -> subtle natural early-reflection spatial warmth without muddy echo)
        if settings.ambience > 0.1 {
            let decay = min(0.32, (settings.ambience / 10.0) * 0.26)
            let inGain = max(0.82, 0.96 - decay * 0.30)
            filters.append(String(format: "aecho=%.2f:0.88:18|34:%.2f|%.2f", inGain, decay, decay * 0.55))
        }

        // 6. Dynamic Boost (0..10 -> punchy musical compression + gentle makeup gain without harsh pumping)
        if settings.dynamicBoost > 0.1 {
            let ratio = 1.4 + (settings.dynamicBoost / 10.0) * 2.4
            let threshold = max(0.06, 0.28 - (settings.dynamicBoost / 10.0) * 0.16)
            let makeup = 1.0 + (settings.dynamicBoost / 10.0) * 1.15
            filters.append(String(
                format: "acompressor=threshold=%.3f:ratio=%.2f:attack=12:release=160:makeup=%.2f:knee=4",
                threshold, ratio, makeup
            ))
        }

        // 7. True-Peak Anti-Clipping Limiter (-1.0 dBTP = 0.891 linear) so boosted tracks pass EBU R128 QC cleanly
        if settings.truePeakLimiterEnabled && !filters.isEmpty {
            filters.append("alimiter=limit=0.891:attack=5:release=50:level=0")
        }

        return filters.isEmpty ? nil : filters.joined(separator: ",")
    }

    /// Processes an audio track (or standalone audio file) through the FxSound macOS ARM DSP chain to 48 kHz lossless FLAC/WAV.
    public func processAudio(
        inputURL: URL,
        outputURL: URL,
        settings: FxSoundSettings,
        audioStreamIndex: Int? = nil,
        isMultichannel: Bool = false,
        ffmpegURL: URL,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> URL {
        guard let filterGraph = buildFFmpegAudioFilterGraph(settings: settings, isMultichannel: isMultichannel) else {
            if inputURL != outputURL {
                try? FileManager.default.removeItem(at: outputURL)
                try FileManager.default.copyItem(at: inputURL, to: outputURL)
            }
            return outputURL
        }

        onLog?(String(
            format: "🎛️ [FxSound macOS ARM DSP] 套用預設「%@」(Clarity=%.1f · Ambience=%.1f · Surround=%.1f · DynBoost=%.1f · Bass=%.1f)...",
            settings.preset.rawValue, settings.clarity, settings.ambience,
            isMultichannel ? 0.0 : settings.surroundSound, settings.dynamicBoost, settings.bassBoost
        ))

        var args = ["-y", "-v", "error", "-i", inputURL.path]
        if let streamIdx = audioStreamIndex {
            args += ["-map", "0:a:\(streamIdx)"]
        } else {
            args += ["-vn"]
        }
        args += ["-af", filterGraph, "-ar", "48000"]

        let ext = outputURL.pathExtension.lowercased()
        switch ext {
        case "flac":
            args += ["-c:a", "flac", "-compression_level", "5"]
        case "wav":
            args += ["-c:a", "pcm_s24le"]
        case "m4a", "aac":
            args += ["-c:a", "aac", "-b:a", isMultichannel ? "640k" : "320k"]
        case "eac3":
            args += ["-c:a", "eac3", "-b:a", "640k"]
        case "ac3":
            args += ["-c:a", "ac3", "-b:a", "448k"]
        default:
            args += ["-c:a", "flac", "-compression_level", "5"]
        }
        args.append(outputURL.path)

        let res = try await ProcessRunner.run(executableURL: ffmpegURL, arguments: args)
        guard res.exitCode == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            throw ProcessRunnerError.nonZeroExit(command: "fxsound-dsp", code: res.exitCode, stderr: res.stderr)
        }
        onLog?("✅ [FxSound DSP] 音質強化處理完成：\(outputURL.lastPathComponent)")
        return outputURL
    }
}
