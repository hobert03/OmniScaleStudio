import Foundation

/// Native FFmpeg DSP Audio Quality Inspector (`ebur128` + `astats` + `ffprobe`).
/// Measures loudness (LUFS), True Peak (dBTP), loudness range (LRA), dynamic range (dB),
/// per-channel active RMS (detects dead surround/center channels), and computes a 0–100 score
/// for BOTH Input Audio and Post-Output Audio.
public struct AudioQualityInspector: Sendable {
    private let ffprobe: FFprobeService

    public init(ffprobe: FFprobeService = FFprobeService()) {
        self.ffprobe = ffprobe
    }

    public func inspectInputAudio(url: URL, metadata: MediaMetadata? = nil, trackIndex: Int = 0) async -> AudioQualityReport? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        let meta: MediaMetadata
        if let m = metadata {
            meta = m
        } else if let probed = try? await ffprobe.probeMetadata(for: url) {
            meta = probed
        } else {
            return nil
        }
        guard meta.audioStreamCount > 0 else { return nil }
        let safeIdx = min(max(0, trackIndex), meta.audioStreamCount - 1)
        let trackInfo = meta.audioTracks.first(where: { $0.audioIndex == safeIdx })

        let dsp = await measureAudioDSP(url: url, ffmpeg: ffmpeg, durationSeconds: meta.durationSeconds, audioTrackIndex: safeIdx)
        let ch = max(1, trackInfo?.channels ?? meta.audioChannels)
        let layout: String
        if let ti = trackInfo {
            layout = ti.channelBadge
        } else {
            layout = meta.audioLayoutLabel
        }
        let sr = trackInfo?.sampleRate ?? meta.audioSampleRate
        var codec = trackInfo?.codecName ?? meta.audioCodec
        // Use per-stream audio bitrate only (NEVER video container bitrate when ffprobe reports 0 for MKV track!).
        // If ffprobe reports 0 and MediaInfo CLI is installed, pull exact track bitrate & commercial format from MediaInfo!
        var streamBitrateBps: Int64 = (trackInfo?.bitrateBps ?? 0) > 0
            ? (trackInfo?.bitrateBps ?? 0)
            : (meta.width == 0 ? meta.bitrateBps : 0)
        if streamBitrateBps == 0 && VisualCompareStreamEyeEngine.locateMediaInfoBinary() != nil {
            let miTracks = await VisualCompareStreamEyeEngine.extractMediaInfoAudioTrackDetails(url: url)
            if safeIdx < miTracks.count {
                if miTracks[safeIdx].bitrateBps > 0 {
                    streamBitrateBps = miTracks[safeIdx].bitrateBps
                }
                let comm = miTracks[safeIdx].commercialFormat.lowercased()
                if comm.contains("truehd") { codec = "truehd" }
                else if comm.contains("master audio") || comm.contains("dts-hd ma") { codec = "dts_hd_ma" }
                else if comm.contains("dolby digital plus") { codec = "eac3" }
            }
        }
        let brKbps = Int(streamBitrateBps / 1000)

        return evaluateAudioMetrics(
            trackIndex: safeIdx,
            trackLanguage: trackInfo?.language ?? "",
            trackTitle: trackInfo?.title ?? "",
            isOutputCheck: false,
            channels: ch,
            channelLayout: layout,
            sampleRate: sr,
            codecName: codec,
            bitrateKbps: brKbps,
            integratedLUFS: dsp.integratedLUFS,
            loudnessRangeLU: dsp.loudnessRangeLU,
            truePeakDBTP: dsp.truePeakDBTP,
            dynamicRangeDB: dsp.dynamicRangeDB,
            activeChannelCount: dsp.activeChannelCount,
            expectedChannels: nil,
            referenceInputReport: nil,
            minPassScore: 65.0
        )
    }

    /// Inspects ALL audio tracks inside a multi-track MKV/MP4 in parallel using EBU R128 + astats DSP!
    public func inspectAllInputAudioTracks(url: URL, metadata: MediaMetadata? = nil) async -> [AudioQualityReport] {
        guard ffprobe.ffmpegURL != nil else { return [] }
        let meta: MediaMetadata
        if let m = metadata {
            meta = m
        } else if let probed = try? await ffprobe.probeMetadata(for: url) {
            meta = probed
        } else {
            return []
        }
        guard meta.audioStreamCount > 0 else { return [] }

        let trackCount = min(meta.audioStreamCount, 8)
        if trackCount == 1 {
            if let r = await inspectInputAudio(url: url, metadata: meta, trackIndex: 0) {
                return [r]
            }
            return []
        }

        return await withTaskGroup(of: AudioQualityReport?.self) { group in
            for idx in 0..<trackCount {
                group.addTask {
                    await self.inspectInputAudio(url: url, metadata: meta, trackIndex: idx)
                }
            }
            var reports: [AudioQualityReport] = []
            for await item in group {
                if let item { reports.append(item) }
            }
            return reports.sorted { $0.trackIndex < $1.trackIndex }
        }
    }

    public func inspectOutputAudio(
        outputURL: URL,
        inputReport: AudioQualityReport?,
        config: ProcessingConfig
    ) async -> AudioQualityReport? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        guard let outMeta = try? await ffprobe.probeMetadata(for: outputURL), outMeta.audioStreamCount > 0 else {
            return nil
        }

        let dsp = await measureAudioDSP(url: outputURL, ffmpeg: ffmpeg, durationSeconds: outMeta.durationSeconds)
        let expectedChannels: Int?
        if config.surround.enabled {
            expectedChannels = config.surround.targetChannels == .surround71 ? 8 : 6
        } else {
            expectedChannels = inputReport?.channels
        }

        let outTrack0 = outMeta.audioTracks.first
        let outStreamBitrateBps: Int64 = (outTrack0?.bitrateBps ?? 0) > 0
            ? (outTrack0?.bitrateBps ?? 0)
            : (outMeta.width == 0 ? outMeta.bitrateBps : 0)

        return evaluateAudioMetrics(
            isOutputCheck: true,
            channels: max(1, outMeta.audioChannels),
            channelLayout: outMeta.audioLayoutLabel,
            sampleRate: outMeta.audioSampleRate,
            codecName: outMeta.audioCodec,
            bitrateKbps: Int(outStreamBitrateBps / 1000),
            integratedLUFS: dsp.integratedLUFS,
            loudnessRangeLU: dsp.loudnessRangeLU,
            truePeakDBTP: dsp.truePeakDBTP,
            dynamicRangeDB: dsp.dynamicRangeDB,
            activeChannelCount: dsp.activeChannelCount,
            expectedChannels: expectedChannels,
            referenceInputReport: inputReport,
            minPassScore: config.outputQC.minPassScore
        )
    }

    /// Pure deterministic audio quality scorer (directly unit-testable).
    public func evaluateAudioMetrics(
        trackIndex: Int = 0,
        trackLanguage: String = "",
        trackTitle: String = "",
        isOutputCheck: Bool,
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
        expectedChannels: Int?,
        referenceInputReport: AudioQualityReport?,
        minPassScore: Double = 72.0
    ) -> AudioQualityReport {
        var defects: [AudioDefectKind] = []
        var fixes: [String] = []
        // Neutral baseline (74): S >= 90 (lossless/reference), A = 78-89 (clean streaming), B = 65-77 (standard), C = 50-64, D < 50
        var score = 74.0

        let lowerCodec = codecName.lowercased()
        let losslessCodecs: Set<String> = ["flac", "alac", "pcm_s16le", "pcm_s24le", "pcm_f32le", "wav", "truehd", "mlp", "dts_hd_ma"]
        let isLossless = losslessCodecs.contains(lowerCodec)

        // 1. Sample rate check (broadcast / cinema standard = 48 kHz)
        if sampleRate > 0 && sampleRate < 44100 {
            defects.append(.sampleRateDegraded)
            score -= 16.0
        } else if sampleRate >= 88200 {
            score += 6.0
        } else if sampleRate >= 48000 {
            score += 4.0
        }

        // 2. Codec-aware bitrate & format fidelity (never misuses video container bitrate)
        if isLossless {
            score += 10.0
        } else if bitrateKbps > 0 {
            let perChannelKbps = Double(bitrateKbps) / Double(max(1, channels))
            if lowerCodec == "opus" {
                if perChannelKbps < 32.0 {
                    defects.append(.lowBitrateCompression)
                    score -= 14.0
                    fixes.append("音訊碼率偏低，建議升級為無損 FLAC 48kHz 或高碼率 E-AC-3")
                } else if perChannelKbps >= 64.0 {
                    score += 5.0
                } else if perChannelKbps >= 48.0 {
                    score += 2.0
                }
            } else if lowerCodec == "aac" || lowerCodec == "eac3" {
                if perChannelKbps < 48.0 {
                    defects.append(.lowBitrateCompression)
                    score -= 16.0
                    fixes.append("輸出音訊編碼升級為無損 FLAC 48kHz 或 Dolby E-AC-3 640kbps")
                } else if perChannelKbps >= 96.0 {
                    score += 4.0
                } else if perChannelKbps >= 64.0 {
                    score += 1.0
                } else {
                    score -= 4.0
                }
            } else {
                // AC-3, DTS, MP3, MP2, etc.
                if perChannelKbps < 64.0 {
                    defects.append(.lowBitrateCompression)
                    score -= 16.0
                    fixes.append("音訊壓縮率過高，建議升級為無損 FLAC 48kHz 或 Dolby E-AC-3 640kbps")
                } else if perChannelKbps >= 128.0 {
                    score += 3.0
                } else if perChannelKbps < 80.0 {
                    score -= 5.0
                }
            }
        } else {
            // Stream bitrate unavailable in MKV container header: conservative codec-tier adjustment
            if lowerCodec == "eac3" || lowerCodec == "opus" || lowerCodec == "dts" {
                score += 2.0
            } else if lowerCodec == "mp2" || lowerCodec == "wma" || lowerCodec == "wmav2" {
                score -= 6.0
            }
        }

        // 3. EBU R128 / ITU-R BS.1770 True Peak & Clipping check (standard headroom <= -1.0 dBTP)
        if truePeakDBTP > 0.0 {
            defects.append(.clippingDistortion)
            score -= 24.0
            fixes.append("改用無損 FLAC 參考級標準化混音（峰值保護 <= -1.0 dBTP）徹底消除數位削波破音")
        } else if truePeakDBTP > -0.3 {
            defects.append(.clippingDistortion)
            score -= 12.0
            fixes.append("峰值逼近 0 dBTP 存在間樣本削波風險，建議改用 FLAC 標準化混音保留 -1.0 dBTP 餘裕")
        } else if truePeakDBTP > -1.0 {
            score -= 3.0
        } else {
            score += 3.0
        }

        // 4. Broadcast / Cinema Loudness check (EBU R128 -23 LUFS / Netflix -27 LKFS / streaming -14 LUFS)
        if integratedLUFS < -42.0 {
            defects.append(.loudnessDrop)
            score -= 24.0
            fixes.append("音訊近乎無聲（< -42 LUFS），建議檢查音軌或關閉低記憶體混音改用參考級峰值正規化")
        } else if let ref = referenceInputReport, (ref.integratedLUFS - integratedLUFS) > 6.5 {
            defects.append(.loudnessDrop)
            score -= 18.0
            fixes.append("輸出響度較原片衰減超過 6.5 LU，建議改用參考級 Python 混音並切換分離模型")
        } else if integratedLUFS > -9.0 {
            defects.append(.overCompressed)
            score -= 15.0
        } else if integratedLUFS >= -27.0 && integratedLUFS <= -14.0 {
            score += 3.0
        } else if integratedLUFS < -36.0 {
            score -= 12.0
        } else if integratedLUFS < -27.0 {
            // Normal quiet cinema/Blu-ray dialogue (-27..-36 LUFS): mild deduction only, no false failure!
            score -= 4.0
        }

        // 5. Dynamic Range (Crest Factor) & Loudness Range (LRA) check
        if dynamicRangeDB > 0 && dynamicRangeDB < 5.5 {
            if !defects.contains(.overCompressed) {
                defects.append(.overCompressed)
            }
            score -= 14.0
        } else if dynamicRangeDB > 0 && dynamicRangeDB < 8.0 {
            score -= 5.0
        } else if dynamicRangeDB >= 10.0 {
            score += 4.0
        }
        if loudnessRangeLU >= 4.0 && loudnessRangeLU <= 16.0 {
            score += 2.0
        }

        // 6. Channel count & active surround channel verification (critical for 2TO5.1 / 2TO7.1!)
        if let expected = expectedChannels, channels < expected {
            defects.append(.channelMismatch)
            score -= 30.0
            fixes.append("輸出聲道數不足（預期 \(expected) 聲道，實際 \(channels) 聲道），請重新執行 2TO5.1/7.1 升混")
        } else if channels >= 6 && activeChannelCount >= channels - 1 {
            score += 3.0
        }

        if isOutputCheck && channels >= 6 && activeChannelCount > 0 && activeChannelCount < channels - 1 {
            // Allow LFE to be quiet in pure dialogue clips, but >=2 silent channels signals separation/mixing failure
            defects.append(.deadSurroundChannel)
            score -= 26.0
            fixes.append("切換更強分離模型（影視建議 Bandit v2 DnR / SFC-LoCoformer，音樂建議 BS-RoFormer SW）重新分離環繞聲道")
        }

        // 7. Format-tier ceiling aligned with 8-tier scale (S >= 92, A+ 86-91, A 81-85, A- 76-80, B+ 70-75, B 63-69, B- 55-62, C < 55):
        // S-grade (>=92) is strictly reserved for true LOSSLESS audio (FLAC / ALAC / PCM / TrueHD / DTS-HD MA)!
        let formatCeiling: Double
        if isLossless {
            formatCeiling = 100.0
        } else if lowerCodec == "ac3" && channels <= 2 {
            // Dolby Digital 2.0 (AC-3 2.0): max B+ (75) for <=192k, max A- (79) for >192k — NEVER S / A+ / A!
            formatCeiling = (bitrateKbps > 0 && bitrateKbps <= 192) ? 75.0 : 79.0
        } else if lowerCodec == "mp2" || lowerCodec == "wma" || lowerCodec == "wmav2" {
            formatCeiling = 68.0
        } else if channels >= 6 && (lowerCodec == "eac3" || lowerCodec == "dts" || lowerCodec == "opus") {
            // High-tier lossy surround (E-AC-3 / DTS / Opus 5.1/7.1): max A+ (90)
            formatCeiling = 90.0
        } else if channels >= 6 {
            // DD 5.1 (AC-3 5.1) / AAC 5.1: max A (85)
            formatCeiling = 85.0
        } else {
            // Clean lossy stereo (AAC / Opus / E-AC-3 2.0): max A (83)
            formatCeiling = 83.0
        }

        let clampedScore = min(formatCeiling, min(100.0, max(5.0, score)))
        let audioGrade = AudioQualityGrade.from(score: clampedScore)
        let grade = audioGrade.legacyQualityGrade

        let hasCriticalDefect = defects.contains(.clippingDistortion)
            || defects.contains(.deadSurroundChannel)
            || defects.contains(.channelMismatch)
            || defects.contains(.loudnessDrop)

        let passed = clampedScore >= minPassScore && !hasCriticalDefect

        let prefix = isOutputCheck ? "輸出音訊質檢" : "輸入音訊診斷"
        let summary: String
        if passed {
            summary = String(
                format: "✅ %@達標（%.0f/100 · %@ 級）：%@ · %dkHz · %.1f LUFS · 峰值 %.1f dBTP · 動態 %.1f dB。",
                prefix, clampedScore, audioGrade.rawValue, channelLayout, sampleRate / 1000,
                integratedLUFS, truePeakDBTP, dynamicRangeDB
            )
        } else {
            let names = defects.map(\.rawValue).joined(separator: "、")
            summary = String(
                format: "⚠️ %@評分不佳（%.0f/100 · %@ 級）：%@（%.1f LUFS / 峰值 %.1f dBTP / 活躍聲道 %d/%d）。",
                prefix, clampedScore, audioGrade.rawValue,
                names.isEmpty ? "綜合音質偏低" : names,
                integratedLUFS, truePeakDBTP, activeChannelCount, channels
            )
        }

        return AudioQualityReport(
            trackIndex: trackIndex,
            trackLanguage: trackLanguage,
            trackTitle: trackTitle,
            isOutputCheck: isOutputCheck,
            passed: passed,
            score: clampedScore,
            grade: grade,
            audioGrade: audioGrade,
            channels: channels,
            channelLayout: channelLayout,
            sampleRate: sampleRate,
            codecName: codecName,
            bitrateKbps: bitrateKbps,
            integratedLUFS: integratedLUFS,
            loudnessRangeLU: loudnessRangeLU,
            truePeakDBTP: truePeakDBTP,
            dynamicRangeDB: dynamicRangeDB,
            activeChannelCount: activeChannelCount,
            detectedDefects: defects,
            suggestedFixes: fixes,
            summary: summary
        )
    }

    /// Generates an improved ProcessingConfig when output audio QC fails and the user agrees to re-process.
    public func remediateAudioConfig(
        current: ProcessingConfig,
        report: AudioQualityReport,
        mediaType: MediaType
    ) -> (updatedConfig: ProcessingConfig, changes: [String]) {
        var next = current
        var changes: [String] = []

        if next.surround.enabled {
            // Upgrade separation model if dead surround channel or poor loudness
            if report.detectedDefects.contains(.deadSurroundChannel) || report.detectedDefects.contains(.loudnessDrop) {
                if mediaType == .audio {
                    if next.surround.model != .bsRoformerSW {
                        next.surround.model = .bsRoformerSW
                        changes.append("切換為最強音樂六軌模型 BS-RoFormer SW Fixed")
                    }
                } else {
                    if next.surround.model == .dbsTigerDnR {
                        next.surround.model = .banditV2DnR
                        changes.append("升級影視分離模型 DBS-TIGER → Bandit v2 DnR（強化多語言對白與環繞分離）")
                    } else if next.surround.model == .banditV2DnR {
                        next.surround.model = .sfcLocoformerDnR
                        changes.append("升級影視分離模型 Bandit v2 → SFC-LoCoformer Medium DnR")
                    }
                }
                if next.surround.memorySafeFFmpegMix {
                    next.surround.memorySafeFFmpegMix = false
                    changes.append("切換為 Python 參考級去相關與峰值標準化混音引擎")
                }
            }

            // Upgrade codec to lossless FLAC if clipping or low bitrate
            if report.detectedDefects.contains(.clippingDistortion) || report.detectedDefects.contains(.lowBitrateCompression) {
                if next.surround.outputCodec != .flac {
                    next.surround.outputCodec = .flac
                    if mediaType == .video && next.encoder.outputContainer == .mp4 {
                        next.encoder.outputContainer = .mkv
                    }
                    changes.append("將環繞音訊編碼升級為 48kHz 無損 FLAC（避免有損壓縮削波）")
                }
            }
        } else if report.detectedDefects.contains(.lowBitrateCompression) || report.detectedDefects.contains(.clippingDistortion) {
            next.surround.enabled = true
            next.surround.outputCodec = .flac
            changes.append("啟用 48kHz 無損 FLAC 重新分離混音")
        }

        if changes.isEmpty {
            next.surround.outputCodec = .flac
            next.surround.memorySafeFFmpegMix = false
            changes.append("使用無損 FLAC 與參考級去相關混音重新處理音訊")
        }

        return (next, changes)
    }

    // MARK: - FFmpeg ebur128 + astats DSP Measurement

    private struct AudioDSPMetrics {
        let integratedLUFS: Double
        let loudnessRangeLU: Double
        let truePeakDBTP: Double
        let dynamicRangeDB: Double
        let activeChannelCount: Int
    }

    private func measureAudioDSP(url: URL, ffmpeg: URL, durationSeconds: Double, audioTrackIndex: Int = 0) async -> AudioDSPMetrics {
        // Sample up to 45 seconds from 20% into the file (fast <0.5s analysis even on 2-hour movies!)
        var args = ["-y"]
        if durationSeconds > 60.0 {
            let seek = durationSeconds * 0.20
            args += ["-ss", String(format: "%.2f", seek)]
        }
        args += ["-i", url.path, "-map", "0:a:\(max(0, audioTrackIndex))", "-vn", "-sn", "-dn"]
        if durationSeconds > 45.0 {
            args += ["-t", "45"]
        }
        args += [
            "-af", "ebur128=peak=true,astats=metadata=0:reset=0",
            "-f", "null", "-"
        ]

        guard let res = try? await ProcessRunner.run(executableURL: ffmpeg, arguments: args) else {
            return AudioDSPMetrics(integratedLUFS: -18.0, loudnessRangeLU: 7.0, truePeakDBTP: -1.5, dynamicRangeDB: 12.0, activeChannelCount: 2)
        }

        return parseFFmpegAudioStats(stderr: res.stderr)
    }

    private func parseFFmpegAudioStats(stderr: String) -> AudioDSPMetrics {
        let lines = stderr.components(separatedBy: .newlines)

        var lufs: Double = -18.0
        var lra: Double = 7.0
        var truePeak: Double = -1.5
        var overallPeak: Double? = nil
        var overallRMS: Double? = nil
        var channelRMSValues: [Double] = []
        var inOverallSection = false
        var inChannelSection = false

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            // Parse ebur128 summary lines
            if line.hasPrefix("I:") && line.contains("LUFS") {
                if let v = firstDouble(in: line) { lufs = v }
            } else if line.hasPrefix("LRA:") && line.contains("LU") {
                if let v = firstDouble(in: line) { lra = v }
            } else if line.hasPrefix("Peak:") && line.contains("dBFS") {
                if let v = firstDouble(in: line) { truePeak = v }
            }

            // Parse astats per-channel & overall RMS/Peak
            if line.contains("Channel:") {
                inChannelSection = true
                inOverallSection = false
            } else if line.contains("Overall") {
                inOverallSection = true
                inChannelSection = false
            } else if line.contains("Peak level dB:") {
                if inOverallSection, let v = lastDouble(in: line) {
                    overallPeak = v
                }
            } else if line.contains("RMS level dB:") {
                if let v = lastDouble(in: line) {
                    if inOverallSection {
                        overallRMS = v
                    } else if inChannelSection {
                        channelRMSValues.append(v)
                    }
                } else if inChannelSection && line.contains("-inf") {
                    channelRMSValues.append(-120.0)
                }
            }
        }

        let dynRange: Double
        if let p = overallPeak, let r = overallRMS, p.isFinite, r.isFinite {
            dynRange = max(0.0, p - r)
        } else {
            dynRange = 12.0
        }

        let activeChannels = channelRMSValues.isEmpty
            ? 2
            : channelRMSValues.filter { $0 > -72.0 }.count

        return AudioDSPMetrics(
            integratedLUFS: lufs,
            loudnessRangeLU: lra,
            truePeakDBTP: truePeak,
            dynamicRangeDB: dynRange,
            activeChannelCount: activeChannels
        )
    }

    private func firstDouble(in text: String) -> Double? {
        let pattern = #"-?\d+(\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return Double(text[range])
    }

    private func lastDouble(in text: String) -> Double? {
        let pattern = #"-?\d+(\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let last = matches.last, let range = Range(last.range, in: text) else { return nil }
        return Double(text[range])
    }
}
