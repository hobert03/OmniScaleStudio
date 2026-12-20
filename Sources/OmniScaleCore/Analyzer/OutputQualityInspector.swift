import Foundation
import CoreGraphics

public struct SourceSampleBaseline: Sendable {
    public let sourceSharpness: Double
    public let sourceNoise: Double
    public let colorHistograms: [Int: [Float]] // sample index -> 48-bin RGB histogram

    public init(sourceSharpness: Double, sourceNoise: Double, colorHistograms: [Int: [Float]]) {
        self.sourceSharpness = sourceSharpness
        self.sourceNoise = sourceNoise
        self.colorHistograms = colorHistograms
    }
}

public struct OutputQualityInspector: Sendable {
    private let ffprobe: FFprobeService

    public init(ffprobe: FFprobeService = FFprobeService()) {
        self.ffprobe = ffprobe
    }

    /// Automatically selects the most visually detailed 15–60s segment from the full video (avoiding dark intros/outros)
    /// and extracts a standalone sample clip for fast quality verification.
    public func extractRepresentativeSample(
        from inputURL: URL,
        metadata: MediaMetadata,
        requestedDuration: Int,
        destinationURL: URL,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> (startSeconds: Double, actualDuration: Double) {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }

        let clampedDuration = Double(min(60, max(15, requestedDuration)))
        let totalDur = metadata.durationSeconds

        // If the video is already <= clampedDuration + 3s, just use the whole clip
        if totalDur <= clampedDuration + 3.0 {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.copyItem(at: inputURL, to: destinationURL)
            onLog?(String(format: "片長 %.1f 秒已在抽檢長度內，直接作為質檢樣本。", totalDur))
            return (0.0, max(1.0, totalDur))
        }

        // Probe 3 candidate timestamps (25%, 50%, 70%) IN PARALLEL to pick the richest scene (avoids black fades/credits)
        let maxStart = max(0.0, totalDur - clampedDuration)
        let candidateFracs = [0.25, 0.50, 0.70]
        var bestStart = min(maxStart, totalDur * 0.35)
        var bestRichness: Double = -1.0

        let probeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_qc_probe_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: probeDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probeDir) }

        let probeResults: [(Double, Double)] = await withTaskGroup(of: (Double, Double)?.self) { group in
            for (i, frac) in candidateFracs.enumerated() {
                let candidateStart = min(maxStart, totalDur * frac)
                let midTime = candidateStart + clampedDuration * 0.5
                let frameOut = probeDir.appendingPathComponent("cand_\(i).png")
                group.addTask {
                    let res = try? await ProcessRunner.run(
                        executableURL: ffmpeg,
                        arguments: [
                            "-y",
                            "-ss", String(format: "%.2f", midTime),
                            "-i", inputURL.path,
                            "-frames:v", "1",
                            "-compression_level", "0",
                            "-an", "-sn",
                            frameOut.path
                        ]
                    )
                    if res?.exitCode == 0, let img = FrameMetricsEngine.loadCGImage(from: frameOut) {
                        let m = FrameMetricsEngine.analyzeSpatialMetrics(image: img)
                        let richness = m.sharpnessScore * 0.6 + (1.0 - m.flatRegionRatio) * 30.0 + m.saturationVividness * 20.0
                        return (candidateStart, richness)
                    }
                    return nil
                }
            }
            var out: [(Double, Double)] = []
            for await item in group {
                if let item { out.append(item) }
            }
            return out
        }

        for (candStart, richness) in probeResults where richness > bestRichness {
            bestRichness = richness
            bestStart = candStart
        }

        onLog?(String(format: "🔍 輸出質檢自動剪輯：從全片 %.1f 秒處截取 %.0f 秒高細節代表片段進行檢驗...", bestStart, clampedDuration))

        // Fast lossless stream-copy cut first
        let copyRes = try await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y",
                "-ss", String(format: "%.3f", bestStart),
                "-i", inputURL.path,
                "-t", String(format: "%.3f", clampedDuration),
                "-map", "0:v:0",
                "-map", "0:a?",
                "-c", "copy",
                "-avoid_negative_ts", "make_zero",
                destinationURL.path
            ]
        )

        if copyRes.exitCode != 0 || !FileManager.default.fileExists(atPath: destinationURL.path) {
            // Accurate re-encode fallback if container doesn't support clean stream copy
            let fbRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y",
                    "-ss", String(format: "%.3f", bestStart),
                    "-i", inputURL.path,
                    "-t", String(format: "%.3f", clampedDuration),
                    "-map", "0:v:0",
                    "-map", "0:a?",
                    "-c:v", "libx264", "-crf", "16", "-preset", "ultrafast",
                    "-c:a", "copy",
                    destinationURL.path
                ]
            )
            guard fbRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-qc-cut", code: fbRes.exitCode, stderr: fbRes.stderr)
            }
        }

        return (bestStart, clampedDuration)
    }

    /// Extracts & analyzes source sample metrics ONCE in parallel so multi-attempt QC retries skip redundant source decoding.
    public func extractSourceBaseline(
        sourceSampleURL: URL,
        sampleDurationSeconds: Double,
        samplePoints: Int = 6
    ) async -> SourceSampleBaseline? {
        guard let ffmpeg = ffprobe.ffmpegURL else { return nil }
        let srcDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_qc_src_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: srcDir) }

        let safeDur = max(1.0, sampleDurationSeconds)
        let extracted: [(Int, FrameSpatialMetrics, [Float]?)] = await withTaskGroup(of: (Int, FrameSpatialMetrics, [Float]?)?.self) { group in
            for i in 0..<samplePoints {
                let frac = 0.10 + (0.80 * Double(i) / Double(max(1, samplePoints - 1)))
                let ts = safeDur * frac
                let sFile = srcDir.appendingPathComponent("s_\(i).png")
                group.addTask {
                    _ = try? await ProcessRunner.run(
                        executableURL: ffmpeg,
                        arguments: [
                            "-y", "-ss", String(format: "%.3f", ts),
                            "-i", sourceSampleURL.path,
                            "-frames:v", "1", "-compression_level", "0",
                            "-an", "-sn", sFile.path
                        ]
                    )
                    guard let sImg = FrameMetricsEngine.loadCGImage(from: sFile) else { return nil }
                    let m = FrameMetricsEngine.analyzeSpatialMetrics(image: sImg)
                    let hist = FrameMetricsEngine.buildFrameSignature(image: sImg)?.colorHist
                    return (i, m, hist)
                }
            }
            var list: [(Int, FrameSpatialMetrics, [Float]?)] = []
            for await item in group {
                if let item { list.append(item) }
            }
            return list
        }
        guard !extracted.isEmpty else { return nil }
        let metrics = extracted.map { $0.1 }
        var hists: [Int: [Float]] = [:]
        for (idx, _, h) in extracted {
            if let h { hists[idx] = h }
        }
        return SourceSampleBaseline(
            sourceSharpness: avg(metrics.map(\.sharpnessScore), fallback: 45.0),
            sourceNoise: avg(metrics.map(\.noiseScore), fallback: 15.0),
            colorHistograms: hists
        )
    }

    /// Compares processed output sample against original source sample across sharpness, noise, blockiness,
    /// banding, color fidelity, and temporal smoothness (parallelized + reuses cached source baseline across retries).
    public func inspect(
        sourceSampleURL: URL,
        outputSampleURL: URL,
        sampleStartSeconds: Double,
        sampleDurationSeconds: Double,
        config: ProcessingConfig,
        contentType: ContentType = .anime2D,
        attemptIndex: Int = 1,
        keepSamplePath: String? = nil,
        cachedSourceBaseline: SourceSampleBaseline? = nil
    ) async throws -> OutputQCReport {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_qc_inspect_\(UUID().uuidString)")
        let outDir = tempDir.appendingPathComponent("out")
        let burstDir = tempDir.appendingPathComponent("burst")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: burstDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let samplePoints = 6
        let safeDur = max(1.0, sampleDurationSeconds)

        // Reuse cached source baseline if provided, otherwise extract it once in parallel
        let baseline: SourceSampleBaseline?
        if let cached = cachedSourceBaseline {
            baseline = cached
        } else {
            baseline = await extractSourceBaseline(
                sourceSampleURL: sourceSampleURL,
                sampleDurationSeconds: safeDur,
                samplePoints: samplePoints
            )
        }

        // Run output sample frame extraction (6 points) + 24-frame temporal burst CONCURRENTLY
        let needTemporalBurst = (config.interpolationEngine != .none)
        let burstStart = safeDur > 4.0 ? safeDur * 0.40 : 0.0

        async let burstTask: Double = {
            guard needTemporalBurst else { return 88.0 }
            _ = try? await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y",
                    "-ss", String(format: "%.2f", burstStart),
                    "-i", outputSampleURL.path,
                    "-frames:v", "24",
                    "-vf", "scale=160:90:flags=fast_bilinear",
                    "-compression_level", "0",
                    "-an", "-sn",
                    burstDir.appendingPathComponent("b_%03d.png").path
                ]
            )
            let burstFiles = ((try? FileManager.default.contentsOfDirectory(at: burstDir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "png" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let burstSigs = burstFiles.compactMap { FrameMetricsEngine.buildFrameSignature(from: $0) }
            return computeTemporalSmoothness(signatures: burstSigs)
        }()

        let outSamples: [(FrameSpatialMetrics, Double?)] = await withTaskGroup(of: (FrameSpatialMetrics, Double?)?.self) { group in
            for i in 0..<samplePoints {
                let frac = 0.10 + (0.80 * Double(i) / Double(max(1, samplePoints - 1)))
                let ts = safeDur * frac
                let oFile = outDir.appendingPathComponent("o_\(i).png")
                let srcHist = baseline?.colorHistograms[i]
                group.addTask {
                    _ = try? await ProcessRunner.run(
                        executableURL: ffmpeg,
                        arguments: [
                            "-y", "-ss", String(format: "%.3f", ts),
                            "-i", outputSampleURL.path,
                            "-frames:v", "1", "-compression_level", "0",
                            "-an", "-sn", oFile.path
                        ]
                    )
                    guard let oImg = FrameMetricsEngine.loadCGImage(from: oFile) else { return nil }
                    let m = FrameMetricsEngine.analyzeSpatialMetrics(image: oImg)
                    var delta: Double? = nil
                    if let sHist = srcHist, let oSig = FrameMetricsEngine.buildFrameSignature(image: oImg) {
                        var histL1: Float = 0
                        for b in 0..<min(48, min(sHist.count, oSig.colorHist.count)) {
                            histL1 += abs(sHist[b] - oSig.colorHist[b])
                        }
                        delta = min(100.0, Double(histL1) / 6.0 * 180.0)
                    }
                    return (m, delta)
                }
            }
            var res: [(FrameSpatialMetrics, Double?)] = []
            for await item in group {
                if let item { res.append(item) }
            }
            return res
        }

        let temporalSmoothness = await burstTask
        let optionalVMAF: VisualCompareStreamEyeEngine.VMAFComparisonReport? = config.outputQC.enableVMAFCrossCheck
            ? await measureOptionalVMAF(
                sourceSampleURL: sourceSampleURL,
                outputSampleURL: outputSampleURL,
                maxSeconds: min(15.0, safeDur)
            )
            : nil
        let outMetrics = outSamples.map(\.0)
        let colorDeltas = outSamples.compactMap(\.1)

        let srcSharp = baseline?.sourceSharpness ?? 45.0
        let srcNoise = baseline?.sourceNoise ?? 15.0
        // Tail-weighted aggregation: prevents 1-2 heavily noisy/blurry scenes from being diluted by cleaner sample frames!
        let outSharp = lowest2Weighted(outMetrics.map(\.sharpnessScore), fallback: 50.0)
        let outCelCrisp = lowest2Weighted(outMetrics.map(\.celLineCrispness), fallback: outSharp)
        let outNoise = worst2Weighted(outMetrics.map(\.noiseScore), fallback: 12.0)
        let outBlock = worst2Weighted(outMetrics.map(\.blockinessScore), fallback: 10.0)
        let outBand = worst2Weighted(outMetrics.map(\.bandingScore), fallback: 12.0)
        let colorShift = worst2Weighted(colorDeltas, fallback: 5.0)

        let baseReport = evaluateMetrics(
            sampleStartSeconds: sampleStartSeconds,
            sampleDurationSeconds: sampleDurationSeconds,
            sourceSharpness: srcSharp,
            sourceNoise: srcNoise,
            outputSharpness: outSharp,
            celLineCrispness: outCelCrisp,
            outputNoise: outNoise,
            outputBlockiness: outBlock,
            outputBanding: outBand,
            colorShiftDelta: colorShift,
            temporalSmoothnessScore: temporalSmoothness,
            config: config,
            contentType: contentType,
            attemptIndex: attemptIndex,
            sampleOutputPath: keepSamplePath
        )

        guard let vmafRep = optionalVMAF, (vmafRep.vmafScore != nil || vmafRep.ssimScore != nil) else {
            return baseReport
        }

        var mergedDefects = baseReport.detectedDefects
        var mergedPassed = baseReport.passed
        var mergedScore = baseReport.score
        var vmafNotes: [String] = []
        if let v = vmafRep.vmafScore {
            vmafNotes.append(String(format: "VMAF %.1f", v))
            if v < 68.0 {
                mergedPassed = false
                mergedScore = min(mergedScore, max(45.0, v))
                if !mergedDefects.contains(.lowDetailGain) {
                    mergedDefects.append(.lowDetailGain)
                }
            } else if v >= 90.0 {
                mergedScore = min(100.0, mergedScore + 2.0)
            }
        }
        if let s = vmafRep.ssimScore {
            vmafNotes.append(String(format: "SSIM %.4f", s))
        }
        let vmafSuffix = vmafNotes.isEmpty ? "" : " | 客觀交叉驗證：\(vmafNotes.joined(separator: " · "))"
        return OutputQCReport(
            passed: mergedPassed,
            score: mergedScore,
            grade: DetailedQualityGrade.from(score: mergedScore).legacyQualityGrade,
            sampleStartSeconds: baseReport.sampleStartSeconds,
            sampleDurationSeconds: baseReport.sampleDurationSeconds,
            sourceSharpness: baseReport.sourceSharpness,
            outputSharpness: baseReport.outputSharpness,
            celLineCrispness: baseReport.celLineCrispness,
            outputNoise: baseReport.outputNoise,
            outputBlockiness: baseReport.outputBlockiness,
            outputBanding: baseReport.outputBanding,
            colorShiftDelta: baseReport.colorShiftDelta,
            temporalSmoothnessScore: baseReport.temporalSmoothnessScore,
            detectedDefects: mergedDefects,
            remediationApplied: baseReport.remediationApplied,
            attemptIndex: baseReport.attemptIndex,
            sampleOutputPath: baseReport.sampleOutputPath,
            vmafScore: vmafRep.vmafScore,
            ssimScore: vmafRep.ssimScore,
            summary: baseReport.summary + vmafSuffix
        )
    }

    /// Lightweight standalone temporal smoothness check for Step 2 (Post-QC RIFE FPS Gate).
    public func inspectTemporalSmoothnessOnly(
        videoURL: URL,
        sampleDurationSeconds: Double
    ) async -> Double {
        guard let ffmpeg = ffprobe.ffmpegURL else { return 85.0 }
        let burstDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_fps_qc_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: burstDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: burstDir) }

        let safeDur = max(1.0, sampleDurationSeconds)
        let burstStart = safeDur > 4.0 ? safeDur * 0.40 : 0.0
        _ = try? await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y",
                "-ss", String(format: "%.2f", burstStart),
                "-i", videoURL.path,
                "-frames:v", "28",
                "-vf", "scale=160:90:flags=fast_bilinear",
                "-an", "-sn",
                burstDir.appendingPathComponent("b_%03d.png").path
            ]
        )
        let burstFiles = ((try? FileManager.default.contentsOfDirectory(at: burstDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let burstSigs = burstFiles.compactMap { FrameMetricsEngine.buildFrameSignature(from: $0) }
        return computeTemporalSmoothness(signatures: burstSigs)
    }

    /// Pure metric scoring & defect classifier (also directly unit-testable).
    public func evaluateMetrics(
        sampleStartSeconds: Double,
        sampleDurationSeconds: Double,
        sourceSharpness: Double,
        sourceNoise: Double,
        outputSharpness: Double,
        celLineCrispness: Double? = nil,
        outputNoise: Double,
        outputBlockiness: Double,
        outputBanding: Double,
        colorShiftDelta: Double,
        temporalSmoothnessScore: Double,
        config: ProcessingConfig,
        contentType: ContentType = .anime2D,
        attemptIndex: Int = 1,
        sampleOutputPath: String? = nil
    ) -> OutputQCReport {
        var defects: [OutputDefectKind] = []
        let effectiveCelCrisp = celLineCrispness ?? outputSharpness
        let isAnimeContent = (contentType == .anime2D || contentType == .illustration)

        // Apply strict ink-line crispness gate ONLY to 2D anime/illustration (prevents false fails on live-action TV drama bokeh/skin!)
        let isHighScaleUpscale = config.scaleFactor >= 3 && config.upscaleEngine != .none
        if outputSharpness < sourceSharpness * 0.88
            || outputSharpness < 32.0
            || (isHighScaleUpscale && (outputSharpness < 48.0 || (isAnimeContent && effectiveCelCrisp < 54.0))) {
            defects.append(.overSmoothed)
        } else if config.upscaleEngine != .none && sourceSharpness < 58.0 && (outputSharpness < sourceSharpness * 1.08 || (isAnimeContent && effectiveCelCrisp < 58.0)) {
            defects.append(.lowDetailGain)
        }
        if outputBlockiness > 20.0 {
            defects.append(.residualBlockiness)
        }
        // Strict Noise Gate: catches BOTH absolute heavy noise (>20), upscaler-amplified detail noise (+4.5 over source),
        // AND failure to denoise an already noisy source!
        if outputNoise > 20.0
            || (outputNoise > sourceNoise + 4.5 && outputNoise > 13.0)
            || (sourceNoise >= 18.0 && outputNoise > sourceNoise * 0.85 && config.upscaleEngine != .none) {
            defects.append(.amplifiedNoise)
        }
        if colorShiftDelta > 18.0 {
            defects.append(.colorShift)
        }
        if outputBanding > 24.0 {
            defects.append(.bandingDetected)
        }
        if config.interpolationEngine != .none && temporalSmoothnessScore < 64.0 {
            defects.append(.temporalGhosting)
        }

        // Composite output quality score (0 ... 100):
        // Prevent noisy frames from earning fake sharpness bonuses, and heavily penalize excess noise & blockiness!
        let rawSharpnessGain = (outputSharpness - sourceSharpness) * 0.55
        let sharpnessGainBonus = outputNoise > 18.0
            ? min(2.0, max(-18.0, rawSharpnessGain))
            : min(15.0, max(-18.0, rawSharpnessGain))
        let crispAdjustment = isAnimeContent
            ? (effectiveCelCrisp - 55.0) * 0.24
            : (outputSharpness - 42.0) * 0.26
        let excessNoisePenalty = max(0.0, (outputNoise - 15.0) * 0.90)
        let score = min(100.0, max(5.0,
            70.0 +
            sharpnessGainBonus +
            (outputSharpness - 46.0) * 0.24 +
            crispAdjustment -
            outputNoise * 0.68 -
            excessNoisePenalty -
            outputBlockiness * 0.58 -
            outputBanding * 0.25 -
            colorShiftDelta * 0.42 -
            max(0.0, (80.0 - temporalSmoothnessScore) * 0.35)
        ))

        let grade: QualityGrade
        switch score {
        case 86...: grade = .s
        case 74..<86: grade = .a
        case 60..<74: grade = .b
        case 44..<60: grade = .c
        default: grade = .d
        }

        // STRICT PASS GATE: NEVER pass if noise is amplified/heavy, blockiness remains, sharpness dropped, color shifted, or ghosting occurred!
        let passed = score >= config.outputQC.minPassScore
            && !defects.contains(.overSmoothed)
            && !defects.contains(.lowDetailGain)
            && !defects.contains(.amplifiedNoise)
            && !defects.contains(.residualBlockiness)
            && !defects.contains(.colorShift)
            && !defects.contains(.temporalGhosting)

        let detailed = DetailedQualityGrade.from(score: score)
        let summary: String
        if passed {
            summary = String(format: "✅ 質檢達標（評分 %.0f/100 · %@ 級）：清晰度 %.0f→%.0f，線稿銳度 %.0f，塊效應 %.0f，噪點 %.0f，色彩偏差 %.1f。",
                             score, detailed.rawValue, sourceSharpness, outputSharpness, effectiveCelCrisp, outputBlockiness, outputNoise, colorShiftDelta)
        } else {
            let defectNames = defects.map(\.rawValue).joined(separator: "、")
            summary = String(format: "⚠️ 輸出畫質不佳（評分 %.0f/100 · %@ 級，門檻 %.0f · 線稿銳度 %.0f）：偵測到 %@",
                             score, detailed.rawValue, config.outputQC.minPassScore, effectiveCelCrisp,
                             defectNames.isEmpty ? "綜合畫質偏低" : defectNames)
        }

        return OutputQCReport(
            passed: passed,
            score: score,
            grade: grade,
            sampleStartSeconds: sampleStartSeconds,
            sampleDurationSeconds: sampleDurationSeconds,
            sourceSharpness: sourceSharpness,
            outputSharpness: outputSharpness,
            celLineCrispness: effectiveCelCrisp,
            outputNoise: outputNoise,
            outputBlockiness: outputBlockiness,
            outputBanding: outputBanding,
            colorShiftDelta: colorShiftDelta,
            temporalSmoothnessScore: temporalSmoothnessScore,
            detectedDefects: defects,
            remediationApplied: [],
            attemptIndex: attemptIndex,
            sampleOutputPath: sampleOutputPath,
            summary: summary
        )
    }

    /// Automatic parameter remediation when Output QC detects poor quality.
    public func remediate(
        config: ProcessingConfig,
        basedOn report: OutputQCReport,
        contentType: ContentType = .anime2D
    ) -> (updatedConfig: ProcessingConfig, changes: [String]) {
        var next = config
        var changes: [String] = []

        for defect in report.detectedDefects {
            switch defect {
            case .overSmoothed, .lowDetailGain:
                // 1. Escalate sharpening ONLY for 2D anime/illustration (never apply cel ink sharpening to live-action TV dramas!)
                if contentType == .anime2D || contentType == .illustration {
                    if next.sharpnessMode == .natural || next.sharpnessMode == .animeLineCrisp {
                        next.sharpnessMode = .celLineRestore
                        changes.append("啟用「賽璐珞黑線重塑 (窄核 CAS + 線稿收緊 + 去色帶)」精準消除 480p 線條發虛與白邊")
                    } else if next.sharpnessMode == .celLineRestore {
                        next.sharpnessMode = .strongRestore
                        changes.append("提升至強力去模糊修復 (高強度 CAS + 輪廓收緊) 徹底消除發虛")
                    }
                }

                // 2. Escalate through Multi-Model Cel-Anime Stacking ladder (non-blocking, auto-applied!)
                let canStack = next.outputQC.allowModelStacking
                let hasWaifu = EngineManager.shared.status(for: .waifu2x).isInstalled
                let hasESRGAN = EngineManager.shared.status(for: .realesrgan).isInstalled
                let hasCugan = EngineManager.shared.status(for: .realcugan).isInstalled
                let hasSLV = EngineManager.shared.status(for: .snowLeopardVision).isInstalled
                let hasReCaVSR = EngineManager.shared.status(for: .recaVSR).isInstalled
                let hasSeedVR2 = EngineManager.shared.status(for: .seedvr2).isInstalled

                if canStack && contentType == .anime2D && next.scaleFactor >= 3 {
                    if next.modelStack == .none {
                        next.outputQC.adaptiveSegmentModelRouting = true
                        next.modelStack = hasReCaVSR ? .crossSeriesAutoMix : .celAnimeAdaptiveHybrid
                        if hasESRGAN {
                            next.upscaleEngine = .realESRGAN
                            next.realESRGANModel = .x4plusAnime
                        } else if hasSLV {
                            next.upscaleEngine = .snowLeopardVision
                            next.slv.model = .animeJaNaiSPAN4x
                        }
                        next.nvidiaVFX.preFilterEnabled = true
                        next.nvidiaVFX.artifactReductionLevel = 0
                        next.nvidiaVFX.denoiseStrength = 0.22
                        changes.append("啟用「\(next.modelStack.shortLabel)」：依每段畫面銳度/噪點跨系列自動調度單模或雙/三模疊加")
                        break
                    } else if next.modelStack == .celAnimeAdaptiveHybrid || next.modelStack == .crossSeriesAutoMix || next.modelStack == .waifuDenoiseThenESRGANAnime {
                        if hasReCaVSR && hasESRGAN {
                            next.upscaleEngine = .recaVSR
                            next.modelStack = .recaVSRThenESRGANAnime
                            next.sharpnessMode = .celLineRestore
                            next.nvidiaVFX.preFilterEnabled = true
                            next.nvidiaVFX.artifactReductionLevel = 1
                            changes.append("升級跨系列擴散賽璐珞鏈 [NVIDIA VFX 去塊 → ReCaVSR 流式擴散 2x → Real-ESRGAN x4plus-anime 4x 超採樣收緊黑線]")
                            break
                        } else if hasCugan && hasESRGAN {
                            next.upscaleEngine = .realESRGAN
                            next.realESRGANModel = .x4plusAnime
                            next.modelStack = .celAnimeTripleRestore
                            next.sharpnessMode = .celLineRestore
                            next.nvidiaVFX.preFilterEnabled = true
                            next.nvidiaVFX.artifactReductionLevel = 1
                            next.nvidiaVFX.denoiseStrength = 0.28
                            changes.append("升級「賽璐珞三階重塑」[NVIDIA VFX 去塊 → Real-CUGAN Pro 2x 淨化 → Real-ESRGAN x4plus-anime 4x → 超採樣收緊黑線]")
                            break
                        } else if hasReCaVSR && hasSLV {
                            next.upscaleEngine = .recaVSR
                            next.modelStack = .recaVSRThenSLVSpan
                            changes.append("升級跨系列雙劍合璧 [ReCaVSR FlashDecoder 2x → SLV AnimeJaNai SPAN 2x]")
                            break
                        } else if hasSLV {
                            next.upscaleEngine = .snowLeopardVision
                            next.slv.model = .animeJaNaiSPAN4x
                            next.modelStack = .vfxArtifactReductionThenSLV
                            changes.append("升級雙模疊加 [NVIDIA VFX 去塊 → SLV AnimeJaNai V3 SPAN 4x] 重塑老番賽璐珞黑線")
                            break
                        } else if hasWaifu && hasESRGAN && next.modelStack != .waifuDenoiseThenESRGANAnime {
                            next.upscaleEngine = .realESRGAN
                            next.realESRGANModel = .x4plusAnime
                            next.modelStack = .waifuDenoiseThenESRGANAnime
                            changes.append("啟用雙模型疊加 [Waifu2x CUnet 1x 預去塊 → Real-ESRGAN x4plus-anime 4x]")
                            break
                        }
                    } else if (next.modelStack == .celAnimeTripleRestore || next.modelStack == .recaVSRThenESRGANAnime) && hasSLV {
                        next.upscaleEngine = hasReCaVSR ? .recaVSR : .snowLeopardVision
                        next.slv.model = .animeJaNaiSPAN4x
                        next.modelStack = hasReCaVSR ? .recaVSRThenSLVSpan : .vfxArtifactReductionThenSLV
                        next.sharpnessMode = .strongRestore
                        changes.append("切換至跨系列終極組合 [\(next.modelStack.shortLabel)] + 強力線條收緊")
                        break
                    }
                } else if canStack && contentType == .liveAction && next.modelStack == .none {
                    if hasReCaVSR && hasSLV {
                        next.upscaleEngine = .recaVSR
                        next.slv.model = .realPLKSR4x
                        next.modelStack = .recaVSRThenSLVSpan
                        changes.append("啟用跨系列實拍擴散疊加 [ReCaVSR 流式擴散 → SLV RealPLKSR 銳利材質重建]")
                        break
                    } else if hasWaifu && hasSeedVR2 {
                        next.upscaleEngine = .seedVR2
                        next.modelStack = .waifuDenoiseThenSeedVR2
                        changes.append("啟用雙模型擴散疊加 [Waifu2x CUnet 1x 預降噪 → SeedVR2 擴散紋理重建]")
                        break
                    }
                }

                switch next.upscaleEngine {
                case .realCUGAN:
                    if next.scaleFactor >= 4 && contentType == .anime2D && hasESRGAN {
                        next.upscaleEngine = .realESRGAN
                        next.realESRGANModel = .x4plusAnime
                        changes.append("4x 超分仍發虛：切換至 Real-ESRGAN x4plus-anime 原生 4x 強重建黑線與細節")
                    } else {
                        if next.realCUGANDenoise == .denoise3x {
                            next.realCUGANDenoise = .denoise1x
                            changes.append("降低 Real-CUGAN 降噪強度 (3x → 1x) 以恢復細節與線條銳度")
                        } else if next.realCUGANDenoise == .denoise2x || next.realCUGANDenoise == .denoise1x {
                            next.realCUGANDenoise = .conservative
                            changes.append("切換 Real-CUGAN 至保守版 (conservative) 避免線條塗抹")
                        }
                        if next.realCUGANModel != .modelsPro && next.scaleFactor <= 3 {
                            next.realCUGANModel = .modelsPro
                            changes.append("升級 Real-CUGAN 至 Pro 銳化權重 (models-pro)")
                        }
                        if canStack && next.scaleFactor == 4 {
                            next.realCUGANCascade4x = true
                            next.modelStack = .cuganProCascade
                            changes.append("啟用 Real-CUGAN Pro 雙階級聯 (2x→2x 無降噪) 取代模糊的單次 SE 4x")
                        }
                    }
                case .waifu2x:
                    if next.waifu2xNoise > 1 {
                        next.waifu2xNoise = max(0, next.waifu2xNoise - 1)
                        changes.append("降低 Waifu2x 降噪等級至 \(next.waifu2xNoise) 提升清晰度")
                    } else {
                        next.upscaleEngine = .realESRGAN
                        next.realESRGANModel = .x4plusAnime
                        changes.append("切換超分引擎 Waifu2x → Real-ESRGAN x4plus-anime 強化線條銳利度")
                    }
                case .realESRGAN:
                    if next.realESRGANModel == .animeVideoV3 {
                        next.realESRGANModel = contentType == .anime2D ? .x4plusAnime : .x4plus
                        changes.append("升級 Real-ESRGAN 模型至 \(next.realESRGANModel.rawValue) 提升細節重建")
                    } else if contentType == .liveAction && hasSeedVR2 {
                        next.upscaleEngine = .seedVR2
                        changes.append("切換至 SeedVR2 擴散修復模型以重建真實紋理")
                    }
                case .seedVR2:
                    next.seedVR2.colorCorrection = .wavelet
                    changes.append("調整 SeedVR2 色彩校正為 Wavelet 以保留高頻細節")
                case .snowLeopardVision:
                    next.slv.model = contentType == .anime2D ? .animeJaNaiSPAN4x : .realPLKSR4x
                    changes.append("升級 SLV 模型至 \(next.slv.model.rawValue) 強化線條與材質銳度")
                case .recaVSR:
                    next.recaVSR.decoderMode = .stockVAE
                    next.recaVSR.cacheBudget = .highConsistency
                    next.recaVSR.recycledLatents = true
                    changes.append("升級 ReCaVSR 解碼器為原版 Wan2.2 VAE 並開啟長時序錨點緩存路由強化細節")
                case .relayVSR:
                    next.relayVSR.relayStride = max(8, next.relayVSR.relayStride - 5)
                    next.relayVSR.colorFix = true
                    changes.append("縮短 RelayVSR 稀疏關鍵幀接力步距至每 \(next.relayVSR.relayStride) 幀生成錨點，強化細節銳度")
                case .ltx:
                    next.ltx.inferenceSteps = min(20, next.ltx.inferenceSteps + 4)
                    next.ltx.denoiseStrength = min(0.55, next.ltx.denoiseStrength + 0.08)
                    changes.append("提升 LTX 推論步數至 \(next.ltx.inferenceSteps) 步並微調重繪幅度 (\(String(format: "%.2f", next.ltx.denoiseStrength))) 強化微細節")
                case .flashVSR:
                    next.flashVSR.preset = .base
                    next.flashVSR.temporalCompression = 2
                    changes.append("升級 FlashVSR+ 至 Base 權重並提高時序解析 (compression=2)")
                case .nvidiaVFX:
                    next.nvidiaVFX.strength = min(0.95, next.nvidiaVFX.strength + 0.15)
                    changes.append("提高 NVIDIA VFX 銳化強度至 \(String(format: "%.2f", next.nvidiaVFX.strength))")
                case .pytorchMPS, .none:
                    break
                }

            case .residualBlockiness, .amplifiedNoise:
                // Immediately stop over-sharpening from amplifying detail-region noise, and activate pre-upscale VFX denoise/deblock!
                if defect == .amplifiedNoise && (next.sharpnessMode == .strongRestore || next.sharpnessMode == .celLineRestore || next.sharpnessMode == .animeLineCrisp) {
                    next.sharpnessMode = .natural
                    changes.append("關閉激進後段銳化以避免進一步放大細節噪點與蚊噪")
                }
                if !next.nvidiaVFX.preFilterEnabled || next.nvidiaVFX.denoiseStrength < 0.36 {
                    next.nvidiaVFX.preFilterEnabled = true
                    next.nvidiaVFX.artifactReductionLevel = 1
                    next.nvidiaVFX.denoiseStrength = min(0.65, max(0.36, next.nvidiaVFX.denoiseStrength + 0.14))
                    changes.append(String(format: "開啟前置 NVIDIA VFX 強力去塊與時空降噪 (denoise=%.2f) 清除細節噪點", next.nvidiaVFX.denoiseStrength))
                }
                switch next.upscaleEngine {
                case .realCUGAN:
                    if next.realCUGANDenoise != .denoise3x {
                        next.realCUGANDenoise = .denoise3x
                        changes.append("強化 Real-CUGAN 至強力降噪 (denoise3x) 徹底清除壓縮塊與噪點")
                    } else if EngineManager.shared.status(for: .waifu2x).isInstalled {
                        next.upscaleEngine = .waifu2x
                        next.waifu2xModel = .cunet
                        next.waifu2xNoise = 3
                        changes.append("切換至 Waifu2x CUnet (降噪 3) 強力壓制殘留噪點與塊效應")
                    }
                    next.realCUGANSyncGap = 3
                case .waifu2x:
                    next.waifu2xNoise = min(3, max(2, next.waifu2xNoise + 1))
                    next.waifu2xModel = .cunet
                    changes.append("提高 Waifu2x CUnet 降噪等級至 \(next.waifu2xNoise)")
                case .realESRGAN:
                    if contentType == .anime2D {
                        next.upscaleEngine = .realCUGAN
                        next.realCUGANModel = .modelsSE
                        next.realCUGANDenoise = .denoise3x
                        changes.append("動漫殘留壓縮塊，改用 Real-CUGAN SE denoise3x")
                    } else if EngineManager.shared.status(for: .seedvr2).isInstalled {
                        next.upscaleEngine = .seedVR2
                        changes.append("實拍噪點/塊效應偏重，升級至 SeedVR2 一步擴散修復")
                    }
                case .seedVR2:
                    next.seedVR2.vaeTiling = true
                    next.seedVR2.colorCorrection = .lab
                    changes.append("啟用 SeedVR2 LAB 色彩平滑與 VAE Tiling")
                case .snowLeopardVision, .recaVSR, .relayVSR, .ltx, .flashVSR, .nvidiaVFX:
                    next.nvidiaVFX.preFilterEnabled = true
                    next.nvidiaVFX.artifactReductionLevel = 1
                    next.nvidiaVFX.denoiseStrength = max(0.4, next.nvidiaVFX.denoiseStrength)
                    changes.append("開啟 NVIDIA VFX 前置去塊 (ArtifactReduction Mode 1) 與時空降噪消除殘留壓縮塊")
                case .pytorchMPS, .none:
                    break
                }

            case .colorShift:
                if next.upscaleEngine == .realCUGAN && next.realCUGANSyncGap < 3 {
                    next.realCUGANSyncGap = 3
                    changes.append("開啟 Real-CUGAN Sync-Gap=3 消除分塊色差")
                } else if next.upscaleEngine == .seedVR2 {
                    next.seedVR2.colorCorrection = .lab
                    changes.append("切換 SeedVR2 色彩對齊為 LAB 修正偏色")
                }

            case .bandingDetected:
                next.encoder.tenBitEnabled = true
                next.encoder.quality = min(90, max(80, next.encoder.quality + 8))
                if next.encoder.videoEncoder == .h264VideoToolbox {
                    next.encoder.videoEncoder = .hevcVideoToolbox
                }
                changes.append("啟用 10-bit HEVC 並提高編碼畫質係數至 \(next.encoder.quality) 消除色彩斷層")

            case .temporalGhosting:
                next.svfi.sceneDetectionEnabled = true
                next.svfi.sceneThreshold = max(0.12, next.svfi.sceneThreshold - 0.05)
                if !next.svfi.dedupEnabled && contentType == .anime2D {
                    next.svfi.dedupEnabled = true
                    changes.append("啟用 SVFI 動漫去重並收緊轉場閾值至 \(String(format: "%.2f", next.svfi.sceneThreshold)) 消除補幀鬼影")
                } else {
                    changes.append("收緊 SVFI 轉場靈敏度至 \(String(format: "%.2f", next.svfi.sceneThreshold)) 強化切鏡保護")
                }
                if next.interpolationMultiplier > 2 {
                    next.interpolationMultiplier = 2
                    changes.append("將 RIFE 補幀倍率收斂至 2x 以提升動態穩定性")
                }
            }
        }

        // General encoder boost if overall score is still low without specific defect triggers
        if changes.isEmpty {
            next.encoder.quality = min(88, next.encoder.quality + 6)
            next.encoder.tenBitEnabled = true
            changes.append("提高輸出編碼畫質係數至 \(next.encoder.quality) 與 10-bit 精度重試")
        }

        return (next, changes)
    }

    /// Evaluates temporal continuity across a consecutive frame burst (0..100, higher = smoother with fewer ghosting spikes).
    private func computeTemporalSmoothness(signatures: [FrameThumbnailBuffer]) -> Double {
        guard signatures.count >= 4 else { return 85.0 }
        var diffs: [Double] = []
        for i in 1..<signatures.count {
            let cut = FrameMetricsEngine.sceneCutScore(signatures[i - 1], signatures[i])
            if cut < 0.25 {
                diffs.append(FrameMetricsEngine.normalizedPixelDiff(signatures[i - 1], signatures[i]))
            }
        }
        guard diffs.count >= 3 else { return 85.0 }
        // Measure second-order temporal jitter (|d[i] - d[i-1]|): ghosting/stuttering creates sawtooth spikes!
        var jitterSum = 0.0
        for i in 1..<diffs.count {
            jitterSum += abs(diffs[i] - diffs[i - 1])
        }
        let avgJitter = jitterSum / Double(diffs.count - 1)
        return min(100.0, max(20.0, 96.0 - avgJitter * 1400.0))
    }

    private func avg(_ values: [Double], fallback: Double) -> Double {
        guard !values.isEmpty else { return fallback }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Tail-weighted worst-case average (for noise/blockiness/banding/colorShift): 60% top-2 worst + 40% overall mean.
    private func worst2Weighted(_ values: [Double], fallback: Double) -> Double {
        guard !values.isEmpty else { return fallback }
        let mean = values.reduce(0, +) / Double(values.count)
        let top = values.sorted(by: >).prefix(min(2, values.count))
        let topMean = top.reduce(0, +) / Double(top.count)
        return topMean * 0.60 + mean * 0.40
    }

    /// Optional FFmpeg `libvmaf` / `ssim` / `psnr` cross-verification hook for QC samples (on-demand so default QC stays fast).
    public func measureOptionalVMAF(
        sourceSampleURL: URL,
        outputSampleURL: URL,
        maxSeconds: Double = 15.0
    ) async -> VisualCompareStreamEyeEngine.VMAFComparisonReport? {
        let engine = VisualCompareStreamEyeEngine(ffprobe: ffprobe)
        return await engine.measureVMAFAndSSIM(
            distortedURL: outputSampleURL,
            referenceURL: sourceSampleURL,
            startSeconds: 0.0,
            maxSeconds: maxSeconds
        )
    }

    /// Tail-weighted lowest-case average (for sharpness/crispness): 40% lowest-2 + 60% overall mean.
    private func lowest2Weighted(_ values: [Double], fallback: Double) -> Double {
        guard !values.isEmpty else { return fallback }
        let mean = values.reduce(0, +) / Double(values.count)
        let bottom = values.sorted(by: <).prefix(min(2, values.count))
        let bottomMean = bottom.reduce(0, +) / Double(bottom.count)
        return bottomMean * 0.40 + mean * 0.60
    }
}
