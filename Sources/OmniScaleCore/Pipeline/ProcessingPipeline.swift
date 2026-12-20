import Foundation

public struct PipelineProgress: Sendable {
    public let progress: Double        // 0.0 ... 1.0
    public let stage: String
    public let fps: Double
    public let etaSeconds: Double?
}

public enum PipelineError: LocalizedError {
    case ffmpegMissing
    case unsupportedInput(String)
    case noFramesDecoded
    case outputNotCreated
    case customModelMissing

    public var errorDescription: String? {
        switch self {
        case .ffmpegMissing: return "缺少 FFmpeg，請先執行 brew install ffmpeg"
        case .unsupportedInput(let msg): return "不支援的輸入格式：\(msg)"
        case .noFramesDecoded: return "無法從來源影片解碼任何影格"
        case .outputNotCreated: return "處理完成但未產生輸出檔案"
        case .customModelMissing: return "請先在設定中選擇有效的 .pth 權重檔路徑"
        }
    }
}

public final class ProcessingPipeline: @unchecked Sendable {
    private let ffprobe: FFprobeService
    private let engineManager: EngineManager
    private let svfiProcessor: SVFIFrameProcessor
    private let qualityInspector: OutputQualityInspector
    private let audioInspector: AudioQualityInspector
    private let hdrEngine: SDR2HDREngine
    private let dvEncoder: DolbyVisionEncoder
    private let fxSoundEngine: FxSoundDSPEngine
    private let mkvMuxer: MKVToolNixMuxer

    public init(
        ffprobe: FFprobeService = FFprobeService(),
        engineManager: EngineManager = .shared
    ) {
        self.ffprobe = ffprobe
        self.engineManager = engineManager
        self.svfiProcessor = SVFIFrameProcessor(engineManager: engineManager)
        self.qualityInspector = OutputQualityInspector(ffprobe: ffprobe)
        self.audioInspector = AudioQualityInspector(ffprobe: ffprobe)
        self.hdrEngine = SDR2HDREngine()
        self.dvEncoder = DolbyVisionEncoder(ffprobe: ffprobe, engineManager: engineManager)
        self.fxSoundEngine = FxSoundDSPEngine()
        self.mkvMuxer = MKVToolNixMuxer()
    }

    public func process(
        inputURL: URL,
        config: ProcessingConfig,
        metadata knownMetadata: MediaMetadata? = nil,
        contentType: ContentType = .anime2D,
        analysisReport: QualityAnalysisReport? = nil,
        inputAudioReport: AudioQualityReport? = nil,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onQCReport: (@Sendable (OutputQCReport) -> Void)? = nil,
        onAudioOutputQC: (@Sendable (AudioQualityReport) -> Void)? = nil,
        onNotice: (@Sendable (String) -> Void)? = nil,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        let mediaType = MediaType.detect(from: inputURL)
        let metadata: MediaMetadata
        if let m = knownMetadata {
            metadata = m
        } else {
            metadata = try await ffprobe.probeMetadata(for: inputURL)
        }

        let outputURL = buildOutputURL(for: inputURL, mediaType: mediaType, config: config)
        onLog("開始處理：\(inputURL.lastPathComponent) → \(outputURL.lastPathComponent)")

        let finalURL: URL
        switch mediaType {
        case .image:
            finalURL = try await processStaticImage(
                inputURL: inputURL,
                outputURL: outputURL,
                config: config,
                onProgress: onProgress,
                onLog: onLog
            )
        case .animatedImage:
            finalURL = try await processAnimatedImage(
                inputURL: inputURL,
                outputURL: outputURL,
                metadata: metadata,
                config: config,
                onProgress: onProgress,
                onLog: onLog
            )
        case .video:
            let wantsDV81 = config.hdr.hdrToDolbyVision.enabled
            let wantsFaceRestore = config.faceRestoration.isEnabled
            let wantsExtraAudioEnh = config.audioSR.enabled || config.fxSound.enabled
            // Fast standalone Output Handoff (1x pre-clean/deblock/deinterlace -> ProRes 422 HQ / HEVC10 master for Topaz Video AI)
            if config.topazHandoff.direction == .outputHandoff
                && config.upscaleEngine == .none
                && config.interpolationEngine == .none
                && !wantsFaceRestore
                && !wantsExtraAudioEnh
                && !config.hdr.enabled
                && !wantsDV81 {
                finalURL = try await processVideoDirectTopazMaster(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    metadata: metadata,
                    config: config,
                    onProgress: onProgress,
                    onLog: onLog
                )
            } else if wantsDV81
                && !config.hdr.enabled
                && config.upscaleEngine == .none
                && config.interpolationEngine == .none
                && !wantsFaceRestore
                && !wantsExtraAudioEnh {
                // Fast standalone LOSSLESS HDR10 -> Dolby Vision Profile 8.1 (+ optional concurrent 2TO5.1/7.1)
                finalURL = try await processVideoDirectHDRToDolbyVision(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    metadata: metadata,
                    config: config,
                    onProgress: onProgress,
                    onLog: onLog
                )
            } else if config.hdr.enabled
                && config.upscaleEngine == .none
                && config.interpolationEngine == .none
                && !wantsFaceRestore
                && !wantsExtraAudioEnh {
                // Fast standalone SDR -> HDR10 (and optional chained -> Dolby Vision 8.1!)
                if wantsDV81 {
                    onLog("🌈 [雙階串聯啟用] Step 1：SDR → HDR10 (10-bit HEVC PQ/BT.2020) → Step 2：自動接續無損注入 Dolby Vision Profile 8.1 動態 L1 RPU！")
                }
                let hdrOut = try await processVideoDirectHDR10(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    metadata: metadata,
                    config: config,
                    onProgress: { p in
                        let scaled = wantsDV81 ? p.progress * 0.72 : p.progress
                        onProgress(PipelineProgress(progress: scaled, stage: wantsDV81 ? "Step 1/2 · \(p.stage)" : p.stage, fps: p.fps, etaSeconds: p.etaSeconds))
                    },
                    onLog: onLog
                )
                if wantsDV81 {
                    finalURL = try await wrapHDR10OutputInDolbyVision81(
                        hdr10FileURL: hdrOut,
                        originalMetadata: metadata,
                        config: config,
                        onProgress: { dvP, stage in
                            onProgress(PipelineProgress(progress: 0.72 + dvP * 0.28, stage: "Step 2/2 · \(stage)", fps: 0, etaSeconds: nil))
                        },
                        onNotice: onNotice,
                        onLog: onLog
                    )
                } else {
                    finalURL = hdrOut
                }
            } else {
                if config.hdr.enabled && wantsDV81 {
                    onLog("🌈 [雙階串聯啟用] Step 1：AI 畫質處理 + SDR → HDR10 (10-bit HEVC PQ) → Step 2：自動接續無損注入 Dolby Vision Profile 8.1 動態 L1 RPU！")
                }
                let rendered = try await processVideoWithOutputQC(
                    inputURL: inputURL,
                    outputURL: outputURL,
                    metadata: metadata,
                    config: config,
                    contentType: contentType,
                    onProgress: { p in
                        let scaled = wantsDV81 ? p.progress * 0.90 : p.progress
                        onProgress(PipelineProgress(progress: scaled, stage: p.stage, fps: p.fps, etaSeconds: p.etaSeconds))
                    },
                    onQCReport: onQCReport,
                    onNotice: onNotice,
                    onLog: onLog
                )
                if wantsDV81 {
                    finalURL = try await wrapHDR10OutputInDolbyVision81(
                        hdr10FileURL: rendered,
                        originalMetadata: metadata,
                        config: config,
                        onProgress: { dvP, stage in
                            onProgress(PipelineProgress(progress: 0.90 + dvP * 0.10, stage: "Step 2/2 · \(stage)", fps: 0, etaSeconds: nil))
                        },
                        onNotice: onNotice,
                        onLog: onLog
                    )
                } else {
                    finalURL = rendered
                }
            }
        case .audio:
            finalURL = try await processAudioSurround(
                inputURL: inputURL,
                outputURL: outputURL,
                config: config,
                onProgress: onProgress,
                onLog: onLog
            )
        }

        // Auto-export Topaz Video AI tuning guide sidecar (.txt) next to output when Topaz Handoff Mode is active
        if config.topazHandoff.isEnabled && config.topazHandoff.writeTuningGuideSidecar, let report = analysisReport {
            let advice = TopazAdvisorEngine().advise(
                for: report,
                direction: config.topazHandoff.direction,
                config: config,
                inputFileName: inputURL.deletingPathExtension().lastPathComponent
            )
            let guideURL = finalURL.deletingPathExtension().appendingPathExtension("Topaz調校建議.txt")
            if let _ = try? advice.copyableSummary.write(to: guideURL, atomically: true, encoding: .utf8) {
                onLog("📝 已生成 Topaz Video AI 調校參數建議檔：\(guideURL.lastPathComponent)")
            }
        }

        // Post-Output Audio Quality Inspection & Scoring (applies after output for audio & video with audio!)
        if (mediaType == .audio || (mediaType == .video && metadata.audioStreamCount > 0)) {
            onLog("🎧 正在執行輸出後音訊質量檢測與評分 (LUFS / True Peak / 動態範圍 / 環繞聲道活躍度)...")
            let baseInputAudio: AudioQualityReport?
            if let existing = inputAudioReport {
                baseInputAudio = existing
            } else {
                baseInputAudio = await audioInspector.inspectInputAudio(url: inputURL, metadata: metadata)
            }
            if let audioQC = await audioInspector.inspectOutputAudio(
                outputURL: finalURL,
                inputReport: baseInputAudio,
                config: config
            ) {
                onLog(audioQC.summary)
                onAudioOutputQC?(audioQC)
            }
        }

        return finalURL
    }

    // MARK: - Video Output Quality Inspection (15-60s Auto Sample + Auto Reprocess)

    private func processVideoWithOutputQC(
        inputURL: URL,
        outputURL: URL,
        metadata: MediaMetadata,
        config: ProcessingConfig,
        contentType: ContentType,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onQCReport: (@Sendable (OutputQCReport) -> Void)?,
        onNotice: (@Sendable (String) -> Void)?,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        let qc = config.outputQC
        let maxAttempts = qc.autoReprocessIfPoor ? (1 + qc.maxAutoRetries) : 1

        switch qc.mode {
        case .disabled:
            return try await processVideoChunked(
                inputURL: inputURL,
                outputURL: outputURL,
                metadata: metadata,
                config: config,
                onProgress: onProgress,
                onLog: onLog
            )

        case .preflightSample, .sampleOnly:
            let qcDir = createWorkDir(prefix: "qc")
            defer { try? FileManager.default.removeItem(at: qcDir) }

            let sampleExt = inputURL.pathExtension.isEmpty ? "mp4" : inputURL.pathExtension
            let sampleSourceURL = qcDir.appendingPathComponent("sample_src.\(sampleExt)")

            onProgress(PipelineProgress(
                progress: 0.02,
                stage: "🔍 輸出質檢：自動截取全片 \(qc.sampleDurationSeconds) 秒代表片段...",
                fps: 0,
                etaSeconds: nil
            ))

            let (startSec, actualDur) = try await qualityInspector.extractRepresentativeSample(
                from: inputURL,
                metadata: metadata,
                requestedDuration: qc.sampleDurationSeconds,
                destinationURL: sampleSourceURL,
                onLog: onLog
            )
            let sampleMeta = try await ffprobe.probeMetadata(for: sampleSourceURL)
            let qcStartTime = Date()
            // Extract & cache source baseline metrics ONCE in parallel (reused across all QC retry rounds -> 2x-4x faster!)
            let cachedSourceBaseline = await qualityInspector.extractSourceBaseline(
                sourceSampleURL: sampleSourceURL,
                sampleDurationSeconds: actualDur
            )

            var currentConfig = config
            var bestConfig = config
            var bestReport: OutputQCReport? = nil
            var bestSampleOutURL: URL? = nil
            var cumulativeRemediation: [String] = []
            var previousAttemptScore: Double? = nil
            var triedSignatures: Set<String> = []

            func configSignature(_ c: ProcessingConfig) -> String {
                "\(c.upscaleEngine.rawValue)|\(c.scaleFactor)|\(c.modelStack.rawValue)|\(c.sharpnessMode.rawValue)|\(c.realCUGANModel.rawValue)|\(c.realCUGANDenoise.rawValue)|\(c.realESRGANModel.rawValue)|\(c.nvidiaVFX.preFilterEnabled)|\(c.faceRestoration.engine.rawValue)"
            }

            let useStagedQualityFirst = qc.mode == .preflightSample
                && qc.stagedQualityFirstBeforeFPS
                && config.interpolationEngine != .none
            if useStagedQualityFirst {
                let stage1Label = (config.modelStack != .none || qc.allowModelStacking)
                    ? "畫質超分與多模疊加"
                    : "單模型超分（\(config.upscaleEngine.rawValue)）"
                onLog("🚀 [分步管線啟用] Step 1：先純跑\(stage1Label)直至 QC 達標（暫停 RIFE 提速 2.5–3x）→ Step 2：畫質 OK 後再補 FPS 並驗證流暢度！")
            }

            for attempt in 1...maxAttempts {
                try Task.checkCancellation()
                triedSignatures.insert(configSignature(currentConfig))
                onLog("🧪 [Step 1 畫質質檢 第 \(attempt)/\(maxAttempts) 輪] 試跑 \(Int(actualDur.rounded())) 秒樣本（\(currentConfig.upscaleEngine.rawValue) \(currentConfig.scaleFactor)x · \(currentConfig.modelStack.shortLabel)）...")

                // Visual QC sample runs without audio surround upmix or PQ HDR curve (keeps SDR-vs-SDR colorShift comparison accurate!);
                // in staged mode also skips RIFE until visual QC passes!
                var sampleRunConfig = currentConfig
                if qc.mode == .preflightSample {
                    sampleRunConfig.surround.enabled = false
                    sampleRunConfig.hdr.enabled = false
                }
                if useStagedQualityFirst {
                    sampleRunConfig.interpolationEngine = .none
                }
                let outExt = (sampleRunConfig.encoder.outputContainer == .mkv) ? "mkv" : "mp4"
                let sampleOutURL = qcDir.appendingPathComponent("sample_out_\(attempt).\(outExt)")

                _ = try await processVideoChunked(
                    inputURL: sampleSourceURL,
                    outputURL: sampleOutURL,
                    metadata: sampleMeta,
                    config: sampleRunConfig,
                    onProgress: { p in
                        let scaled = qc.mode == .sampleOnly
                            ? (0.05 + p.progress * 0.90)
                            : (0.03 + p.progress * 0.12)
                        onProgress(PipelineProgress(
                            progress: scaled,
                            stage: "🧪 Step 1 畫質質檢 (\(attempt)/\(maxAttempts)) · \(p.stage)",
                            fps: p.fps,
                            etaSeconds: p.etaSeconds
                        ))
                    },
                    onLog: onLog
                )

                onProgress(PipelineProgress(
                    progress: qc.mode == .sampleOnly ? 0.96 : 0.16,
                    stage: "📊 並行分析樣本輸出畫質（清晰度 / 塊效應 / 噪點 / 色差）...",
                    fps: 0,
                    etaSeconds: nil
                ))

                var report = try await qualityInspector.inspect(
                    sourceSampleURL: sampleSourceURL,
                    outputSampleURL: sampleOutURL,
                    sampleStartSeconds: startSec,
                    sampleDurationSeconds: actualDur,
                    config: sampleRunConfig,
                    contentType: contentType,
                    attemptIndex: attempt,
                    cachedSourceBaseline: cachedSourceBaseline
                )
                report = OutputQCReport(
                    passed: report.passed,
                    score: report.score,
                    grade: report.grade,
                    sampleStartSeconds: report.sampleStartSeconds,
                    sampleDurationSeconds: report.sampleDurationSeconds,
                    sourceSharpness: report.sourceSharpness,
                    outputSharpness: report.outputSharpness,
                    celLineCrispness: report.celLineCrispness,
                    outputNoise: report.outputNoise,
                    outputBlockiness: report.outputBlockiness,
                    outputBanding: report.outputBanding,
                    colorShiftDelta: report.colorShiftDelta,
                    temporalSmoothnessScore: report.temporalSmoothnessScore,
                    detectedDefects: report.detectedDefects,
                    remediationApplied: cumulativeRemediation,
                    attemptIndex: attempt,
                    sampleOutputPath: nil,
                    vmafScore: report.vmafScore,
                    ssimScore: report.ssimScore,
                    summary: report.summary
                )

                onLog(report.summary)
                onQCReport?(report)

                if bestReport == nil || report.score > (bestReport?.score ?? -1) {
                    bestReport = report
                    bestConfig = currentConfig
                    bestSampleOutURL = sampleOutURL
                }

                if report.passed {
                    let qcElapsed = Date().timeIntervalSince(qcStartTime)
                    onLog(String(format: "🎯 Step 1 畫質質檢達標（評分 %d/100 · 線稿銳度 %d · 耗時 %.1f 秒）！鎖定最佳畫質方案。", Int(report.score.rounded()), Int(report.celLineCrispness.rounded()), qcElapsed))
                    break
                } else if let prevScore = previousAttemptScore, attempt >= 2, report.score <= prevScore + 1.0 {
                    // Diminishing-returns / regression early-stop: stop wasting GPU time and lock the best-scoring config!
                    let bestScore = Int((bestReport?.score ?? report.score).rounded())
                    onNotice?("🔔 [QC 智能提前收斂] 第 \(attempt) 輪評分未再顯著提升（\(Int(prevScore.rounded())) → \(Int(report.score.rounded()))），自動提前停止重試並鎖定最高分方案（\(bestScore)/100）。")
                    onLog("⚡️ [QC 提前收斂] 偵測到畫質增益趨於飽和，提前結束試檢並採用歷史最高分方案（\(bestScore)/100）。")
                    break
                } else if attempt < maxAttempts {
                    let (remediatedConfig, changes) = qualityInspector.remediate(
                        config: currentConfig,
                        basedOn: report,
                        contentType: contentType
                    )
                    if triedSignatures.contains(configSignature(remediatedConfig)) {
                        let bestScore = Int((bestReport?.score ?? report.score).rounded())
                        onLog("⚡️ [QC 提前收斂] 下一輪調整參數與已測方案相同，自動鎖定最高分方案（\(bestScore)/100）。")
                        break
                    }
                    cumulativeRemediation.append(contentsOf: changes)
                    let upgradedToStack = (currentConfig.modelStack == .none && remediatedConfig.modelStack != .none)
                    let stackReason = upgradedToStack
                        ? "（已依「允許自動升級多模型疊加」由單模型升級為 \(remediatedConfig.modelStack.shortLabel)）"
                        : ""
                    let noticeText = "🔔 [免授權自動優化 · 第 \(attempt + 1) 輪] 畫質未達標（\(Int(report.score.rounded()))/100 · 線稿銳度 \(Int(report.celLineCrispness.rounded()))）\(stackReason)，自動套用：" + changes.joined(separator: "；")
                    onNotice?(noticeText)
                    let retryActionLabel = remediatedConfig.modelStack != .none ? "參數/多模疊加" : "單模型參數"
                    onLog("🔧 偵測輸出畫質不佳，自動調整\(retryActionLabel)重試：\n  • " + changes.joined(separator: "\n  • "))
                    previousAttemptScore = report.score
                    currentConfig = remediatedConfig
                } else {
                    let bestScore = Int((bestReport?.score ?? 0).rounded())
                    onNotice?("🔔 [Step 1 畫質優化完成] 已完成 \(maxAttempts) 輪自動優化，自動鎖定最高分畫質方案（\(bestScore)/100 · \(bestConfig.modelStack.shortLabel)）。")
                    onLog("ℹ️ 已完成全部 \(maxAttempts) 輪畫質質檢優化，自動選用最高分方案（\(bestScore)/100）。")
                }
            }

            // Step 2 (Staged Post-QC FPS Gate): Visual quality is now QC OK -> verify RIFE interpolation on the upscaled sample!
            if useStagedQualityFirst, let visualOKSample = bestSampleOutURL {
                onProgress(PipelineProgress(
                    progress: 0.17,
                    stage: "🎞️ Step 2：畫質已達標，正在對清晰樣本執行 RIFE 補幀與流暢度驗證...",
                    fps: 0,
                    etaSeconds: nil
                ))
                onLog("🎞️ [Step 2 補幀驗證] 畫質已 QC OK，現直接於已超分樣本上驗證 RIFE 補幀（免重跑超分）...")
                let visualMeta = try await ffprobe.probeMetadata(for: visualOKSample)
                var fpsOnlyConfig = bestConfig
                fpsOnlyConfig.upscaleEngine = .none
                fpsOnlyConfig.modelStack = .none
                fpsOnlyConfig.sharpnessMode = .natural
                fpsOnlyConfig.nvidiaVFX.preFilterEnabled = false
                fpsOnlyConfig.surround.enabled = false
                fpsOnlyConfig.outputQC.adaptiveSegmentModelRouting = false
                let fpsOutURL = qcDir.appendingPathComponent("sample_fps_verify.mp4")

                if let _ = try? await processVideoChunked(
                    inputURL: visualOKSample,
                    outputURL: fpsOutURL,
                    metadata: visualMeta,
                    config: fpsOnlyConfig,
                    onProgress: { p in
                        onProgress(PipelineProgress(
                            progress: 0.17 + p.progress * 0.03,
                            stage: "🎞️ Step 2 補幀驗證 · \(p.stage)",
                            fps: p.fps,
                            etaSeconds: p.etaSeconds
                        ))
                    },
                    onLog: onLog
                ) {
                    let smoothness = await qualityInspector.inspectTemporalSmoothnessOnly(
                        videoURL: fpsOutURL,
                        sampleDurationSeconds: actualDur
                    )
                    if smoothness < 66.0 {
                        bestConfig.svfi.sceneDetectionEnabled = true
                        bestConfig.svfi.sceneThreshold = max(0.12, bestConfig.svfi.sceneThreshold - 0.05)
                        bestConfig.svfi.dedupEnabled = true
                        let fpsNotice = String(format: "🔔 [Step 2 補幀自動調參] 偵測補幀流暢度 %.0f/100，已免授權自動收緊轉場閾值至 %.2f 並開啟去重防鬼影。", smoothness, bestConfig.svfi.sceneThreshold)
                        onNotice?(fpsNotice)
                        onLog(fpsNotice)
                    } else {
                        onLog(String(format: "✅ [Step 2 補幀驗證通過] RIFE 補幀流暢度 %.0f/100，無明顯切鏡鬼影，準備渲染全片。", smoothness))
                    }
                }
            }

            if qc.mode == .sampleOnly, let chosenSample = bestSampleOutURL {
                let sampleFinalName = outputURL.deletingPathExtension().lastPathComponent + "_Sample\(Int(actualDur.rounded()))s." + outputURL.pathExtension
                let sampleFinalURL = outputURL.deletingLastPathComponent().appendingPathComponent(sampleFinalName)
                try moveReplacing(from: chosenSample, to: sampleFinalURL)
                try? FileManager.default.removeItem(at: qcDir)
                onLog("🗑️ 已自動刪除 15–60 秒原始剪輯與中間試跑暫存檔")
                if let r = bestReport {
                    let updated = OutputQCReport(
                        passed: r.passed, score: r.score, grade: r.grade,
                        sampleStartSeconds: r.sampleStartSeconds, sampleDurationSeconds: r.sampleDurationSeconds,
                        sourceSharpness: r.sourceSharpness, outputSharpness: r.outputSharpness,
                        celLineCrispness: r.celLineCrispness,
                        outputNoise: r.outputNoise, outputBlockiness: r.outputBlockiness,
                        outputBanding: r.outputBanding, colorShiftDelta: r.colorShiftDelta,
                        temporalSmoothnessScore: r.temporalSmoothnessScore, detectedDefects: r.detectedDefects,
                        remediationApplied: cumulativeRemediation, attemptIndex: r.attemptIndex,
                        sampleOutputPath: sampleFinalURL.path, summary: r.summary
                    )
                    onQCReport?(updated)
                }
                onLog("✅ 質檢樣本已儲存：\(sampleFinalURL.lastPathComponent)")
                onProgress(PipelineProgress(progress: 1.0, stage: "質檢樣本完成", fps: 0, etaSeconds: 0))
                return sampleFinalURL
            }

            // Immediately delete all 15-60s QC sample clips before full-video render begins!
            try? FileManager.default.removeItem(at: qcDir)
            onLog("🗑️ 已自動刪除 15–60 秒質檢剪輯與試跑暫存片段")

            // Now process the FULL video with the verified bestConfig (preserving surround & HDR10 settings!)
            onLog("🎬 開始使用質檢最佳化參數處理全片...")
            var finalFullConfig = bestConfig
            finalFullConfig.surround = config.surround
            finalFullConfig.hdr = config.hdr
            let finalURL = buildOutputURL(for: inputURL, mediaType: .video, config: finalFullConfig)
            return try await processVideoChunked(
                inputURL: inputURL,
                outputURL: finalURL,
                metadata: metadata,
                config: finalFullConfig,
                onProgress: { p in
                    onProgress(PipelineProgress(
                        progress: 0.20 + p.progress * 0.80,
                        stage: "全片渲染 · \(p.stage)",
                        fps: p.fps,
                        etaSeconds: p.etaSeconds
                    ))
                },
                onLog: onLog
            )

        case .postOutputVerify:
            var currentConfig = config
            var lastOutputURL = outputURL
            var cumulativeRemediation: [String] = []

            for attempt in 1...maxAttempts {
                try Task.checkCancellation()
                let attemptOutURL = attempt == 1 ? outputURL : buildOutputURL(for: inputURL, mediaType: .video, config: currentConfig)
                lastOutputURL = try await processVideoChunked(
                    inputURL: inputURL,
                    outputURL: attemptOutURL,
                    metadata: metadata,
                    config: currentConfig,
                    onProgress: onProgress,
                    onLog: onLog
                )

                // Extract matching 15-60s clips from source and output for post-QC comparison
                let qcDir = createWorkDir(prefix: "postqc")
                defer { try? FileManager.default.removeItem(at: qcDir) }
                let srcSample = qcDir.appendingPathComponent("src_sample.mp4")
                let outSample = qcDir.appendingPathComponent("out_sample.\(lastOutputURL.pathExtension)")

                let (startSec, actualDur) = try await qualityInspector.extractRepresentativeSample(
                    from: inputURL,
                    metadata: metadata,
                    requestedDuration: qc.sampleDurationSeconds,
                    destinationURL: srcSample,
                    onLog: onLog
                )
                if let ffmpeg = ffprobe.ffmpegURL {
                    _ = try? await ProcessRunner.run(
                        executableURL: ffmpeg,
                        arguments: [
                            "-y",
                            "-ss", String(format: "%.3f", startSec),
                            "-i", lastOutputURL.path,
                            "-t", String(format: "%.3f", actualDur),
                            "-c", "copy",
                            outSample.path
                        ]
                    )
                }

                let targetOutCheck = FileManager.default.fileExists(atPath: outSample.path) ? outSample : lastOutputURL
                var report = try await qualityInspector.inspect(
                    sourceSampleURL: srcSample,
                    outputSampleURL: targetOutCheck,
                    sampleStartSeconds: startSec,
                    sampleDurationSeconds: actualDur,
                    config: currentConfig,
                    contentType: contentType,
                    attemptIndex: attempt
                )
                report = OutputQCReport(
                    passed: report.passed, score: report.score, grade: report.grade,
                    sampleStartSeconds: report.sampleStartSeconds, sampleDurationSeconds: report.sampleDurationSeconds,
                    sourceSharpness: report.sourceSharpness, outputSharpness: report.outputSharpness,
                    celLineCrispness: report.celLineCrispness,
                    outputNoise: report.outputNoise, outputBlockiness: report.outputBlockiness,
                    outputBanding: report.outputBanding, colorShiftDelta: report.colorShiftDelta,
                    temporalSmoothnessScore: report.temporalSmoothnessScore, detectedDefects: report.detectedDefects,
                    remediationApplied: cumulativeRemediation, attemptIndex: attempt,
                    sampleOutputPath: lastOutputURL.path,
                    vmafScore: report.vmafScore, ssimScore: report.ssimScore,
                    summary: report.summary
                )
                onLog(report.summary)
                onQCReport?(report)
                try? FileManager.default.removeItem(at: qcDir)
                onLog("🗑️ 已自動刪除 15–60 秒成品抽檢暫存片段")

                if report.passed || attempt >= maxAttempts {
                    break
                }
                let (remediated, changes) = qualityInspector.remediate(
                    config: currentConfig,
                    basedOn: report,
                    contentType: contentType
                )
                cumulativeRemediation.append(contentsOf: changes)
                let postNoticeTag = remediated.modelStack != .none ? "自動調參/疊加提示" : "自動單模型調參提示"
                onNotice?("🔔 [\(postNoticeTag) · 第 \(attempt + 1) 輪] 成品抽檢評分 \(Int(report.score.rounded()))/100，已免授權自動套用並重跑：" + changes.joined(separator: "；"))
                onLog("🔧 成品抽檢畫質不佳，自動調整參數重新處理：\n  • " + changes.joined(separator: "\n  • "))
                currentConfig = remediated
            }

            return lastOutputURL
        }
    }

    // MARK: - 1. Static Image Pipeline (Real-CUGAN / Waifu2x / Real-ESRGAN / PyTorch MPS)

    private func processStaticImage(
        inputURL: URL,
        outputURL: URL,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        let start = Date()
        onProgress(PipelineProgress(progress: 0.15, stage: config.upscaleEngine != .none ? "正在執行 AI 超分辨率放大..." : "正在執行 AI 人臉專屬修復...", fps: 0, etaSeconds: nil))

        if config.upscaleEngine == .none && !config.faceRestoration.isEnabled {
            try FileManager.default.copyItem(at: inputURL, to: outputURL)
            onProgress(PipelineProgress(progress: 1.0, stage: "完成", fps: 1, etaSeconds: 0))
            return outputURL
        }

        let workDir = createWorkDir(prefix: "img")
        defer { try? FileManager.default.removeItem(at: workDir) }

        var finalSource = inputURL
        if config.upscaleEngine != .none {
            let tempOutPNG = workDir.appendingPathComponent("upscaled.png")
            try await runUpscaler(
                inputPath: inputURL,
                outputPath: tempOutPNG,
                isDirectory: false,
                config: config,
                onLog: onLog
            )

            // Handle post-resize if Real-ESRGAN x4plus produced 4x while user asked for 2x
            finalSource = try await adjustScaleIfNeeded(
                imageURL: tempOutPNG,
                workDir: workDir,
                originalWidth: nil,
                config: config
            )
        }

        // Optional Post-Upscale / Standalone Face Restoration (CodeFormer / SVFR)
        let stackAlreadyRanFaceRestore = config.upscaleEngine != .none
            && (config.modelStack == .realesrganThenCodeFormer
                || config.modelStack == .seedvr2ThenSVFR
                || config.modelStack == .ltxICLoRAThenCodeFormer)
        if config.faceRestoration.isEnabled && !stackAlreadyRanFaceRestore {
            onProgress(PipelineProgress(progress: 0.68, stage: "正在執行人臉專屬修復 (\(config.faceRestoration.engine.shortLabel))...", fps: 0, etaSeconds: nil))
            let faceOutPNG = workDir.appendingPathComponent("face_restored.png")
            if try await runFaceRestorationIfEnabled(
                inputPath: finalSource,
                outputPath: faceOutPNG,
                isDirectory: false,
                fps: 24.0,
                config: config,
                onLog: onLog
            ) {
                finalSource = faceOutPNG
            }
        }

        onProgress(PipelineProgress(progress: 0.85, stage: "正在封裝輸出圖片...", fps: 0, etaSeconds: nil))
        if let sharpFilter = config.sharpnessMode.ffmpegFilter, let ffmpeg = ffprobe.ffmpegURL {
            let res = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: ["-y", "-i", finalSource.path, "-vf", sharpFilter, outputURL.path]
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-sharpen", code: res.exitCode, stderr: res.stderr)
            }
        } else if outputURL.pathExtension.lowercased() == "png" {
            try moveReplacing(from: finalSource, to: outputURL)
        } else if let ffmpeg = ffprobe.ffmpegURL {
            let res = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: ["-y", "-i", finalSource.path, outputURL.path]
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg", code: res.exitCode, stderr: res.stderr)
            }
        } else {
            try moveReplacing(from: finalSource, to: outputURL)
        }

        let elapsed = max(0.01, Date().timeIntervalSince(start))
        onLog(String(format: "✅ 圖片處理完成，耗時 %.2f 秒", elapsed))
        onProgress(PipelineProgress(progress: 1.0, stage: "完成", fps: 1.0 / elapsed, etaSeconds: 0))
        return outputURL
    }

    // MARK: - 2. Animated GIF / WebP Pipeline

    private func processAnimatedImage(
        inputURL: URL,
        outputURL: URL,
        metadata: MediaMetadata,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let start = Date()
        let workDir = createWorkDir(prefix: "anim")
        defer { try? FileManager.default.removeItem(at: workDir) }

        let rawDir = workDir.appendingPathComponent("01_raw")
        let interpDir = workDir.appendingPathComponent("02_interp")
        let upscaleDir = workDir.appendingPathComponent("03_upscale")
        try FileManager.default.createDirectory(at: rawDir, withIntermediateDirectories: true)

        onProgress(PipelineProgress(progress: 0.10, stage: "正在拆解動圖影格...", fps: 0, etaSeconds: nil))
        let decodeRes = try await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: ["-y", "-i", inputURL.path, "-fps_mode", "passthrough", rawDir.appendingPathComponent("frame_%08d.png").path]
        )
        guard decodeRes.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "ffmpeg", code: decodeRes.exitCode, stderr: decodeRes.stderr)
        }

        var currentDir = rawDir
        var currentFPS = metadata.fps > 0 ? metadata.fps : 12.0

        // Optional RIFE Interpolation
        if config.interpolationEngine != .none {
            onProgress(PipelineProgress(progress: 0.35, stage: "正在執行 RIFE 動圖補幀...", fps: 0, etaSeconds: nil))
            let frames = sortedPNGs(in: currentDir)
            let summary = try await svfiProcessor.interpolateFrames(
                inputFrames: frames,
                outputDir: interpDir,
                config: config,
                onLog: onLog
            )
            currentDir = interpDir
            currentFPS *= Double(max(2, config.interpolationMultiplier))
            onLog("動圖補幀完成：\(summary.inputFrameCount) → \(summary.outputFrameCount) 幀")
        }

        // Optional Super-Resolution
        if config.upscaleEngine != .none {
            onProgress(PipelineProgress(progress: 0.65, stage: "正在執行 \(config.upscaleEngine.rawValue) 動圖超分...", fps: 0, etaSeconds: nil))
            try FileManager.default.createDirectory(at: upscaleDir, withIntermediateDirectories: true)
            try await runUpscaler(
                inputPath: currentDir,
                outputPath: upscaleDir,
                isDirectory: true,
                config: config,
                onLog: onLog
            )
            currentDir = upscaleDir
        }

        // Optional Face Restoration (SVFR / CodeFormer)
        let animStackAlreadyRanFace = config.upscaleEngine != .none
            && (config.modelStack == .realesrganThenCodeFormer
                || config.modelStack == .seedvr2ThenSVFR
                || config.modelStack == .ltxICLoRAThenCodeFormer)
        if config.faceRestoration.isEnabled && !animStackAlreadyRanFace {
            let faceDir = workDir.appendingPathComponent("04_face")
            try FileManager.default.createDirectory(at: faceDir, withIntermediateDirectories: true)
            onProgress(PipelineProgress(progress: 0.78, stage: "正在執行人臉修復 (\(config.faceRestoration.engine.shortLabel))...", fps: 0, etaSeconds: nil))
            if try await runFaceRestorationIfEnabled(
                inputPath: currentDir,
                outputPath: faceDir,
                isDirectory: true,
                fps: currentFPS,
                config: config,
                onLog: onLog
            ) {
                currentDir = faceDir
            }
        }

        // Encode back to GIF (two-pass palettegen/paletteuse) or animated WebP / MP4
        onProgress(PipelineProgress(progress: 0.88, stage: "正在進行高畫質調色盤封裝...", fps: 0, etaSeconds: nil))
        let pattern = currentDir.appendingPathComponent("frame_%08d.png").path
        let ext = outputURL.pathExtension.lowercased()

        if ext == "gif" {
            let palette = workDir.appendingPathComponent("palette.png")
            _ = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-framerate", String(format: "%.3f", currentFPS),
                    "-i", pattern,
                    "-vf", "palettegen=stats_mode=diff",
                    palette.path
                ]
            )
            let gifRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-framerate", String(format: "%.3f", currentFPS),
                    "-i", pattern, "-i", palette.path,
                    "-lavfi", "paletteuse=dither=bayer:bayer_scale=3",
                    outputURL.path
                ]
            )
            guard gifRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg", code: gifRes.exitCode, stderr: gifRes.stderr)
            }
        } else if ext == "webp" {
            let webpRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-framerate", String(format: "%.3f", currentFPS),
                    "-i", pattern,
                    "-c:v", "libwebp_anim", "-loop", "0", "-quality", "88",
                    outputURL.path
                ]
            )
            guard webpRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg", code: webpRes.exitCode, stderr: webpRes.stderr)
            }
        } else {
            try await encodeFrameSequence(
                ffmpeg: ffmpeg,
                framePattern: pattern,
                fps: currentFPS,
                outputURL: outputURL,
                config: config,
                originalMetadata: metadata
            )
        }

        let elapsed = max(0.01, Date().timeIntervalSince(start))
        onLog(String(format: "✅ 動圖處理完成，耗時 %.1f 秒", elapsed))
        onProgress(PipelineProgress(progress: 1.0, stage: "完成", fps: Double(metadata.frameCount) / elapsed, etaSeconds: 0))
        return outputURL
    }

    // MARK: - 2.5 Standalone Audio Pipeline (AudioSR 48 kHz -> 2TO5.1/7.1 Surround -> FxSound DSP)

    private func processAudioSurround(
        inputURL: URL,
        outputURL: URL,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let start = Date()
        let workDir = createWorkDir(prefix: "aud")
        defer { try? FileManager.default.removeItem(at: workDir) }

        let runSR = config.audioSR.enabled
        let runSurround = config.surround.enabled || (!runSR && !config.fxSound.enabled)
        let runFx = config.fxSound.enabled

        var currentAudio = inputURL

        if runSR {
            onProgress(PipelineProgress(progress: 0.15, stage: "正在執行 AudioSR 48 kHz AI 音訊超分辨率...", fps: 0, etaSeconds: nil))
            let srTarget = (!runSurround && !runFx) ? outputURL : workDir.appendingPathComponent("01_audiosr_48k.flac")
            try await runAudioSR(
                inputURL: currentAudio,
                outputAudioURL: srTarget,
                audioStreamIndex: 0,
                settings: config.audioSR,
                onLog: onLog
            )
            currentAudio = srTarget
        }

        if runSurround {
            onProgress(PipelineProgress(
                progress: runSR ? 0.50 : 0.15,
                stage: "正在執行 2TO\(config.surround.targetChannels.shortLabel) AI 音源分離與環繞混音...",
                fps: 0,
                etaSeconds: nil
            ))
            let ext = surroundFileExtension(for: config.surround.outputCodec, channels: config.surround.targetChannels)
            let surroundTarget = runFx ? workDir.appendingPathComponent("02_surround.\(ext)") : outputURL
            try await runSurroundUpmix(
                inputURL: currentAudio,
                outputAudioURL: surroundTarget,
                stemsExportDir: buildStemsExportDir(for: inputURL, finalOutputURL: outputURL, settings: config.surround),
                settings: config.surround,
                isConcurrentWithVideo: false,
                onLog: onLog
            )
            currentAudio = surroundTarget
        }

        if runFx {
            onProgress(PipelineProgress(progress: 0.85, stage: "正在套用 FxSound macOS ARM DSP 音質強化...", fps: 0, etaSeconds: nil))
            _ = try await fxSoundEngine.processAudio(
                inputURL: currentAudio,
                outputURL: outputURL,
                settings: config.fxSound,
                audioStreamIndex: nil,
                isMultichannel: runSurround,
                ffmpegURL: ffmpeg,
                onLog: onLog
            )
        }

        let elapsed = max(0.01, Date().timeIntervalSince(start))
        onLog(String(format: "✅ 音訊增強處理完成！輸出：%@（耗時 %.1f 秒）", outputURL.lastPathComponent, elapsed))
        onProgress(PipelineProgress(progress: 1.0, stage: "已完成", fps: 0, etaSeconds: 0))
        return outputURL
    }

    private func runAudioSR(
        inputURL: URL,
        outputAudioURL: URL,
        audioStreamIndex: Int,
        settings: AudioSRSettings,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        let status = engineManager.status(for: .audioSR)
        guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
            throw EngineManagerError.engineNotInstalled(.audioSR)
        }
        guard let bridgeScript = engineManager.audioSRBridgeURL() else {
            throw ProcessRunnerError.executableNotFound("audiosr_mps_bridge.py")
        }
        let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
        let devStr = (settings.device == .cpu) ? "cpu" : "mps"
        var args = [
            "-B",
            bridgeScript.path,
            "--runtime-dir", runtimeRoot.path,
            "--input", inputURL.path,
            "--output", outputAudioURL.path,
            "--audio-stream-index", "\(max(0, audioStreamIndex))",
            "--model-name", settings.modelVariant.rawValue,
            "--device", devStr,
            "--ddim-steps", "\(settings.ddimSteps)",
            "--guidance-scale", String(format: "%.2f", settings.guidanceScale),
            "--chunk-seconds", String(format: "%.2f", settings.chunkSeconds),
            "--seed", "\(settings.seed)"
        ]
        if settings.preserveStereo { args.append("--preserve-stereo") }
        if let ffmpeg = ffprobe.ffmpegURL { args += ["--ffmpeg", ffmpeg.path] }

        let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
        guard res.exitCode == 0, FileManager.default.fileExists(atPath: outputAudioURL.path) else {
            throw ProcessRunnerError.nonZeroExit(command: "audiosr_mps_bridge", code: res.exitCode, stderr: res.stderr)
        }
    }

    private func buildStemsExportDir(for inputURL: URL, finalOutputURL: URL, settings: SurroundAudioSettings) -> URL? {
        guard settings.exportSeparatedStems else { return nil }
        let baseName = inputURL.deletingPathExtension().lastPathComponent
        return finalOutputURL.deletingLastPathComponent().appendingPathComponent("\(baseName)_Stems", isDirectory: true)
    }

    public struct GeneratedSurroundTrack: Sendable, Equatable {
        public let sourceAudioIndex: Int
        public let url: URL
        public let customLabel: String?

        public init(sourceAudioIndex: Int, url: URL, customLabel: String? = nil) {
            self.sourceAudioIndex = sourceAudioIndex
            self.url = url
            self.customLabel = customLabel
        }
    }

    /// Resolves which audio track ordinals (0:a:N) should be upmixed by 2TO5.1/7.1 given MKV multi-audio settings.
    public static func targetSurroundTrackIndices(metadata: MediaMetadata, settings: SurroundAudioSettings) -> [Int] {
        let total = max(1, metadata.audioStreamCount)
        switch settings.multiAudioMode {
        case .upmixAllStereoTracks:
            let stereoTracks = metadata.audioTracks.filter(\.isStereoOrMono).map(\.audioIndex)
            if !stereoTracks.isEmpty {
                return stereoTracks
            }
            return Array(0..<total)
        case .keepAllTracks, .upmixSelectedKeepOthers, .selectedTrackOnly:
            let idx = min(max(0, settings.selectedAudioTrackIndex), total - 1)
            return [idx]
        }
    }

    /// Builds FFmpeg `-i`, `-map`, `-metadata:s:a:*`, `-disposition:a:*`, and subtitle/chapter arguments
    /// with full MKV multi-audio-track preservation (keeping language tags, track titles, and original tracks).
    public static func buildMultiTrackRemuxArguments(
        videoInputArgs: [String],
        originalInputURL: URL,
        generatedSurroundTracks: [GeneratedSurroundTrack],
        metadata: MediaMetadata,
        config: ProcessingConfig,
        outputURL: URL
    ) -> [String] {
        var args = ["-y", "-fflags", "+genpts"] + videoInputArgs
        let preserve = config.svfi.preserveAudioAndSubtitles
        let totalOriginalTracks = max(metadata.audioStreamCount, metadata.audioTracks.count)
        let selectedIdx = min(max(0, config.surround.selectedAudioTrackIndex), max(0, totalOriginalTracks - 1))
        let outExt = outputURL.pathExtension.lowercased()
        let isMP4OrMOV = (outExt == "mp4" || outExt == "mov")
        let is71Surround = (config.surround.targetChannels == .surround71)

        if !generatedSurroundTracks.isEmpty {
            // Input 0 = processed video
            // Inputs 1 ... K = generated surround tracks
            // Input (K + 1) = original media source
            for track in generatedSurroundTracks {
                args += ["-i", track.url.path]
            }
            let origInputIdx = 1 + generatedSurroundTracks.count
            args += ["-i", originalInputURL.path, "-map", "0:v:0"]

            var outAudioOrdinal = 0
            var metaAndDispArgs: [String] = []
            let upmixedIndices = Set(generatedSurroundTracks.map(\.sourceAudioIndex))

            // 1. Map all AI-upmixed surround tracks first (inheriting original language & title tags!)
            for (k, track) in generatedSurroundTracks.enumerated() {
                let inputIdx = 1 + k
                args += ["-map", "\(inputIdx):a:0"]
                let srcInfo = metadata.audioTracks.first(where: { $0.audioIndex == track.sourceAudioIndex })
                let lang = srcInfo?.language ?? ""
                let baseTitle = (srcInfo?.title.isEmpty == false) ? srcInfo!.title : (lang.isEmpty || lang.lowercased() == "und" ? "Track #\(track.sourceAudioIndex + 1)" : lang.uppercased())
                let trackTag = track.customLabel ?? "OmniScale AI \(config.surround.targetChannels.shortLabel) Surround"
                metaAndDispArgs += [
                    "-metadata:s:a:\(outAudioOrdinal)", "title=\(baseTitle) · \(trackTag)",
                    "-disposition:a:\(outAudioOrdinal)", outAudioOrdinal == 0 ? "default" : "0"
                ]
                if !lang.isEmpty && lang.lowercased() != "und" {
                    metaAndDispArgs += ["-metadata:s:a:\(outAudioOrdinal)", "language=\(lang)"]
                }
                outAudioOrdinal += 1
            }

            // 2. Map preserved original audio tracks (other languages + optional original stereo track)
            if preserve && totalOriginalTracks > 0 {
                switch config.surround.multiAudioMode {
                case .selectedTrackOnly:
                    if config.surround.keepOriginalAudioTrack {
                        args += ["-map", "\(origInputIdx):a:\(selectedIdx)?"]
                        metaAndDispArgs += ["-disposition:a:\(outAudioOrdinal)", "0"]
                        outAudioOrdinal += 1
                    }
                case .keepAllTracks, .upmixSelectedKeepOthers, .upmixAllStereoTracks:
                    for origIdx in 0..<totalOriginalTracks {
                        let wasUpmixed = upmixedIndices.contains(origIdx)
                        if wasUpmixed && !config.surround.keepOriginalAudioTrack {
                            continue
                        }
                        args += ["-map", "\(origInputIdx):a:\(origIdx)?"]
                        metaAndDispArgs += ["-disposition:a:\(outAudioOrdinal)", "0"]
                        outAudioOrdinal += 1
                    }
                }
            }

            if preserve {
                args += [
                    "-map", "\(origInputIdx):s?",
                    "-map", "\(origInputIdx):t?",
                    "-map_metadata", "\(origInputIdx)",
                    "-map_chapters", "\(origInputIdx)"
                ]
            }

            args += ["-c:v", "copy", "-c:a", "copy"]
            // MP4/MOV players suffer mid-playback silence or broken seek on raw `fLaC` 7.1/5.1 tracks (`codec frame size is not set`).
            // Automatically encode FLAC surround streams to clean 48kHz AAC (640k for 7.1 / 512k for 5.1) when muxing into MP4/MOV;
            // MKV keeps 100% lossless FFmpeg-framed FLAC!
            if isMP4OrMOV {
                for (k, track) in generatedSurroundTracks.enumerated() where track.url.pathExtension.lowercased() == "flac" {
                    args += ["-c:a:\(k)", "aac", "-b:a:\(k)", is71Surround ? "640k" : "512k", "-ar:a:\(k)", "48000"]
                }
            }
            args += metaAndDispArgs
            if preserve {
                if isMP4OrMOV && metadata.subtitleStreamCount > 0 {
                    args += ["-c:s", "mov_text"]
                } else {
                    args += ["-c:s", "copy"]
                }
            }
        } else if preserve {
            args += ["-i", originalInputURL.path, "-map", "0:v:0"]
            if config.surround.multiAudioMode == .selectedTrackOnly && totalOriginalTracks > 1 {
                args += ["-map", "1:a:\(selectedIdx)?"]
            } else {
                // Keep ALL audio tracks in MKV/MP4 with original language tags, titles & dispositions!
                args += ["-map", "1:a?"]
            }
            args += [
                "-map", "1:s?",
                "-map", "1:t?",
                "-map_metadata", "1",
                "-map_chapters", "1",
                "-c:v", "copy",
                "-c:a", "copy"
            ]
            if isMP4OrMOV && metadata.subtitleStreamCount > 0 {
                args += ["-c:s", "mov_text"]
            } else {
                args += ["-c:s", "copy"]
            }
        } else {
            args += ["-map", "0:v:0", "-c:v", "copy"]
        }

        // Prevent FFmpeg's 10s default interleave-delta truncation on concat video + 7.1 surround streams (fixes mid-playback silence!)
        args += ["-max_interleave_delta", "0"]
        if outExt == "mkv" {
            args += ["-cues_to_front", "1"]
        } else if isMP4OrMOV {
            args += ["-movflags", "+faststart+write_colr"]
        }
        args.append(outputURL.path)
        return args
    }

    private func runSurroundUpmix(
        inputURL: URL,
        outputAudioURL: URL,
        stemsExportDir: URL?,
        settings: SurroundAudioSettings,
        audioStreamIndex: Int = 0,
        isConcurrentWithVideo: Bool,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        let status = engineManager.status(for: .surroundUpmixer)
        guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
            throw EngineManagerError.engineNotInstalled(.surroundUpmixer)
        }
        guard let bridgeScript = engineManager.surroundBridgeURL() else {
            throw ProcessRunnerError.executableNotFound("surround_upmix_bridge.py")
        }

        let pythonExec = engineManager.surroundPythonExecutable(runtimeRoot: runtimeRoot)

        // Smart device resolution: prefer Apple Silicon MPS (20x+ faster than CPU on M1/M2/M3/M4);
        // surround_upmix_bridge.py automatically falls back to CPU if MPS is unavailable.
        let resolvedDevice: String
        switch settings.hardwareDevice {
        case .auto:
            resolvedDevice = "auto"
        case .mps:
            resolvedDevice = "mps"
        case .cpu:
            resolvedDevice = "cpu"
        }

        var args = [
            "-X", "utf8",
            bridgeScript.path,
            "--runtime-dir", runtimeRoot.path,
            "--input", inputURL.path,
            "--output", outputAudioURL.path,
            "--channels", "\(settings.targetChannels.rawValue)",
            "--mode", settings.model.sourceMode.rawValue,
            "--model-type", settings.model.separatorType,
            "--model-file", settings.model.rawValue,
            "--config-file", settings.model.configFile,
            "--device", resolvedDevice,
            "--codec", settings.outputCodec.rawValue,
            "--audio-stream-index", "\(max(0, audioStreamIndex))"
        ]
        if settings.model.extractInstrumental {
            args.append("--extract-instrumental")
        }
        if settings.memorySafeFFmpegMix {
            args.append("--memory-safe")
        }
        if let exportDir = stemsExportDir {
            args += ["--stems-export-dir", exportDir.path]
        }
        if let ffmpeg = ffprobe.ffmpegURL {
            args += ["--ffmpeg", ffmpeg.path]
        }

        let res = try await ProcessRunner.run(
            executableURL: pythonExec,
            arguments: args,
            currentDirectoryURL: runtimeRoot,
            environment: engineManager.surroundPythonEnvironment(runtimeRoot: runtimeRoot),
            onOutput: onLog
        )
        guard res.exitCode == 0, FileManager.default.fileExists(atPath: outputAudioURL.path) else {
            throw ProcessRunnerError.nonZeroExit(command: "surround_upmix_bridge", code: res.exitCode, stderr: res.stderr)
        }
    }

    private func runSurroundUpmixForVideoTracks(
        inputURL: URL,
        workDir: URL,
        finalOutputURL: URL,
        metadata: MediaMetadata,
        settings: SurroundAudioSettings,
        audioSR: AudioSRSettings = AudioSRSettings(),
        fxSound: FxSoundSettings = FxSoundSettings(),
        isConcurrentWithVideo: Bool,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> [GeneratedSurroundTrack] {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let targetIndices = Self.targetSurroundTrackIndices(metadata: metadata, settings: settings)
        let ext = surroundFileExtension(for: settings.outputCodec, channels: settings.targetChannels)
        var results: [GeneratedSurroundTrack] = []
        let outIsMKV = finalOutputURL.pathExtension.lowercased() == "mkv"

        for idx in targetIndices {
            var sourceForSurround = inputURL
            var sourceStreamIdx = idx

            if audioSR.enabled {
                let srFile = workDir.appendingPathComponent("audiosr_t\(idx)_48k.flac")
                try await runAudioSR(
                    inputURL: inputURL,
                    outputAudioURL: srFile,
                    audioStreamIndex: idx,
                    settings: audioSR,
                    onLog: onLog
                )
                sourceForSurround = srFile
                sourceStreamIdx = 0
            }

            if settings.enabled {
                let rawOutAudio = workDir.appendingPathComponent("surround_t\(idx)_\(settings.targetChannels.shortLabel).\(ext)")
                let stemsDir: URL?
                if let baseStems = buildStemsExportDir(for: inputURL, finalOutputURL: finalOutputURL, settings: settings) {
                    stemsDir = targetIndices.count > 1 ? baseStems.appendingPathComponent("track_\(idx + 1)", isDirectory: true) : baseStems
                } else {
                    stemsDir = nil
                }
                if targetIndices.count > 1 {
                    onLog("🎵 [MKV 多聲軌環繞] 正在升混音軌 #\(idx + 1)/\(max(1, metadata.audioStreamCount)) → \(settings.targetChannels.shortLabel)...")
                }
                try await runSurroundUpmix(
                    inputURL: sourceForSurround,
                    outputAudioURL: rawOutAudio,
                    stemsExportDir: stemsDir,
                    settings: settings,
                    audioStreamIndex: sourceStreamIdx,
                    isConcurrentWithVideo: isConcurrentWithVideo,
                    onLog: onLog
                )

                var finalTrackURL = rawOutAudio
                var labelParts: [String] = []
                if audioSR.enabled { labelParts.append("AudioSR 48kHz") }
                labelParts.append("OmniScale AI \(settings.targetChannels.shortLabel) Surround")
                if fxSound.enabled {
                    let fxOut = workDir.appendingPathComponent("surround_fx_t\(idx).\(ext)")
                    finalTrackURL = try await fxSoundEngine.processAudio(
                        inputURL: rawOutAudio,
                        outputURL: fxOut,
                        settings: fxSound,
                        audioStreamIndex: nil,
                        isMultichannel: true,
                        ffmpegURL: ffmpeg,
                        onLog: onLog
                    )
                    labelParts.append("FxSound")
                }
                results.append(GeneratedSurroundTrack(sourceAudioIndex: idx, url: finalTrackURL, customLabel: labelParts.joined(separator: " + ")))
            } else if audioSR.enabled || fxSound.enabled {
                let outExt = outIsMKV ? "flac" : "m4a"
                let finalTrackURL: URL
                var labelParts: [String] = []
                if audioSR.enabled { labelParts.append("AudioSR 48kHz") }
                if fxSound.enabled {
                    let srcTrackInfo = metadata.audioTracks.first(where: { $0.audioIndex == idx })
                    let isMulti = (srcTrackInfo?.channels ?? metadata.audioChannels) > 2
                    let fxOut = workDir.appendingPathComponent("fxsound_t\(idx).\(outExt)")
                    finalTrackURL = try await fxSoundEngine.processAudio(
                        inputURL: sourceForSurround,
                        outputURL: fxOut,
                        settings: fxSound,
                        audioStreamIndex: audioSR.enabled ? nil : idx,
                        isMultichannel: isMulti,
                        ffmpegURL: ffmpeg,
                        onLog: onLog
                    )
                    labelParts.append("FxSound \(fxSound.preset.rawValue)")
                } else {
                    finalTrackURL = sourceForSurround
                }
                results.append(GeneratedSurroundTrack(sourceAudioIndex: idx, url: finalTrackURL, customLabel: labelParts.joined(separator: " + ")))
            }
        }
        return results
    }

    // MARK: - 2.55 Standalone Direct Output Handoff (1x Pre-Clean -> ProRes / 10-bit HEVC Master for Topaz Video AI)

    private func processVideoDirectTopazMaster(
        inputURL: URL,
        outputURL: URL,
        metadata: MediaMetadata,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let start = Date()
        onProgress(PipelineProgress(progress: 0.15, stage: "🎬 Topaz Output 接手：正在預淨化並匯出母帶檔...", fps: 0, etaSeconds: nil))
        onLog("🎬 [Topaz Output 接手] 啟動 1x 前置去塊/降噪/反交錯，匯出母帶：\(config.topazHandoff.intermediateFormat.rawValue)")

        var preVFs: [String] = []
        if config.svfi.deinterlaceEnabled { preVFs.append("bwdif=mode=0") }
        if let vfxPre = config.nvidiaVFX.macOSPreFilterGraph { preVFs.append(vfxPre) }

        var args = ["-y", "-i", inputURL.path, "-map", "0:v:0"]
        if !preVFs.isEmpty {
            args += ["-vf", preVFs.joined(separator: ",")]
        }
        if config.svfi.preserveAudioAndSubtitles {
            let directAudioMap = (config.surround.multiAudioMode == .selectedTrackOnly && metadata.audioStreamCount > 1)
                ? "0:a:\(min(max(0, config.surround.selectedAudioTrackIndex), metadata.audioStreamCount - 1))?"
                : "0:a?"
            args += ["-map", directAudioMap, "-map", "0:s?", "-map", "0:t?", "-map_metadata", "0", "-map_chapters", "0", "-c:a", "copy"]
            args += (outputURL.pathExtension.lowercased() == "mov" || outputURL.pathExtension.lowercased() == "mp4") && metadata.subtitleStreamCount > 0
                ? ["-c:s", "mov_text"] : ["-c:s", "copy"]
        } else {
            args += ["-an", "-sn"]
        }

        switch config.topazHandoff.intermediateFormat {
        case .prores422HQ:
            args += ["-c:v", "prores_ks", "-profile:v", "3", "-pix_fmt", "yuv422p10le", "-movflags", "+faststart"]
        case .hevc10BitHighBitrate:
            let vbr = config.encoder.resolvedVBRBitratesKbps(
                outputWidth: max(640, metadata.width),
                outputHeight: max(360, metadata.height),
                outputFPS: max(24.0, metadata.fps)
            )
            args += [
                "-c:v", "hevc_videotoolbox",
                "-allow_sw", "1",
                "-pix_fmt", "p010le",
                "-profile:v", "main10",
                "-b:v", "\(max(20000, vbr.target))k",
                "-maxrate", "\(max(35000, vbr.maxrate))k",
                "-bufsize", "\(max(70000, vbr.bufsize))k"
            ]
            if outputURL.pathExtension.lowercased() != "mkv" {
                args += ["-tag:v", "hvc1", "-movflags", "+faststart"]
            }
        }
        args.append(outputURL.path)

        let res = try await ProcessRunner.run(executableURL: ffmpeg, arguments: args)
        guard res.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-topaz-master", code: res.exitCode, stderr: res.stderr)
        }
        let elapsed = max(0.01, Date().timeIntervalSince(start))
        onLog(String(format: "✅ Topaz 接手母帶匯出完成：%@（耗時 %.1f 秒）", outputURL.lastPathComponent, elapsed))
        onProgress(PipelineProgress(progress: 1.0, stage: "Topaz 母帶已就緒", fps: Double(metadata.frameCount) / elapsed, etaSeconds: 0))
        return outputURL
    }

    // MARK: - 2.6 Standalone Direct SDR -> HDR10 / Dolby Vision -> HDR10 Pipeline (SDR2HDR Desktop)

    private func processVideoDirectHDR10(
        inputURL: URL,
        outputURL: URL,
        metadata: MediaMetadata,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let start = Date()
        let workDir = createWorkDir(prefix: "sdr2hdr")
        defer { try? FileManager.default.removeItem(at: workDir) }

        let shouldRunSurround = config.surround.enabled && metadata.audioStreamCount > 0

        var concurrentSurroundTask: Task<[GeneratedSurroundTrack], Error>? = nil
        defer { concurrentSurroundTask?.cancel() }
        if shouldRunSurround && config.surround.executionMode == .concurrentWithVideo {
            let surroundSettings = config.surround
            concurrentSurroundTask = Task { [self] in
                onLog("🚀 [並行任務] 同步啟動 2TO\(surroundSettings.targetChannels.shortLabel) AI 音訊升混（與 SDR→HDR10 並行）...")
                return try await self.runSurroundUpmixForVideoTracks(
                    inputURL: inputURL,
                    workDir: workDir,
                    finalOutputURL: outputURL,
                    metadata: metadata,
                    settings: surroundSettings,
                    isConcurrentWithVideo: true,
                    onLog: onLog
                )
            }
        }

        let isMKV = outputURL.pathExtension.lowercased() == "mkv"
        let tempVideoOut = shouldRunSurround
            ? workDir.appendingPathComponent("hdr_video_only.\(isMKV ? "mkv" : "mp4")")
            : outputURL

        // Check Dolby Vision Profile 7 / 8.1 lossless HDR10 base-layer strip first!
        var dvProfile: Int? = nil
        if config.hdr.dolbyVisionMode == .autoStripToHDR10, let ffprobeBin = ffprobe.ffprobeURL {
            dvProfile = await hdrEngine.detectDolbyVisionProfile(for: inputURL, ffprobeURL: ffprobeBin)
        }

        if let profile = dvProfile, (profile == 7 || profile == 8) {
            onProgress(PipelineProgress(progress: 0.25, stage: "🌈 偵測到杜比視界 Profile \(profile)，執行秒級無損直剝為 HDR10...", fps: 0, etaSeconds: nil))
            onLog("🌈 [SDR2HDR Desktop] 偵測到 Dolby Vision Profile \(profile)（含 HDR10 相容層），使用 dovi_rpu=strip=1 秒級無損直剝 RPU、保留原生 10-bit HDR10 基礎層！")
            var stripArgs = ["-y", "-i", inputURL.path, "-map", "0:v:0", "-c:v", "copy", "-bsf:v", "dovi_rpu=strip=1"]
            if !shouldRunSurround && config.svfi.preserveAudioAndSubtitles {
                let directAudioMap = (config.surround.multiAudioMode == .selectedTrackOnly && metadata.audioStreamCount > 1)
                    ? "0:a:\(min(max(0, config.surround.selectedAudioTrackIndex), metadata.audioStreamCount - 1))?"
                    : "0:a?"
                stripArgs += ["-map", directAudioMap, "-map", "0:s?", "-map", "0:t?", "-map_metadata", "0", "-map_chapters", "0", "-c:a", "copy"]
                stripArgs += (outputURL.pathExtension.lowercased() == "mp4" && metadata.subtitleStreamCount > 0) ? ["-c:s", "mov_text"] : ["-c:s", "copy"]
            } else {
                stripArgs += ["-an", "-sn"]
            }
            if !isMKV { stripArgs += ["-movflags", "+faststart"] }
            stripArgs.append(tempVideoOut.path)
            let stripRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: stripArgs)
            guard stripRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-dv-strip", code: stripRes.exitCode, stderr: stripRes.stderr)
            }
        } else {
            let enc = config.encoder
            // When chaining SDR -> HDR10 -> Dolby Vision 8.1, force 10-bit HEVC in Step 1 so Step 2 performs 100% lossless RPU injection (zero double re-encode!)
            let forceHEVCForDV = config.hdr.hdrToDolbyVision.enabled
            let effectiveEncoder: VideoEncoder
            if enc.videoEncoder == .libx265 || enc.videoEncoder == .libx264 {
                effectiveEncoder = .libx265
            } else if enc.videoEncoder == .prores && !forceHEVCForDV {
                effectiveEncoder = .prores
            } else {
                effectiveEncoder = .hevcVideoToolbox
            }
            let hdrPixFmt = (effectiveEncoder == .hevcVideoToolbox) ? "p010le" : (effectiveEncoder == .prores ? "yuv422p10le" : "yuv420p10le")
            let outW = max(2, (metadata.width / 2) * 2)
            let outH = max(2, (metadata.height / 2) * 2)
            let vbr = enc.resolvedVBRBitratesKbps(outputWidth: max(640, outW), outputHeight: max(360, outH), outputFPS: max(24.0, metadata.fps))

            var preVFs: [String] = []
            if config.svfi.deinterlaceEnabled { preVFs.append("bwdif=mode=0") }
            if let vfxPre = config.nvidiaVFX.macOSPreFilterGraph { preVFs.append(vfxPre) }

            func appendHDREncoderArgs(to args: inout [String], hdrSettings: SDR2HDRSettings, containerIsMKV: Bool) {
                switch effectiveEncoder {
                case .hevcVideoToolbox, .h264VideoToolbox:
                    args += [
                        "-c:v", "hevc_videotoolbox",
                        "-allow_sw", "1",
                        "-pix_fmt", "p010le",
                        "-profile:v", "main10",
                        "-color_primaries", "bt2020",
                        "-color_trc", "smpte2084",
                        "-colorspace", "bt2020nc",
                        "-color_range", "tv",
                        "-bsf:v", "hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9:video_full_range_flag=0"
                    ]
                    if enc.rateControlMode == .vbr {
                        args += ["-b:v", "\(vbr.target)k", "-maxrate", "\(vbr.maxrate)k", "-bufsize", "\(vbr.bufsize)k"]
                    } else {
                        args += ["-q:v", "\(max(20, min(95, enc.quality)))"]
                    }
                    if !containerIsMKV { args += ["-tag:v", "hvc1"] }
                case .libx265, .libx264:
                    let crf = max(12, min(28, 32 - Int(Double(enc.quality) * 0.2)))
                    let md = hdrEngine.masteringDisplayString(for: hdrSettings)
                    let cll = hdrEngine.contentLightLevelString(for: hdrSettings)
                    args += [
                        "-c:v", "libx265",
                        "-crf", "\(crf)",
                        "-preset", "fast",
                        "-pix_fmt", "yuv420p10le",
                        "-color_primaries", "bt2020",
                        "-color_trc", "smpte2084",
                        "-colorspace", "bt2020nc",
                        "-color_range", "tv",
                        "-x265-params", "hdr-opt=1:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:master-display=\(md):max-cll=\(cll)"
                    ]
                    if enc.rateControlMode == .vbr {
                        args += ["-maxrate", "\(vbr.maxrate)k", "-bufsize", "\(vbr.bufsize)k"]
                    }
                    if !containerIsMKV { args += ["-tag:v", "hvc1"] }
                case .prores:
                    args += [
                        "-c:v", "prores_ks", "-profile:v", "3", "-pix_fmt", "yuv422p10le",
                        "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc", "-color_range", "tv"
                    ]
                }
            }

            // Per-Scene Adaptive SDR -> HDR10 (dark night / high-contrast specular / bright daylight / standard)
            var sceneSegments: [SDR2HDREngine.SceneHDRSegment] = []
            if config.hdr.perSceneAdaptive && metadata.durationSeconds >= 4.0 {
                onProgress(PipelineProgress(progress: 0.08, stage: "🌈 正在掃描場景亮度分佈（分場景自適應 HDR 調校）...", fps: 0, etaSeconds: nil))
                sceneSegments = await hdrEngine.analyzePerSceneHDRSegments(
                    videoURL: inputURL,
                    ffprobe: ffprobe,
                    baseSettings: config.hdr,
                    totalDuration: metadata.durationSeconds,
                    onLog: onLog
                )
            }

            if sceneSegments.count >= 2 {
                let darkCnt = sceneSegments.filter { $0.profile == .darkNight }.count
                let specCnt = sceneSegments.filter { $0.profile == .highContrastSpecular }.count
                let dayCnt = sceneSegments.filter { $0.profile == .brightDaylight }.count
                let stdCnt = sceneSegments.filter { $0.profile == .standardBalanced }.count
                onLog("🌈 [分場景 SDR→HDR10] 已切分 \(sceneSegments.count) 個場景區塊（暗場夜景 \(darkCnt) · 暗底高光 \(specCnt) · 明亮白晝 \(dayCnt) · 標準均衡 \(stdCnt)），將逐場景套用專屬 3D LUT + PQ 曲線！")

                let segExt = isMKV ? "mkv" : "mp4"
                var segFiles: [URL] = []
                for (sIdx, seg) in sceneSegments.enumerated() {
                    try Task.checkCancellation()
                    let frac = 0.14 + (Double(sIdx) / Double(sceneSegments.count)) * (shouldRunSurround ? 0.56 : 0.78)
                    onProgress(PipelineProgress(
                        progress: frac,
                        stage: "🌈 分場景 HDR10 (\(sIdx + 1)/\(sceneSegments.count)) · \(seg.profile.rawValue) (\(Int(seg.adaptedSettings.effectivePeakNits)) nit)...",
                        fps: 0,
                        etaSeconds: nil
                    ))
                    let segSpec = try hdrEngine.buildFilterSpec(
                        settings: seg.adaptedSettings,
                        preFilters: preVFs,
                        outputWidth: outW,
                        outputHeight: outH,
                        outputPixFmt: hdrPixFmt
                    )
                    let segFile = workDir.appendingPathComponent(String(format: "hdr_scene_%04d.%@", sIdx, segExt))
                    // Single accurate input seek (-ss before -i with default accurate_seek enabled) guarantees fast keyframe jump
                    // AND frame-exact zero-drift boundaries across MKV/MP4!
                    var sArgs = ["-y"]
                    if seg.startSeconds > 0.001 {
                        sArgs += ["-ss", String(format: "%.6f", seg.startSeconds)]
                    }
                    sArgs += [
                        "-i", inputURL.path,
                        "-t", String(format: "%.6f", seg.durationSeconds),
                        "-avoid_negative_ts", "make_zero",
                        "-an", "-sn", "-dn"
                    ]
                    if segSpec.isComplexGraph, let outLabel = segSpec.outputStreamLabel {
                        sArgs += ["-filter_complex", segSpec.filterArgument, "-map", outLabel]
                    } else {
                        sArgs += ["-map", "0:v:0", "-vf", segSpec.filterArgument]
                    }
                    appendHDREncoderArgs(to: &sArgs, hdrSettings: seg.adaptedSettings, containerIsMKV: isMKV)
                    sArgs.append(segFile.path)

                    let segRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: sArgs)
                    guard segRes.exitCode == 0 else {
                        throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-sdr2hdr10-scene-\(sIdx)", code: segRes.exitCode, stderr: segRes.stderr)
                    }
                    segFiles.append(segFile)
                }

                let concatList = workDir.appendingPathComponent("hdr_scenes_concat.txt")
                let listText = segFiles.map { "file '\($0.path.replacingOccurrences(of: "'", with: "'\\''"))'" }.joined(separator: "\n")
                try listText.write(to: concatList, atomically: true, encoding: .utf8)

                if shouldRunSurround {
                    // Video-only lossless concat -> Stage below remuxes with surround audio
                    let cRes = try await ProcessRunner.run(
                        executableURL: ffmpeg,
                        arguments: ["-y", "-f", "concat", "-safe", "0", "-i", concatList.path, "-c:v", "copy", "-an", tempVideoOut.path]
                    )
                    guard cRes.exitCode == 0 else {
                        throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-hdr-scene-concat", code: cRes.exitCode, stderr: cRes.stderr)
                    }
                } else {
                    let remuxArgs = Self.buildMultiTrackRemuxArguments(
                        videoInputArgs: ["-f", "concat", "-safe", "0", "-i", concatList.path],
                        originalInputURL: inputURL,
                        generatedSurroundTracks: [],
                        metadata: metadata,
                        config: config,
                        outputURL: tempVideoOut
                    )
                    let cRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: remuxArgs)
                    guard cRes.exitCode == 0 else {
                        throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-hdr-scene-remux", code: cRes.exitCode, stderr: cRes.stderr)
                    }
                }
            } else {
                let effectiveHDR = sceneSegments.first?.adaptedSettings ?? config.hdr
                if let singleSeg = sceneSegments.first {
                    onLog("🌈 [分場景 SDR→HDR10] 全片亮度一致（\(singleSeg.profile.rawValue)），直走單遍極速 HDR10：Gamma=\(String(format: "%.2f", effectiveHDR.effectiveGamma)) · \(Int(effectiveHDR.effectiveBaseNits))→\(Int(effectiveHDR.effectivePeakNits)) nit")
                } else {
                    onLog("🌈 [SDR2HDR Desktop] 啟動單遍直轉 HDR10：風格=\(effectiveHDR.style.displayName) · Gamma=\(String(format: "%.2f", effectiveHDR.effectiveGamma)) · 漫反射=\(Int(effectiveHDR.effectiveBaseNits)) nit · 峰值=\(Int(effectiveHDR.effectivePeakNits)) nit")
                }
                onProgress(PipelineProgress(progress: 0.15, stage: "🌈 正在執行 SDR → HDR10 (\(effectiveHDR.style.rawValue) · \(Int(effectiveHDR.effectivePeakNits)) nit PQ/BT.2020)...", fps: 0, etaSeconds: nil))

                let hdrSpec = try hdrEngine.buildFilterSpec(
                    settings: effectiveHDR,
                    preFilters: preVFs,
                    outputWidth: outW,
                    outputHeight: outH,
                    outputPixFmt: hdrPixFmt
                )

                var args = ["-y", "-i", inputURL.path]
                if hdrSpec.isComplexGraph, let outLabel = hdrSpec.outputStreamLabel {
                    args += ["-filter_complex", hdrSpec.filterArgument, "-map", outLabel]
                } else {
                    args += ["-map", "0:v:0", "-vf", hdrSpec.filterArgument]
                }

                if !shouldRunSurround && config.svfi.preserveAudioAndSubtitles {
                    let directAudioMap = (config.surround.multiAudioMode == .selectedTrackOnly && metadata.audioStreamCount > 1)
                        ? "0:a:\(min(max(0, config.surround.selectedAudioTrackIndex), metadata.audioStreamCount - 1))?"
                        : "0:a?"
                    args += ["-map", directAudioMap, "-map", "0:s?", "-map", "0:t?", "-map_metadata", "0", "-map_chapters", "0", "-c:a", "copy"]
                    args += (outputURL.pathExtension.lowercased() == "mp4" && metadata.subtitleStreamCount > 0) ? ["-c:s", "mov_text"] : ["-c:s", "copy"]
                } else {
                    args += ["-an", "-sn"]
                }

                appendHDREncoderArgs(to: &args, hdrSettings: effectiveHDR, containerIsMKV: isMKV)
                if !isMKV { args += ["-movflags", "+faststart+write_colr"] }
                args.append(tempVideoOut.path)

                let res = try await ProcessRunner.run(executableURL: ffmpeg, arguments: args)
                guard res.exitCode == 0 else {
                    throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-sdr2hdr10", code: res.exitCode, stderr: res.stderr)
                }
            }
        }

        // Remux with 2TO5.1/7.1 surround audio + MKV multi-audio tracks if enabled!
        if shouldRunSurround {
            let surroundTracks: [GeneratedSurroundTrack]
            if let runningTask = concurrentSurroundTask {
                onProgress(PipelineProgress(progress: 0.85, stage: "HDR10 畫面完成，等待同步 2TO\(config.surround.targetChannels.shortLabel) 環繞聲匯合...", fps: 0, etaSeconds: nil))
                surroundTracks = try await runningTask.value
                concurrentSurroundTask = nil
            } else {
                onProgress(PipelineProgress(progress: 0.72, stage: "列隊執行 2TO\(config.surround.targetChannels.shortLabel) AI 環繞聲升混...", fps: 0, etaSeconds: nil))
                surroundTracks = try await runSurroundUpmixForVideoTracks(
                    inputURL: inputURL,
                    workDir: workDir,
                    finalOutputURL: outputURL,
                    metadata: metadata,
                    settings: config.surround,
                    isConcurrentWithVideo: false,
                    onLog: onLog
                )
            }
            let remuxArgs = Self.buildMultiTrackRemuxArguments(
                videoInputArgs: ["-i", tempVideoOut.path],
                originalInputURL: inputURL,
                generatedSurroundTracks: surroundTracks,
                metadata: metadata,
                config: config,
                outputURL: outputURL
            )
            let remuxRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: remuxArgs)
            guard remuxRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-hdr-remux", code: remuxRes.exitCode, stderr: remuxRes.stderr)
            }
        }

        let elapsed = max(0.01, Date().timeIntervalSince(start))
        onLog(String(format: "✅ HDR10 轉換完成！輸出：%@（耗時 %.1f 秒）", outputURL.lastPathComponent, elapsed))
        onProgress(PipelineProgress(progress: 1.0, stage: "HDR10 完成", fps: Double(metadata.frameCount) / elapsed, etaSeconds: 0))
        return outputURL
    }

    // MARK: - 2.65 HDR10 -> Dolby Vision Profile 8.1 Pipelines (Standalone Lossless & Chained Post-Stage)

    private func processVideoDirectHDRToDolbyVision(
        inputURL: URL,
        outputURL: URL,
        metadata: MediaMetadata,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        let start = Date()
        let workDir = createWorkDir(prefix: "dv81_direct")
        defer { try? FileManager.default.removeItem(at: workDir) }

        let shouldRunSurround = config.surround.enabled && metadata.audioStreamCount > 0
        let surroundExt = surroundFileExtension(for: config.surround.outputCodec, channels: config.surround.targetChannels)
        let surroundTempURL = workDir.appendingPathComponent("surround_\(config.surround.targetChannels.shortLabel).\(surroundExt)")
        let stemsDir = buildStemsExportDir(for: inputURL, finalOutputURL: outputURL, settings: config.surround)

        var surroundTrack: URL? = nil
        if shouldRunSurround {
            onProgress(PipelineProgress(progress: 0.10, stage: "🎵 正在執行 2TO\(config.surround.targetChannels.shortLabel) AI 環繞聲升混...", fps: 0, etaSeconds: nil))
            try await runSurroundUpmix(
                inputURL: inputURL,
                outputAudioURL: surroundTempURL,
                stemsExportDir: stemsDir,
                settings: config.surround,
                audioStreamIndex: min(max(0, config.surround.selectedAudioTrackIndex), max(0, metadata.audioStreamCount - 1)),
                isConcurrentWithVideo: false,
                onLog: onLog
            )
            surroundTrack = surroundTempURL
        }

        let out = try await dvEncoder.convertHDR10ToDolbyVision81(
            inputHDR10URL: inputURL,
            outputURL: outputURL,
            originalMetadataSource: inputURL,
            metadata: metadata,
            settings: config.hdr.hdrToDolbyVision,
            preserveAudioAndSubtitles: config.svfi.preserveAudioAndSubtitles,
            surroundAudioTrack: surroundTrack,
            keepOriginalAudioWithSurround: config.surround.keepOriginalAudioTrack,
            surroundLabel: config.surround.targetChannels.shortLabel,
            onProgress: { p, stage in
                let scaled = shouldRunSurround ? (0.35 + p * 0.65) : p
                onProgress(PipelineProgress(progress: scaled, stage: stage, fps: 0, etaSeconds: nil))
            },
            onLog: onLog
        )

        let elapsed = max(0.01, Date().timeIntervalSince(start))
        onLog(String(format: "✅ HDR10 → Dolby Vision Profile 8.1 完成！輸出：%@（耗時 %.1f 秒）", out.lastPathComponent, elapsed))
        onProgress(PipelineProgress(progress: 1.0, stage: "Dolby Vision 8.1 完成", fps: Double(metadata.frameCount) / elapsed, etaSeconds: 0))
        return out
    }

    private func wrapHDR10OutputInDolbyVision81(
        hdr10FileURL: URL,
        originalMetadata: MediaMetadata,
        config: ProcessingConfig,
        onProgress: (@Sendable (Double, String) -> Void)?,
        onNotice: (@Sendable (String) -> Void)? = nil,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        // Guard: if dovi_tool isn't installed yet, preserve the already-completed HDR10 file instead of throwing away Step 1's work!
        let doviStatus = engineManager.status(for: .doviTool)
        guard doviStatus.isInstalled else {
            let hdrFallbackURL: URL
            if hdr10FileURL.lastPathComponent.contains("_DV81") {
                let renamed = hdr10FileURL.deletingLastPathComponent()
                    .appendingPathComponent(hdr10FileURL.lastPathComponent.replacingOccurrences(of: "_DV81", with: ""))
                try? moveReplacing(from: hdr10FileURL, to: renamed)
                hdrFallbackURL = FileManager.default.fileExists(atPath: renamed.path) ? renamed : hdr10FileURL
            } else {
                hdrFallbackURL = hdr10FileURL
            }
            let msg = "已完成 Step 1（SDR → HDR10）並保留成品「\(hdrFallbackURL.lastPathComponent)」，但本機尚未安裝 dovi_tool，暫無法執行 Step 2（HDR → Dolby Vision 8.1）。請於「引擎與模型庫」一鍵安裝 dovi_tool 後，直接點擊任務上的「繼續轉 Dolby Vision 8.1」即可無損完成！"
            onLog("⚠️ \(msg)")
            onNotice?(msg)
            return hdrFallbackURL
        }

        let workDir = createWorkDir(prefix: "dv81_wrap")
        defer { try? FileManager.default.removeItem(at: workDir) }
        let tempDVOut = workDir.appendingPathComponent(hdr10FileURL.lastPathComponent)

        var dvSettings = config.hdr.hdrToDolbyVision
        if config.hdr.enabled {
            dvSettings.targetPeakNits = max(400, Int(config.hdr.effectivePeakNits.rounded()))
        }

        onLog("🌈 [Step 2/2 · HDR10 → Dolby Vision 8.1] 承接 Step 1 的 HDR10 成品（目標峰值 \(dvSettings.targetPeakNits) nit），開始動態 L1 掃描與無損 RPU 注入...")
        let probedHDR10 = (try? await ffprobe.probeMetadata(for: hdr10FileURL)) ?? originalMetadata
        _ = try await dvEncoder.convertHDR10ToDolbyVision81(
            inputHDR10URL: hdr10FileURL,
            outputURL: tempDVOut,
            originalMetadataSource: hdr10FileURL,
            metadata: probedHDR10,
            settings: dvSettings,
            preserveAudioAndSubtitles: true,
            surroundAudioTrack: nil,
            onProgress: onProgress,
            onLog: onLog
        )
        try moveReplacing(from: tempDVOut, to: hdr10FileURL)
        onLog("✅ [雙階串聯完成] SDR → HDR10 → Dolby Vision Profile 8.1 已輸出至：\(hdr10FileURL.lastPathComponent)")
        return hdr10FileURL
    }

    // MARK: - 3. Chunked Video Pipeline (Video2X + SVFI + Real-CUGAN/SeedVR2 + Concurrent/Queued 2TO5.1/7.1)

    private func processVideoChunked(
        inputURL: URL,
        outputURL: URL,
        metadata: MediaMetadata,
        config: ProcessingConfig,
        onProgress: @escaping @Sendable (PipelineProgress) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let ffmpeg = ffprobe.ffmpegURL else { throw PipelineError.ffmpegMissing }
        let overallStart = Date()

        let workDir = createWorkDir(prefix: "vid")
        defer { try? FileManager.default.removeItem(at: workDir) }

        let segmentsDir = workDir.appendingPathComponent("segments")
        try FileManager.default.createDirectory(at: segmentsDir, withIntermediateDirectories: true)

        let srcFPS = metadata.fps > 0 ? metadata.fps : 24.0
        let multiplier = (config.interpolationEngine != .none) ? max(2, config.interpolationMultiplier) : 1
        let outputFPS = config.interpolationEngine != .none
            ? (config.targetFPS ?? (srcFPS * Double(multiplier)))
            : srcFPS

        let totalFrames = max(1, metadata.frameCount)
        let chunkFrames = max(30, config.encoder.chunkFrames)
        let chunkDuration = Double(chunkFrames) / srcFPS
        let totalDuration = max(0.1, metadata.durationSeconds)
        let chunkCount = max(1, Int(ceil(totalDuration / chunkDuration)))

        let shouldRunAudioPipeline = (config.surround.enabled || config.audioSR.enabled || config.fxSound.enabled) && metadata.audioStreamCount > 0
        let runSurroundConcurrently = shouldRunAudioPipeline && (!config.surround.enabled || config.surround.executionMode == .concurrentWithVideo)

        onLog("影片管線啟動：總計約 \(totalFrames) 幀，劃分為 \(chunkCount) 個分段（每段約 \(chunkFrames) 幀，保護本機 SSD 空間）")
        onLog("執行順序：\(config.svfi.pipelineOrder.rawValue) | 編碼器：\(config.encoder.videoEncoder.displayName)")
        if config.faceRestoration.isEnabled {
            onLog("🙂 人臉專屬修復階段已啟用：\(config.faceRestoration.engine.rawValue)")
        }
        if config.lora.isActive {
            let names = config.lora.activeAdapters.map { "\($0.name)(\(String(format: "%.2f", $0.strength)))" }.joined(separator: " + ")
            onLog("🧩 LoRA / IC-LoRA 適配器已掛載（共 \(config.lora.activeAdapters.count) 組）：\(names)")
        }
        if config.audioSR.enabled {
            onLog("🎧 AudioSR 48 kHz AI 音訊超分已啟用：\(config.audioSR.modelVariant.rawValue) (steps=\(config.audioSR.ddimSteps))")
        }
        if config.fxSound.enabled {
            onLog("🎛️ FxSound macOS ARM DSP 已啟用：\(config.fxSound.preset.rawValue)")
        }
        if config.surround.enabled && metadata.audioStreamCount > 0 {
            onLog("🎵 音訊環繞升混已啟用：2TO\(config.surround.targetChannels.shortLabel) (\(config.surround.model.rawValue)) · \(config.surround.executionMode.rawValue)")
        }

        // Launch Audio Pipeline (AudioSR / 2TO5.1-7.1 / FxSound) concurrently with video upscaling if configured!
        var concurrentSurroundTask: Task<[GeneratedSurroundTrack], Error>? = nil
        defer {
            concurrentSurroundTask?.cancel()
        }
        if runSurroundConcurrently {
            let surroundSettings = config.surround
            let audioSRSettings = config.audioSR
            let fxSoundSettings = config.fxSound
            concurrentSurroundTask = Task { [self] in
                onLog("🚀 [並行任務] 同步啟動音訊強化管線（與畫面處理並行）...")
                return try await self.runSurroundUpmixForVideoTracks(
                    inputURL: inputURL,
                    workDir: workDir,
                    finalOutputURL: outputURL,
                    metadata: metadata,
                    settings: surroundSettings,
                    audioSR: audioSRSettings,
                    fxSound: fxSoundSettings,
                    isConcurrentWithVideo: true,
                    onLog: onLog
                )
            }
        }

        var segmentFiles: [URL] = []
        var processedInputFrames = 0

        for chunkIdx in 0..<chunkCount {
            try Task.checkCancellation()

            let segStart = Double(chunkIdx) * chunkDuration
            let segDur = min(chunkDuration, totalDuration - segStart)
            if segDur <= 0.01 { break }

            let chunkDir = workDir.appendingPathComponent(String(format: "chunk_%04d", chunkIdx))
            let rawDir = chunkDir.appendingPathComponent("raw")
            let step1Dir = chunkDir.appendingPathComponent("step1")
            let step2Dir = chunkDir.appendingPathComponent("step2")
            try FileManager.default.createDirectory(at: rawDir, withIntermediateDirectories: true)
            defer {
                // Immediately free chunk PNGs once segment is encoded!
                try? FileManager.default.removeItem(at: chunkDir)
            }

            let baseFraction = Double(chunkIdx) / Double(chunkCount)
            let chunkSpan = 0.92 / Double(chunkCount)

            // Stage A: Decode Chunk Frames (with optional bwdif deinterlace)
            onProgress(PipelineProgress(
                progress: baseFraction * 0.92 + chunkSpan * 0.08,
                stage: "分段 \(chunkIdx + 1)/\(chunkCount) · 解碼影格...",
                fps: currentRate(frames: processedInputFrames, since: overallStart),
                etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
            ))

            var decodeArgs = ["-y"]
            if segStart > 0.001 {
                decodeArgs += ["-ss", String(format: "%.6f", segStart)]
            }
            decodeArgs += ["-i", inputURL.path, "-t", String(format: "%.6f", segDur)]
            var preVFs: [String] = []
            if config.svfi.deinterlaceEnabled {
                preVFs.append("bwdif=mode=0")
            }
            if let vfxPre = config.nvidiaVFX.macOSPreFilterGraph {
                preVFs.append(vfxPre)
            }
            if !preVFs.isEmpty {
                decodeArgs += ["-vf", preVFs.joined(separator: ",")]
            }
            decodeArgs += [
                "-fps_mode", "cfr",
                "-r", String(format: "%.6f", srcFPS),
                "-compression_level", "0",
                "-an", "-sn",
                rawDir.appendingPathComponent("frame_%08d.png").path
            ]

            let decodeRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: decodeArgs)
            guard decodeRes.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-decode", code: decodeRes.exitCode, stderr: decodeRes.stderr)
            }

            let rawFrames = sortedPNGs(in: rawDir)
            if rawFrames.isEmpty {
                if chunkIdx == 0 { throw PipelineError.noFramesDecoded }
                continue
            }

            // Per-Segment Adaptive Cross-Series Multi-Model Routing (<15ms CPU probe on 3 chunk frames!)
            // Strictly only runs when user/auto-rec explicitly selected an adaptive multi-model stack preset;
            // NEVER overrides single-model (.none) or fixed stack presets!
            var segmentConfig: ProcessingConfig
            if config.upscaleEngine != .none
                && (config.modelStack == .crossSeriesAutoMix
                    || config.modelStack == .celAnimeAdaptiveHybrid)
                && config.outputQC.adaptiveSegmentModelRouting {
                let (routed, routeNote) = resolveSegmentAdaptiveConfig(
                    baseConfig: config,
                    chunkFrames: rawFrames,
                    chunkIndex: chunkIdx,
                    chunkCount: chunkCount
                )
                segmentConfig = routed
                if let note = routeNote {
                    onLog(note)
                }
            } else {
                segmentConfig = config
            }

            // Per-Scene Adaptive SDR -> HDR10 calibration for chunked AI pipeline (0 extra FFmpeg passes!)
            if segmentConfig.hdr.enabled && segmentConfig.hdr.perSceneAdaptive {
                let hdrScene = SDR2HDREngine.classifyFramesForHDR(frameURLs: rawFrames, base: segmentConfig.hdr)
                segmentConfig.hdr = hdrScene.adapted
                if hdrScene.profile != .standardBalanced {
                    onLog(String(
                        format: "🌈 分段 %d/%d HDR 場景自適應：%@（Yavg=%.0f / P98=%.0f → Gamma %.2f · %d→%d nit）",
                        chunkIdx + 1, chunkCount, hdrScene.profile.rawValue,
                        hdrScene.avgY, hdrScene.p98Y,
                        hdrScene.adapted.effectiveGamma,
                        Int(hdrScene.adapted.effectiveBaseNits.rounded()),
                        Int(hdrScene.adapted.effectivePeakNits.rounded())
                    ))
                }
            }

            var currentDir = rawDir
            let doInterp = segmentConfig.interpolationEngine != .none
            let doUpscale = segmentConfig.upscaleEngine != .none
            let stackAlreadyRanFace = doUpscale
                && (segmentConfig.modelStack == .realesrganThenCodeFormer
                    || segmentConfig.modelStack == .seedvr2ThenSVFR
                    || segmentConfig.modelStack == .ltxICLoRAThenCodeFormer)
            let doFaceRestore = segmentConfig.faceRestoration.isEnabled && !stackAlreadyRanFace
            let faceDir = chunkDir.appendingPathComponent("face_restore")

            // Stage B & C: Execute Interpolation + Super-Resolution + Optional Face Restoration in configured order
            if segmentConfig.svfi.pipelineOrder == .interpolateThenUpscale {
                if doInterp {
                    onProgress(PipelineProgress(
                        progress: baseFraction * 0.92 + chunkSpan * 0.28,
                        stage: "分段 \(chunkIdx + 1)/\(chunkCount) · RIFE/SVFI 補幀 (\(rawFrames.count) 幀)...",
                        fps: currentRate(frames: processedInputFrames, since: overallStart),
                        etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
                    ))
                    let summary = try await svfiProcessor.interpolateFrames(
                        inputFrames: rawFrames,
                        outputDir: step1Dir,
                        config: segmentConfig,
                        onLog: onLog
                    )
                    currentDir = step1Dir
                    onLog("分段 \(chunkIdx + 1) 補幀：\(summary.inputFrameCount) → \(summary.outputFrameCount) 幀")
                }

                if doUpscale {
                    onProgress(PipelineProgress(
                        progress: baseFraction * 0.92 + chunkSpan * 0.56,
                        stage: "分段 \(chunkIdx + 1)/\(chunkCount) · \(segmentConfig.modelStack == .none ? segmentConfig.upscaleEngine.rawValue : segmentConfig.modelStack.shortLabel) \(segmentConfig.scaleFactor)x...",
                        fps: currentRate(frames: processedInputFrames, since: overallStart),
                        etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
                    ))
                    try FileManager.default.createDirectory(at: step2Dir, withIntermediateDirectories: true)
                    try await runUpscaler(
                        inputPath: currentDir,
                        outputPath: step2Dir,
                        isDirectory: true,
                        config: segmentConfig,
                        onLog: onLog
                    )
                    currentDir = step2Dir
                }

                if doFaceRestore {
                    onProgress(PipelineProgress(
                        progress: baseFraction * 0.92 + chunkSpan * 0.74,
                        stage: "分段 \(chunkIdx + 1)/\(chunkCount) · 人臉修復 (\(segmentConfig.faceRestoration.engine.shortLabel))...",
                        fps: currentRate(frames: processedInputFrames, since: overallStart),
                        etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
                    ))
                    try FileManager.default.createDirectory(at: faceDir, withIntermediateDirectories: true)
                    if try await runFaceRestorationIfEnabled(
                        inputPath: currentDir,
                        outputPath: faceDir,
                        isDirectory: true,
                        fps: doInterp ? (srcFPS * Double(multiplier)) : srcFPS,
                        config: segmentConfig,
                        onLog: onLog
                    ) {
                        currentDir = faceDir
                    }
                }
            } else {
                // Upscale (+ Face Restoration) first, then Interpolate (quality-first: crisp lines & restored faces before RIFE!)
                if doUpscale {
                    onProgress(PipelineProgress(
                        progress: baseFraction * 0.92 + chunkSpan * 0.30,
                        stage: "分段 \(chunkIdx + 1)/\(chunkCount) · \(segmentConfig.modelStack == .none ? segmentConfig.upscaleEngine.rawValue : segmentConfig.modelStack.shortLabel) \(segmentConfig.scaleFactor)x...",
                        fps: currentRate(frames: processedInputFrames, since: overallStart),
                        etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
                    ))
                    try FileManager.default.createDirectory(at: step1Dir, withIntermediateDirectories: true)
                    try await runUpscaler(
                        inputPath: currentDir,
                        outputPath: step1Dir,
                        isDirectory: true,
                        config: segmentConfig,
                        onLog: onLog
                    )
                    currentDir = step1Dir
                }

                if doFaceRestore {
                    onProgress(PipelineProgress(
                        progress: baseFraction * 0.92 + chunkSpan * 0.52,
                        stage: "分段 \(chunkIdx + 1)/\(chunkCount) · 人臉修復 (\(segmentConfig.faceRestoration.engine.shortLabel))...",
                        fps: currentRate(frames: processedInputFrames, since: overallStart),
                        etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
                    ))
                    try FileManager.default.createDirectory(at: faceDir, withIntermediateDirectories: true)
                    if try await runFaceRestorationIfEnabled(
                        inputPath: currentDir,
                        outputPath: faceDir,
                        isDirectory: true,
                        fps: srcFPS,
                        config: segmentConfig,
                        onLog: onLog
                    ) {
                        currentDir = faceDir
                    }
                }

                if doInterp {
                    let upFrames = sortedPNGs(in: currentDir)
                    onProgress(PipelineProgress(
                        progress: baseFraction * 0.92 + chunkSpan * 0.72,
                        stage: "分段 \(chunkIdx + 1)/\(chunkCount) · RIFE/SVFI 補幀 (\(upFrames.count) 幀)...",
                        fps: currentRate(frames: processedInputFrames, since: overallStart),
                        etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
                    ))
                    let summary = try await svfiProcessor.interpolateFrames(
                        inputFrames: upFrames,
                        outputDir: step2Dir,
                        config: segmentConfig,
                        onLog: onLog
                    )
                    currentDir = step2Dir
                    onLog("分段 \(chunkIdx + 1) 補幀：\(summary.inputFrameCount) → \(summary.outputFrameCount) 幀")
                }
            }

            // Normalize filenames in currentDir to sequential frame_%08d.png before FFmpeg encode
            try normalizeSequentialPNGs(in: currentDir)

            // Stage D: Encode Segment with Apple VideoToolbox / x265 (uses segmentConfig's adaptive sharpness/filter)
            onProgress(PipelineProgress(
                progress: baseFraction * 0.92 + chunkSpan * 0.88,
                stage: "分段 \(chunkIdx + 1)/\(chunkCount) · \(segmentConfig.encoder.videoEncoder.rawValue) 編碼...",
                fps: currentRate(frames: processedInputFrames, since: overallStart),
                etaSeconds: estimateETA(done: processedInputFrames, total: totalFrames, since: overallStart)
            ))

            let segExt = (segmentConfig.encoder.outputContainer == .mkv) ? "mkv" : "mp4"
            let segFile = segmentsDir.appendingPathComponent(String(format: "seg_%04d.%@", chunkIdx, segExt))
            try await encodeFrameSequence(
                ffmpeg: ffmpeg,
                framePattern: currentDir.appendingPathComponent("frame_%08d.png").path,
                fps: srcFPS * Double(multiplier),
                targetOutputFPS: outputFPS,
                outputURL: segFile,
                config: segmentConfig,
                originalMetadata: metadata
            )
            segmentFiles.append(segFile)
            processedInputFrames += rawFrames.count
        }

        guard !segmentFiles.isEmpty else {
            concurrentSurroundTask?.cancel()
            throw PipelineError.outputNotCreated
        }

        // Stage D.5: Obtain Surround Audio Track (either await concurrent task or run sequentially now)
        var generatedSurroundTracks: [GeneratedSurroundTrack] = []
        if let runningTask = concurrentSurroundTask {
            onProgress(PipelineProgress(
                progress: 0.92,
                stage: "畫面已完成，等待同步 2TO\(config.surround.targetChannels.shortLabel) 環繞聲升混匯合...",
                fps: currentRate(frames: processedInputFrames, since: overallStart),
                etaSeconds: nil
            ))
            generatedSurroundTracks = try await runningTask.value
            concurrentSurroundTask = nil
        } else if shouldRunAudioPipeline {
            onProgress(PipelineProgress(
                progress: 0.92,
                stage: "列隊執行音訊 AI 超分 / 環繞升混 / FxSound 強化...",
                fps: currentRate(frames: processedInputFrames, since: overallStart),
                etaSeconds: nil
            ))
            generatedSurroundTracks = try await runSurroundUpmixForVideoTracks(
                inputURL: inputURL,
                workDir: workDir,
                finalOutputURL: outputURL,
                metadata: metadata,
                settings: config.surround,
                audioSR: config.audioSR,
                fxSound: config.fxSound,
                isConcurrentWithVideo: false,
                onLog: onLog
            )
        }

        // Stage E: Concatenate Segments + Remux MKV Multi-Audio / Surround Audio, Subtitles, Chapters & Metadata
        onProgress(PipelineProgress(
            progress: 0.96,
            stage: !generatedSurroundTracks.isEmpty
                ? "正在無損合併視訊並封裝 \(config.surround.targetChannels.shortLabel) 環繞聲、多聲軌與字幕..."
                : "正在無損合併分段並回封全部多聲軌與字幕...",
            fps: currentRate(frames: processedInputFrames, since: overallStart),
            etaSeconds: 2
        ))

        let concatListURL = workDir.appendingPathComponent("concat.txt")
        let concatText = segmentFiles
            .map { "file '\($0.path.replacingOccurrences(of: "'", with: "'\\''"))'" }
            .joined(separator: "\n")
        try concatText.write(to: concatListURL, atomically: true, encoding: .utf8)

        // Prefer MKVToolNix (mkvmerge) for final .mkv muxing when installed & enabled (native Matroska Cues, ASS fonts, chapters & DV preservation!)
        var muxedByMKVToolNix = false
        if outputURL.pathExtension.lowercased() == "mkv"
            && config.mkvToolNix.preferMKVToolNixMuxer
            && MKVToolNixMuxer.locateMKVMerge() != nil {
            let concatVideoURL = workDir.appendingPathComponent("video_concat.mkv")
            let concatVidRes = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: ["-y", "-v", "error", "-fflags", "+genpts", "-f", "concat", "-safe", "0", "-i", concatListURL.path, "-an", "-sn", "-c:v", "copy", concatVideoURL.path]
            )
            if concatVidRes.exitCode == 0, FileManager.default.fileExists(atPath: concatVideoURL.path) {
                let extraTracks: [MKVToolNixMuxer.AdditionalAudioTrack] = generatedSurroundTracks.enumerated().map { (k, tr) in
                    let srcInfo = metadata.audioTracks.first(where: { $0.audioIndex == tr.sourceAudioIndex })
                    let lang = srcInfo?.language ?? "und"
                    let baseTitle = (srcInfo?.title.isEmpty == false) ? srcInfo!.title : (lang.isEmpty || lang.lowercased() == "und" ? "Track #\(tr.sourceAudioIndex + 1)" : lang.uppercased())
                    let label = tr.customLabel ?? "OmniScale AI \(config.surround.targetChannels.shortLabel) Surround"
                    return MKVToolNixMuxer.AdditionalAudioTrack(
                        fileURL: tr.url,
                        language: lang,
                        trackName: "\(baseTitle) · \(label)",
                        isDefault: k == 0
                    )
                }
                let keepOrigAudio = config.svfi.preserveAudioAndSubtitles && metadata.audioStreamCount > 0 && (generatedSurroundTracks.isEmpty || config.surround.keepOriginalAudioTrack)
                let onlyTrack: Int? = (config.surround.multiAudioMode == .selectedTrackOnly && metadata.audioStreamCount > 1)
                    ? config.surround.selectedAudioTrackIndex : nil
                muxedByMKVToolNix = try await mkvMuxer.muxToMKV(
                    videoInputURL: concatVideoURL,
                    originalMediaURL: inputURL,
                    additionalAudioTracks: extraTracks,
                    outputMKVURL: outputURL,
                    settings: config.mkvToolNix,
                    keepOriginalAudio: keepOrigAudio,
                    keepOriginalSubtitles: config.svfi.preserveAudioAndSubtitles && metadata.subtitleStreamCount > 0,
                    selectedOriginalAudioStreamIndex: onlyTrack,
                    onLog: onLog
                )
            }
        }

        if !muxedByMKVToolNix {
            let remuxArgs = Self.buildMultiTrackRemuxArguments(
                videoInputArgs: ["-f", "concat", "-safe", "0", "-i", concatListURL.path],
                originalInputURL: inputURL,
                generatedSurroundTracks: generatedSurroundTracks,
                metadata: metadata,
                config: config,
                outputURL: outputURL
            )

            let remuxRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: remuxArgs)
            if remuxRes.exitCode != 0 {
                onLog("⚠️ 封裝回退：嘗試無字幕方式封裝視訊與多聲軌音訊...")
                var fbArgs = [
                    "-y",
                    "-f", "concat", "-safe", "0", "-i", concatListURL.path
                ]
                if !generatedSurroundTracks.isEmpty {
                    for tr in generatedSurroundTracks {
                        fbArgs += ["-i", tr.url.path]
                    }
                    fbArgs += ["-map", "0:v:0"]
                    for k in 0..<generatedSurroundTracks.count {
                        fbArgs += ["-map", "\(1 + k):a:0"]
                    }
                    fbArgs += ["-c:v", "copy", "-c:a", "copy", "-max_interleave_delta", "0"]
                } else {
                    fbArgs += ["-i", inputURL.path, "-map", "0:v:0", "-map", "1:a?", "-c:v", "copy", "-c:a", "copy", "-max_interleave_delta", "0"]
                }
                fbArgs.append(outputURL.path)
                let fallbackRes = try await ProcessRunner.run(executableURL: ffmpeg, arguments: fbArgs)
                guard fallbackRes.exitCode == 0 else {
                    throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-remux", code: fallbackRes.exitCode, stderr: fallbackRes.stderr)
                }
            }
        }

        let elapsed = max(0.01, Date().timeIntervalSince(overallStart))
        let avgFPS = Double(processedInputFrames) / elapsed
        onLog(String(format: "✅ 影片處理完成！輸出：%@（耗時 %.1f 秒，平均 %.2f 原始幀/秒）", outputURL.lastPathComponent, elapsed, avgFPS))
        onProgress(PipelineProgress(progress: 1.0, stage: "已完成", fps: avgFPS, etaSeconds: 0))
        return outputURL
    }

    // MARK: - Upscaler Engine Dispatch

    private func runUpscaler(
        inputPath: URL,
        outputPath: URL,
        isDirectory: Bool,
        config: ProcessingConfig,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        // Multi-Model Stacking Pipeline (runs Pass 1 -> Pass 2 seamlessly, cleaning temp mid-pass automatically!)
        if config.modelStack != .none && config.upscaleEngine != .none {
            let handled = try await runStackedUpscalerIfAvailable(
                inputPath: inputPath,
                outputPath: outputPath,
                isDirectory: isDirectory,
                config: config,
                onLog: onLog
            )
            if handled { return }
        }

        switch config.upscaleEngine {
        case .none:
            return

        case .realCUGAN:
            let status = engineManager.status(for: .realcugan)
            guard status.isInstalled, let exec = status.executableURL, let modelRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.realcugan)
            }

            // Two-Stage Pro 2x -> 2x Cascade for 4x: avoids mushy single-pass models-se 4x!
            if config.scaleFactor == 4 && config.realCUGANCascade4x {
                let proModelDir = modelRoot.appendingPathComponent(RealCUGANModel.modelsPro.rawValue)
                if FileManager.default.fileExists(atPath: proModelDir.path) {
                    let midWork = createWorkDir(prefix: "cugan_mid")
                    defer { try? FileManager.default.removeItem(at: midWork) }
                    let midTarget = isDirectory ? midWork.appendingPathComponent("pass1") : midWork.appendingPathComponent("pass1.png")
                    if isDirectory {
                        try FileManager.default.createDirectory(at: midTarget, withIntermediateDirectories: true)
                    }

                    let (_, _, pass1Noise) = normalizeRealCUGANParams(
                        model: .modelsPro,
                        scale: 2,
                        denoise: config.realCUGANDenoise
                    )
                    // Pass 1: Pro 2x with denoise to clean 480p compression blocks
                    var p1Args = [
                        "-i", inputPath.path,
                        "-o", midTarget.path,
                        "-n", "\(pass1Noise.rawValue)",
                        "-s", "2",
                        "-t", "\(config.tileSize)",
                        "-c", "\(config.realCUGANSyncGap)",
                        "-m", proModelDir.path,
                        "-j", config.threadSpec
                    ]
                    if isDirectory { p1Args += ["-f", "png"] }
                    let p1Res = try await ProcessRunner.run(
                        executableURL: exec,
                        arguments: p1Args,
                        currentDirectoryURL: exec.deletingLastPathComponent()
                    )
                    guard p1Res.exitCode == 0 else {
                        throw ProcessRunnerError.nonZeroExit(command: "realcugan-pass1", code: p1Res.exitCode, stderr: p1Res.stderr)
                    }

                    // Pass 2: Pro 2x with NO-DENOISE (-1) to reconstruct sharp ink lines without smearing!
                    let pass2Tile = config.tileSize == 0 ? 256 : config.tileSize
                    var p2Args = [
                        "-i", midTarget.path,
                        "-o", outputPath.path,
                        "-n", "-1",
                        "-s", "2",
                        "-t", "\(pass2Tile)",
                        "-c", "\(config.realCUGANSyncGap)",
                        "-m", proModelDir.path,
                        "-j", config.threadSpec
                    ]
                    if isDirectory { p2Args += ["-f", "png"] }
                    if config.ttaEnabled { p2Args.append("-x") }
                    let p2Res = try await ProcessRunner.run(
                        executableURL: exec,
                        arguments: p2Args,
                        currentDirectoryURL: exec.deletingLastPathComponent()
                    )
                    guard p2Res.exitCode == 0 else {
                        throw ProcessRunnerError.nonZeroExit(command: "realcugan-pass2", code: p2Res.exitCode, stderr: p2Res.stderr)
                    }
                    return
                }
            }

            // Standard single-pass Real-CUGAN (2x / 3x / fallback 4x)
            let (resolvedModel, resolvedScale, resolvedNoise) = normalizeRealCUGANParams(
                model: config.realCUGANModel,
                scale: config.scaleFactor,
                denoise: config.realCUGANDenoise
            )
            let modelDir = modelRoot.appendingPathComponent(resolvedModel.rawValue)

            var args = [
                "-i", inputPath.path,
                "-o", outputPath.path,
                "-n", "\(resolvedNoise.rawValue)",
                "-s", "\(resolvedScale)",
                "-t", "\(config.tileSize)",
                "-c", "\(config.realCUGANSyncGap)",
                "-m", modelDir.path,
                "-j", config.threadSpec
            ]
            if isDirectory { args += ["-f", "png"] }
            if config.ttaEnabled { args.append("-x") }

            let res = try await ProcessRunner.run(
                executableURL: exec,
                arguments: args,
                currentDirectoryURL: exec.deletingLastPathComponent()
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "realcugan-ncnn-vulkan", code: res.exitCode, stderr: res.stderr)
            }

        case .waifu2x:
            let status = engineManager.status(for: .waifu2x)
            guard status.isInstalled, let exec = status.executableURL, let modelRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.waifu2x)
            }

            let modelDir = modelRoot.appendingPathComponent(config.waifu2xModel.rawValue)
            // Waifu2x scales are powers of 2 (1, 2, 4, 8)
            let scale = config.scaleFactor == 3 ? 4 : max(1, config.scaleFactor)

            var args = [
                "-i", inputPath.path,
                "-o", outputPath.path,
                "-n", "\(config.waifu2xNoise)",
                "-s", "\(scale)",
                "-t", "\(config.tileSize)",
                "-m", modelDir.path,
                "-j", config.threadSpec
            ]
            if isDirectory { args += ["-f", "png"] }
            if config.ttaEnabled { args.append("-x") }

            let res = try await ProcessRunner.run(
                executableURL: exec,
                arguments: args,
                currentDirectoryURL: exec.deletingLastPathComponent()
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "waifu2x-ncnn-vulkan", code: res.exitCode, stderr: res.stderr)
            }

        case .realESRGAN:
            let status = engineManager.status(for: .realesrgan)
            guard status.isInstalled, let exec = status.executableURL, let modelRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.realesrgan)
            }

            let modelsDir = modelRoot.appendingPathComponent("models")
            let nativeScale: Int
            if config.realESRGANModel == .animeVideoV3 {
                nativeScale = min(4, max(2, config.scaleFactor))
            } else {
                // x4plus models ship as 4x in ncnn-vulkan release
                nativeScale = 4
            }

            var args = [
                "-i", inputPath.path,
                "-o", outputPath.path,
                "-s", "\(nativeScale)",
                "-t", "\(config.tileSize)",
                "-m", modelsDir.path,
                "-n", config.realESRGANModel.rawValue,
                "-j", config.threadSpec
            ]
            if isDirectory { args += ["-f", "png"] }
            if config.ttaEnabled { args.append("-x") }

            let res = try await ProcessRunner.run(
                executableURL: exec,
                arguments: args,
                currentDirectoryURL: exec.deletingLastPathComponent()
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "realesrgan-ncnn-vulkan", code: res.exitCode, stderr: res.stderr)
            }

        case .snowLeopardVision:
            let status = engineManager.status(for: .snowLeopardVision)
            let runtimeRoot = status.modelsDirectoryURL ?? engineManager.customModelsDirectory
            guard let bridgeScript = engineManager.slvBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("slv_mps_bridge.py")
            }
            let pythonExec = FFprobeService.locateBinary("python3") ?? URL(fileURLWithPath: "/usr/bin/python3")
            let slv = config.slv
            var args = [
                bridgeScript.path,
                "--runtime-dir", runtimeRoot.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--model", slv.model.rawValue,
                "--scale", "\(slv.model.nativeScale)",
                "--tile", "\(config.tileSize == 0 ? 256 : config.tileSize)"
            ]
            if slv.useCoreMLONNX { args.append("--coreml") }
            if slv.halfPrecisionFP16 { args.append("--fp16") }
            if let custom = slv.customWeightPath, !custom.isEmpty {
                args += ["--custom-weight", custom]
            }
            let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "slv_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .recaVSR:
            let status = engineManager.status(for: .recaVSR)
            guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.recaVSR)
            }
            guard let bridgeScript = engineManager.recaVSRBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("recavsr_mps_bridge.py")
            }
            let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
            let rc = config.recaVSR
            var args = [
                "-B",
                bridgeScript.path,
                "--runtime-dir", runtimeRoot.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--scale", "\(max(2, config.scaleFactor))",
                "--decoder", rc.decoderMode.rawValue,
                "--cache-budget", rc.cacheBudget.rawValue,
                "--block-frames", "\(rc.blockFrames)"
            ]
            if rc.recycledLatents { args.append("--recycled-latents") }
            if rc.useFP16 { args.append("--fp16") }
            if rc.colorFix { args.append("--color-fix") }
            if let customDir = rc.customWeightsDir, !customDir.isEmpty {
                args += ["--model-dir", customDir]
            }
            if let loraJSON = config.lora.serializedBridgeJSON() {
                args += ["--lora-json", loraJSON]
            }
            if let ffmpeg = ffprobe.ffmpegURL {
                args += ["--ffmpeg", ffmpeg.path]
            }
            let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "recavsr_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .relayVSR:
            let status = engineManager.status(for: .relayVSR)
            guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.relayVSR)
            }
            guard let bridgeScript = engineManager.relayVSRBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("relayvsr_mps_bridge.py")
            }
            let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
            let rv = config.relayVSR
            var args = [
                "-B",
                bridgeScript.path,
                "--runtime-dir", runtimeRoot.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--scale", "\(max(2, config.scaleFactor))",
                "--stride", "\(rv.relayStride)",
                "--memory-mode", rv.memoryMode.rawValue,
                "--tile-overlap", "\(rv.tileOverlap)"
            ]
            if isDirectory { args.append("--is-dir") }
            if rv.useFP16 { args.append("--fp16") }
            if rv.colorFix { args.append("--color-fix") }
            if let customDir = rv.customWeightsDir, !customDir.isEmpty {
                args += ["--weights-dir", customDir]
            }
            if let loraJSON = config.lora.serializedBridgeJSON() {
                args += ["--lora-json", loraJSON]
            }
            if let ffmpeg = ffprobe.ffmpegURL {
                args += ["--ffmpeg", ffmpeg.path]
            }
            let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "relayvsr_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .ltx:
            let status = engineManager.status(for: .ltx)
            guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.ltx)
            }
            guard let bridgeScript = engineManager.ltxBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("ltx_mps_bridge.py")
            }
            let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
            let lx = config.ltx
            var args = [
                "-B",
                bridgeScript.path,
                "--runtime-dir", runtimeRoot.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--pipeline-mode", lx.pipelineMode.rawValue,
                "--variant", lx.modelVariant.rawValue,
                "--scale", "\(max(1, config.scaleFactor))",
                "--steps", "\(lx.inferenceSteps)",
                "--guidance-scale", String(format: "%.2f", lx.guidanceScale),
                "--denoise-strength", String(format: "%.2f", lx.denoiseStrength),
                "--tile-pixels", "\(lx.tilePixels)",
                "--seed", "\(lx.seed)"
            ]
            if isDirectory { args.append("--is-dir") }
            if lx.enableSpatialTiling { args.append("--tile") }
            if lx.useHalfPrecision { args.append("--fp16") }
            if !lx.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                args += ["--prompt", lx.prompt]
            }
            if let det = lx.detailingLoRAPath, !det.isEmpty {
                args += ["--detailing-lora", det]
            }
            if let up = lx.spatialUpsamplerPath, !up.isEmpty {
                args += ["--spatial-upsampler", up]
            }
            if let customDir = lx.customWeightsDir, !customDir.isEmpty {
                args += ["--weights-dir", customDir]
            }
            if let loraJSON = config.lora.serializedBridgeJSON() {
                args += ["--lora-json", loraJSON]
            }
            if let ffmpeg = ffprobe.ffmpegURL {
                args += ["--ffmpeg", ffmpeg.path]
            }
            let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "ltx_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .flashVSR:
            let status = engineManager.status(for: .flashVSR)
            guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.flashVSR)
            }
            guard let bridgeScript = engineManager.flashVSRBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("flashvsr_mps_bridge.py")
            }
            let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
            let fv = config.flashVSR
            var args = [
                "-B",
                bridgeScript.path,
                "--runtime-dir", runtimeRoot.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--preset", fv.preset.rawValue,
                "--scale", "\(max(2, config.scaleFactor))",
                "--temporal-compression", "\(fv.temporalCompression)",
                "--decode-every", "\(fv.decodeEvery)"
            ]
            if fv.colorFix { args.append("--color-fix") }
            if let customDir = fv.customWeightsDir, !customDir.isEmpty {
                args += ["--model-dir", customDir]
            }
            if let loraJSON = config.lora.serializedBridgeJSON() {
                args += ["--lora-json", loraJSON]
            }
            if let ffmpeg = ffprobe.ffmpegURL {
                args += ["--ffmpeg", ffmpeg.path]
            }
            let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "flashvsr_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .nvidiaVFX:
            guard let bridgeScript = engineManager.nvidiaVFXBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("nvidia_vfx_bridge.py")
            }
            let pythonExec = FFprobeService.locateBinary("python3") ?? URL(fileURLWithPath: "/usr/bin/python3")
            let vfx = config.nvidiaVFX
            let effectiveScale = (vfx.effectMode == .artifactReductionOnly || vfx.effectMode == .denoiseHigh) ? 1 : max(1, config.scaleFactor)
            var args = [
                bridgeScript.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--mode", vfx.effectMode.rawValue,
                "--ar-mode", "\(vfx.artifactReductionLevel)",
                "--strength", String(format: "%.2f", vfx.strength),
                "--denoise-strength", String(format: "%.2f", vfx.denoiseStrength),
                "--scale", "\(effectiveScale)"
            ]
            if let ffmpeg = ffprobe.ffmpegURL {
                args += ["--ffmpeg", ffmpeg.path]
            }
            let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "nvidia_vfx_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .seedVR2:
            let status = engineManager.status(for: .seedvr2)
            guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
                throw EngineManagerError.engineNotInstalled(.seedvr2)
            }
            guard let bridgeScript = engineManager.seedVR2BridgeURL() else {
                throw ProcessRunnerError.executableNotFound("seedvr2_mps_bridge.py")
            }
            let pythonExec = FFprobeService.locateBinary("python3") ?? URL(fileURLWithPath: "/usr/bin/python3")
            let svr = config.seedVR2

            var args = [
                bridgeScript.path,
                "--runtime-dir", runtimeRoot.path,
                "--input", inputPath.path,
                "--output", outputPath.path,
                "--model", svr.model.rawValue,
                "--resolution", "\(svr.targetResolution)",
                "--batch-size", "\(SeedVR2Settings.normalizeBatchSize(isDirectory ? svr.batchSize : 1))",
                "--color-correction", svr.colorCorrection.rawValue,
                "--block-swap", "\(svr.blockSwapCount)",
                "--seed", "\(svr.seed)"
            ]
            if svr.vaeTiling {
                args.append("--vae-tiling")
            }
            if let customDir = svr.customWeightsDir, !customDir.isEmpty {
                args += ["--model-dir", customDir]
            }
            if let loraJSON = config.lora.serializedBridgeJSON() {
                args += ["--lora-json", loraJSON]
            }
            if let ffmpeg = ffprobe.ffmpegURL {
                args += ["--ffmpeg", ffmpeg.path]
            }

            let res = try await ProcessRunner.run(
                executableURL: pythonExec,
                arguments: args,
                onOutput: onLog
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "seedvr2_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }

        case .pytorchMPS:
            guard let modelPath = config.customModelPath, !modelPath.isEmpty else {
                throw PipelineError.customModelMissing
            }
            guard let bridgeScript = engineManager.pytorchMPSBridgeURL() else {
                throw ProcessRunnerError.executableNotFound("pytorch_mps_bridge.py")
            }
            let pythonExec = FFprobeService.locateBinary("python3") ?? URL(fileURLWithPath: "/usr/bin/python3")
            let res = try await ProcessRunner.run(
                executableURL: pythonExec,
                arguments: [
                    bridgeScript.path,
                    "--input", inputPath.path,
                    "--output", outputPath.path,
                    "--weights", modelPath,
                    "--scale", "\(config.scaleFactor)",
                    "--tile", "\(max(128, config.tileSize))"
                ],
                onOutput: onLog
            )
            guard res.exitCode == 0 else {
                throw ProcessRunnerError.nonZeroExit(command: "pytorch_mps_bridge", code: res.exitCode, stderr: res.stderr)
            }
        }
    }

    private func runStackedUpscalerIfAvailable(
        inputPath: URL,
        outputPath: URL,
        isDirectory: Bool,
        config: ProcessingConfig,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> Bool {
        let midWork = createWorkDir(prefix: "stack_mid")
        defer { try? FileManager.default.removeItem(at: midWork) }
        let midTarget = isDirectory ? midWork.appendingPathComponent("pass1") : midWork.appendingPathComponent("pass1.png")
        if isDirectory {
            try FileManager.default.createDirectory(at: midTarget, withIntermediateDirectories: true)
        }

        switch config.modelStack {
        case .none:
            return false

        case .crossSeriesAutoMix:
            // Cross-series auto-dispatcher: pick the strongest installed cross-project chain automatically
            if engineManager.status(for: .recaVSR).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                var fb = config
                fb.modelStack = .recaVSRThenESRGANAnime
                return try await runStackedUpscalerIfAvailable(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fb, onLog: onLog)
            } else if engineManager.status(for: .recaVSR).isInstalled && engineManager.status(for: .snowLeopardVision).isInstalled {
                var fb = config
                fb.modelStack = .recaVSRThenSLVSpan
                return try await runStackedUpscalerIfAvailable(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fb, onLog: onLog)
            } else if engineManager.status(for: .realcugan).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                var fb = config
                fb.modelStack = .celAnimeTripleRestore
                return try await runStackedUpscalerIfAvailable(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fb, onLog: onLog)
            } else if engineManager.status(for: .waifu2x).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                var fb = config
                fb.modelStack = .waifuDenoiseThenESRGANAnime
                return try await runStackedUpscalerIfAvailable(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fb, onLog: onLog)
            }
            return false

        case .recaVSRThenESRGANAnime:
            guard engineManager.status(for: .recaVSR).isInstalled,
                  engineManager.status(for: .realesrgan).isInstalled else {
                if engineManager.status(for: .realcugan).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                    var fb = config
                    fb.modelStack = .celAnimeTripleRestore
                    return try await runStackedUpscalerIfAvailable(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fb, onLog: onLog)
                }
                onLog("ℹ️ 跨系列 ReCaVSR + ESRGAN 疊加缺少 ReCaVSR 或 Real-ESRGAN，自動回退。")
                return false
            }
            let stage0Target = isDirectory ? midWork.appendingPathComponent("pass0_vfx") : midWork.appendingPathComponent("pass0_vfx.png")
            let stage2Target = isDirectory ? midWork.appendingPathComponent("pass2_esrgan8x") : midWork.appendingPathComponent("pass2_esrgan8x.png")
            if isDirectory {
                try FileManager.default.createDirectory(at: stage0Target, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: stage2Target, withIntermediateDirectories: true)
            }
            var pass0 = config
            pass0.modelStack = .none
            pass0.upscaleEngine = .nvidiaVFX
            pass0.nvidiaVFX.effectMode = .artifactReductionOnly
            pass0.nvidiaVFX.artifactReductionLevel = 1
            pass0.scaleFactor = 1

            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .recaVSR
            pass1.scaleFactor = 2

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .realESRGAN
            pass2.realESRGANModel = .x4plusAnime
            pass2.scaleFactor = 4

            onLog("🔗 [跨系列賽璐珞擴散鏈] NVIDIA VFX 去塊 → USTC ReCaVSR 流式擴散 2x (Recycled Latents) → Real-ESRGAN x4plus-anime 4x + 即時超採樣回 \(config.scaleFactor)x")
            try await runUpscaler(inputPath: inputPath, outputPath: stage0Target, isDirectory: isDirectory, config: pass0, onLog: onLog)
            try await runUpscaler(inputPath: stage0Target, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: stage2Target, isDirectory: isDirectory, config: pass2, onLog: onLog)
            try await supersampleDownscaleHalf(from: stage2Target, to: outputPath, isDirectory: isDirectory)
            return true

        case .recaVSRThenSLVSpan:
            guard engineManager.status(for: .recaVSR).isInstalled,
                  engineManager.status(for: .snowLeopardVision).isInstalled else {
                onLog("ℹ️ 跨系列 ReCaVSR + SLV SPAN 缺少 ReCaVSR 或 SLV，自動回退。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .recaVSR
            pass1.scaleFactor = 2

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .snowLeopardVision
            pass2.slv.model = .nomosUniSPAN2x
            pass2.scaleFactor = 2

            onLog("🔗 [跨系列雙劍合璧] 第 1 階：USTC ReCaVSR (FlashDecoder 2x) → 第 2 階：SLV NomosUni SPAN 2x 銳利收邊")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .cuganProThenReCaVSR:
            guard engineManager.status(for: .realcugan).isInstalled,
                  engineManager.status(for: .recaVSR).isInstalled else {
                onLog("ℹ️ 跨系列 Real-CUGAN + ReCaVSR 缺少其中之一，自動回退。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .realCUGAN
            pass1.realCUGANModel = .modelsPro
            pass1.realCUGANDenoise = .denoise3x
            pass1.realCUGANCascade4x = false
            pass1.scaleFactor = 2

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .recaVSR
            pass2.scaleFactor = 2

            onLog("🔗 [跨系列老番再生] 第 1 階：B站 Real-CUGAN Pro 2x 去塊淨化 → 第 2 階：USTC ReCaVSR 流式擴散 2x 細節再生")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .celAnimeAdaptiveHybrid:
            // When invoked directly (e.g. static image / animated image outside chunk router), pick best available cel stack
            if engineManager.status(for: .realcugan).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                var fallback = config
                fallback.modelStack = .celAnimeTripleRestore
                return try await runStackedUpscalerIfAvailable(
                    inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fallback, onLog: onLog
                )
            } else if engineManager.status(for: .waifu2x).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                var fallback = config
                fallback.modelStack = .waifuDenoiseThenESRGANAnime
                return try await runStackedUpscalerIfAvailable(
                    inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fallback, onLog: onLog
                )
            }
            return false

        case .celAnimeTripleRestore:
            guard engineManager.status(for: .realcugan).isInstalled,
                  engineManager.status(for: .realesrgan).isInstalled else {
                // Fallback gracefully to Waifu2x + ESRGAN or VFX + SLV if Real-CUGAN isn't installed
                if engineManager.status(for: .waifu2x).isInstalled && engineManager.status(for: .realesrgan).isInstalled {
                    var fb = config
                    fb.modelStack = .waifuDenoiseThenESRGANAnime
                    return try await runStackedUpscalerIfAvailable(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: fb, onLog: onLog)
                }
                onLog("ℹ️ 賽璐珞三階重塑缺少 Real-CUGAN 或 Real-ESRGAN，自動回退至單模型執行。")
                return false
            }
            let stage0Target = isDirectory ? midWork.appendingPathComponent("pass0_vfx") : midWork.appendingPathComponent("pass0_vfx.png")
            let stage2Target = isDirectory ? midWork.appendingPathComponent("pass2_esrgan8x") : midWork.appendingPathComponent("pass2_esrgan8x.png")
            if isDirectory {
                try FileManager.default.createDirectory(at: stage0Target, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: stage2Target, withIntermediateDirectories: true)
            }

            // Stage 0: NVIDIA VFX ArtifactReduction (1x) removes 480p H.264/MPEG mosquito noise & ringing before AI upscaling
            var pass0 = config
            pass0.modelStack = .none
            pass0.upscaleEngine = .nvidiaVFX
            pass0.nvidiaVFX.effectMode = .artifactReductionOnly
            pass0.nvidiaVFX.artifactReductionLevel = 1
            pass0.nvidiaVFX.denoiseStrength = max(0.22, config.nvidiaVFX.denoiseStrength)
            pass0.scaleFactor = 1

            // Stage 1: Real-CUGAN Pro 2x denoise2x/3x cleans flat cel paint without melting ink lines
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .realCUGAN
            pass1.realCUGANModel = .modelsPro
            pass1.realCUGANDenoise = .denoise3x
            pass1.realCUGANCascade4x = false
            pass1.scaleFactor = 2

            // Stage 2: Real-ESRGAN x4plus-anime 4x reconstructs razor-sharp cel ink lines (8x total)
            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .realESRGAN
            pass2.realESRGANModel = .x4plusAnime
            pass2.scaleFactor = 4
            pass2.tileSize = max(160, config.tileSize == 0 ? 256 : config.tileSize)

            onLog("🔗 [賽璐珞三階重塑] 第 1 階：NVIDIA VFX 去蚊噪去塊 → 第 2 階：Real-CUGAN Pro 2x 淨化色塊 → 第 3 階：Real-ESRGAN x4plus-anime 4x 強重建黑線 + 即時 Lanczos 超採樣回 \(config.scaleFactor)x")
            try await runUpscaler(inputPath: inputPath, outputPath: stage0Target, isDirectory: isDirectory, config: pass0, onLog: onLog)
            try await runUpscaler(inputPath: stage0Target, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: stage2Target, isDirectory: isDirectory, config: pass2, onLog: onLog)

            // Immediately Lanczos-supersample 8x -> target 4x (half W/H) BEFORE RIFE runs (4x faster RIFE + 75% less VRAM!)
            try await supersampleDownscaleHalf(from: stage2Target, to: outputPath, isDirectory: isDirectory)
            return true

        case .waifuDenoiseThenESRGANAnime:
            guard engineManager.status(for: .waifu2x).isInstalled,
                  engineManager.status(for: .realesrgan).isInstalled else {
                onLog("ℹ️ 雙模型疊加缺少 Waifu2x 或 Real-ESRGAN，自動回退至單模型執行。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .waifu2x
            pass1.waifu2xModel = .cunet
            pass1.waifu2xNoise = 2
            pass1.scaleFactor = 1 // Fast 1x pre-deblock at source resolution!

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .realESRGAN
            pass2.realESRGANModel = .x4plusAnime
            pass2.scaleFactor = 4

            onLog("🔗 [雙模型疊加] 第 1 階：Waifu2x CUnet 1x 預去壓縮塊 → 第 2 階：Real-ESRGAN x4plus-anime 4x 強重建黑線")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .cuganProThenESRGANSuperSample:
            guard engineManager.status(for: .realcugan).isInstalled,
                  engineManager.status(for: .realesrgan).isInstalled else {
                onLog("ℹ️ 雙模型超採樣疊加缺少 Real-CUGAN 或 Real-ESRGAN，自動回退至單模型執行。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .realCUGAN
            pass1.realCUGANModel = .modelsPro
            pass1.realCUGANDenoise = .denoise3x
            pass1.scaleFactor = 2

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .realESRGAN
            pass2.realESRGANModel = .x4plusAnime
            pass2.scaleFactor = 4
            pass2.tileSize = max(160, config.tileSize == 0 ? 256 : config.tileSize)

            let stage2Target = isDirectory ? midWork.appendingPathComponent("pass2_8x") : midWork.appendingPathComponent("pass2_8x.png")
            if isDirectory {
                try FileManager.default.createDirectory(at: stage2Target, withIntermediateDirectories: true)
            }
            onLog("🔗 [雙模型超採樣疊加] 第 1 階：Real-CUGAN Pro 2x 去塊 → 第 2 階：Real-ESRGAN x4plus-anime 4x → 即時超採樣至目標解析度")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: stage2Target, isDirectory: isDirectory, config: pass2, onLog: onLog)
            try await supersampleDownscaleHalf(from: stage2Target, to: outputPath, isDirectory: isDirectory)
            return true

        case .cuganProCascade:
            guard engineManager.status(for: .realcugan).isInstalled else { return false }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .realCUGAN
            pass1.realCUGANModel = .modelsPro
            pass1.realCUGANCascade4x = false
            pass1.scaleFactor = 2

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .realCUGAN
            pass2.realCUGANModel = .modelsPro
            pass2.realCUGANDenoise = .noDenoise
            pass2.realCUGANCascade4x = false
            pass2.scaleFactor = 2
            pass2.tileSize = config.tileSize == 0 ? 256 : config.tileSize

            onLog("🔗 [雙階 Pro 級聯] 第 1 階：Real-CUGAN Pro 2x 降噪 → 第 2 階：Real-CUGAN Pro 2x 無降噪銳化")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .waifuDenoiseThenSeedVR2:
            guard engineManager.status(for: .waifu2x).isInstalled,
                  engineManager.status(for: .seedvr2).isInstalled else {
                onLog("ℹ️ 雙模型擴散疊加缺少 Waifu2x 或 SeedVR2，自動回退至單模型執行。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .waifu2x
            pass1.waifu2xModel = .cunet
            pass1.waifu2xNoise = 2
            pass1.scaleFactor = 1

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .seedVR2

            onLog("🔗 [雙模型擴散疊加] 第 1 階：Waifu2x CUnet 1x 預降噪 → 第 2 階：SeedVR2 擴散紋理重建")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .vfxArtifactReductionThenSLV:
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .nvidiaVFX
            pass1.nvidiaVFX.effectMode = .artifactReductionOnly
            pass1.scaleFactor = 1

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .snowLeopardVision

            onLog("🔗 [雙模型疊加] 第 1 階：NVIDIA VFX 去塊降噪 (macOS Port) → 第 2 階：SLV \(pass2.slv.model.rawValue)")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .vfxDenoiseThenFlashVSR:
            guard engineManager.status(for: .flashVSR).isInstalled else {
                onLog("ℹ️ 雙模型流式擴散缺少 FlashVSR+，自動回退至單模型執行。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .nvidiaVFX
            pass1.nvidiaVFX.effectMode = .artifactReductionOnly
            pass1.scaleFactor = 1

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .flashVSR

            onLog("🔗 [雙模型流式擴散] 第 1 階：NVIDIA VFX 去塊 → 第 2 階：FlashVSR+ \(pass2.flashVSR.preset.rawValue)")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: outputPath, isDirectory: isDirectory, config: pass2, onLog: onLog)
            return true

        case .realesrganThenCodeFormer:
            guard engineManager.status(for: .codeFormer).isInstalled else {
                onLog("ℹ️ [實拍人臉鏈] 尚未安裝 CodeFormer，自動回退至單模型超分；可至「引擎與模型庫」一鍵安裝 CodeFormer。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            if engineManager.status(for: .realesrgan).isInstalled {
                pass1.upscaleEngine = .realESRGAN
                if config.upscaleEngine != .realESRGAN {
                    pass1.realESRGANModel = .x4plus
                }
            }
            var faceSettings = config.faceRestoration
            faceSettings.engine = .codeFormer
            faceSettings.codeFormerUpscale = 1
            faceSettings.codeFormerBackgroundUpsampler = false

            onLog("🔗 [跨系列實拍人臉鏈] 第 1 階：\(pass1.upscaleEngine.rawValue) \(pass1.scaleFactor)x 全畫面超分 → 第 2 階：CodeFormer (w=\(String(format: "%.2f", faceSettings.codeFormerFidelityWeight))) 碼本臉部精修")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runCodeFormerFaceRestore(
                inputPath: midTarget,
                outputPath: outputPath,
                isDirectory: isDirectory,
                settings: faceSettings,
                onLog: onLog
            )
            return true

        case .seedvr2ThenSVFR:
            guard engineManager.status(for: .svfr).isInstalled else {
                onLog("ℹ️ [電影級時序人臉鏈] 尚未安裝 SVFR，自動回退至單模型超分；可至「引擎與模型庫」一鍵安裝 SVFR。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            if engineManager.status(for: .seedvr2).isInstalled {
                pass1.upscaleEngine = .seedVR2
            } else if engineManager.status(for: .recaVSR).isInstalled {
                pass1.upscaleEngine = .recaVSR
            } else if engineManager.status(for: .realesrgan).isInstalled {
                pass1.upscaleEngine = .realESRGAN
                pass1.realESRGANModel = .x4plus
            }
            var faceSettings = config.faceRestoration
            faceSettings.engine = .svfr

            onLog("🔗 [電影級時序人臉鏈] 第 1 階：\(pass1.upscaleEngine.rawValue) 全畫面紋理超分 → 第 2 階：SVFR (CVPR 2025 · task=\(faceSettings.svfrTaskMode.rawValue)) 時序人臉擴散修復")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runSVFRFaceRestore(
                inputPath: midTarget,
                outputPath: outputPath,
                isDirectory: isDirectory,
                fps: 24.0,
                settings: faceSettings,
                lora: config.lora,
                onLog: onLog
            )
            return true

        case .relayVSRThenESRGANAnime:
            guard engineManager.status(for: .relayVSR).isInstalled,
                  engineManager.status(for: .realesrgan).isInstalled else {
                onLog("ℹ️ [跨系列接力超分鏈] 缺少 RelayVSR 或 Real-ESRGAN，自動回退至單模型執行。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .relayVSR
            pass1.scaleFactor = 2

            var pass2 = config
            pass2.modelStack = .none
            pass2.upscaleEngine = .realESRGAN
            pass2.realESRGANModel = .x4plusAnime
            pass2.scaleFactor = 4

            let stage2Target = isDirectory ? midWork.appendingPathComponent("pass2_relay_esrgan") : midWork.appendingPathComponent("pass2_relay_esrgan.png")
            if isDirectory {
                try FileManager.default.createDirectory(at: stage2Target, withIntermediateDirectories: true)
            }
            onLog("🔗 [跨系列接力超分鏈] 第 1 階：RelayVSR (stride=\(pass1.relayVSR.relayStride)) 稀疏關鍵幀接力擴散 → 第 2 階：Real-ESRGAN x4plus-anime 黑線收邊 + 超採樣")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            try await runUpscaler(inputPath: midTarget, outputPath: stage2Target, isDirectory: isDirectory, config: pass2, onLog: onLog)
            try await supersampleDownscaleHalf(from: stage2Target, to: outputPath, isDirectory: isDirectory)
            return true

        case .ltxICLoRAThenCodeFormer:
            guard engineManager.status(for: .ltx).isInstalled else {
                onLog("ℹ️ [LTX IC-LoRA 人像鏈] 尚未安裝 LTX (Lightricks/LTX-2)，自動回退至單模型執行。")
                return false
            }
            var pass1 = config
            pass1.modelStack = .none
            pass1.upscaleEngine = .ltx
            let hasCodeFormer = engineManager.status(for: .codeFormer).isInstalled
            let hasSVFR = engineManager.status(for: .svfr).isInstalled
            if !hasCodeFormer && !hasSVFR {
                onLog("ℹ️ [LTX IC-LoRA 人像鏈] 尚未安裝 CodeFormer / SVFR，僅執行 LTX 空間超分精修。")
                try await runUpscaler(inputPath: inputPath, outputPath: outputPath, isDirectory: isDirectory, config: pass1, onLog: onLog)
                return true
            }
            var faceSettings = config.faceRestoration
            faceSettings.codeFormerUpscale = 1
            faceSettings.codeFormerBackgroundUpsampler = false
            onLog("🔗 [LTX IC-LoRA 人像鏈] 第 1 階：LTX \(pass1.ltx.pipelineMode.rawValue) 空間超分精修 → 第 2 階：\(hasCodeFormer ? "CodeFormer" : "SVFR") 人臉精修")
            try await runUpscaler(inputPath: inputPath, outputPath: midTarget, isDirectory: isDirectory, config: pass1, onLog: onLog)
            if hasCodeFormer {
                try await runCodeFormerFaceRestore(
                    inputPath: midTarget,
                    outputPath: outputPath,
                    isDirectory: isDirectory,
                    settings: faceSettings,
                    onLog: onLog
                )
            } else {
                try await runSVFRFaceRestore(
                    inputPath: midTarget,
                    outputPath: outputPath,
                    isDirectory: isDirectory,
                    fps: 24.0,
                    settings: faceSettings,
                    lora: config.lora,
                    onLog: onLog
                )
            }
            return true
        }
    }

    // MARK: - Face Restoration Stage (SVFR CVPR 2025 & CodeFormer NeurIPS 2022)

    private func resolveMPSPythonExecutable(in runtimeRoot: URL) -> URL {
        for rel in [".venv/bin/python3", "venv/bin/python3", ".venv/bin/python", "venv/bin/python"] {
            let candidate = runtimeRoot.appendingPathComponent(rel)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return FFprobeService.locateBinary("python3") ?? URL(fileURLWithPath: "/usr/bin/python3")
    }

    /// Executes the configured Face Restoration engine (SVFR or CodeFormer) on a single image or frame directory.
    /// Returns `true` when restoration ran and wrote `outputPath`.
    private func runFaceRestorationIfEnabled(
        inputPath: URL,
        outputPath: URL,
        isDirectory: Bool,
        fps: Double,
        config: ProcessingConfig,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> Bool {
        let fr = config.faceRestoration
        guard fr.isEnabled else { return false }

        let chosenEngine: FaceRestorationEngine
        switch fr.engine {
        case .none:
            return false
        case .codeFormer:
            chosenEngine = .codeFormer
        case .svfr:
            chosenEngine = .svfr
        case .auto:
            let hasSVFR = engineManager.status(for: .svfr).isInstalled
            let hasCodeFormer = engineManager.status(for: .codeFormer).isInstalled
            if isDirectory {
                if hasSVFR {
                    chosenEngine = .svfr
                } else if hasCodeFormer {
                    chosenEngine = .codeFormer
                } else {
                    throw EngineManagerError.engineNotInstalled(.svfr)
                }
            } else {
                if hasCodeFormer {
                    chosenEngine = .codeFormer
                } else if hasSVFR {
                    chosenEngine = .svfr
                } else {
                    throw EngineManagerError.engineNotInstalled(.codeFormer)
                }
            }
        }

        switch chosenEngine {
        case .codeFormer:
            try await runCodeFormerFaceRestore(
                inputPath: inputPath,
                outputPath: outputPath,
                isDirectory: isDirectory,
                settings: fr,
                onLog: onLog
            )
            return true
        case .svfr:
            try await runSVFRFaceRestore(
                inputPath: inputPath,
                outputPath: outputPath,
                isDirectory: isDirectory,
                fps: fps,
                settings: fr,
                lora: config.lora,
                onLog: onLog
            )
            return true
        case .none, .auto:
            return false
        }
    }

    private func runCodeFormerFaceRestore(
        inputPath: URL,
        outputPath: URL,
        isDirectory: Bool,
        settings: FaceRestorationSettings,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        let status = engineManager.status(for: .codeFormer)
        guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
            throw EngineManagerError.engineNotInstalled(.codeFormer)
        }
        guard let bridgeScript = engineManager.codeFormerBridgeURL() else {
            throw ProcessRunnerError.executableNotFound("codeformer_mps_bridge.py")
        }
        let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
        var args = [
            "-B",
            bridgeScript.path,
            "--runtime-dir", runtimeRoot.path,
            "--input", inputPath.path,
            "--output", outputPath.path,
            "--fidelity", String(format: "%.2f", settings.codeFormerFidelityWeight),
            "--upscale", "\(settings.codeFormerUpscale)",
            "--detector", settings.codeFormerDetector.rawValue
        ]
        if isDirectory { args.append("--is-dir") }
        if settings.codeFormerFaceUpsample { args.append("--face-upsample") }
        if settings.codeFormerBackgroundUpsampler { args.append("--bg-upsampler") }
        if settings.codeFormerOnlyCenterFace { args.append("--only-center-face") }
        if settings.codeFormerHasAligned { args.append("--has-aligned") }
        if let customDir = settings.customWeightsDir, !customDir.isEmpty {
            args += ["--weights-dir", customDir]
        }
        let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
        guard res.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "codeformer_mps_bridge", code: res.exitCode, stderr: res.stderr)
        }
    }

    private func runSVFRFaceRestore(
        inputPath: URL,
        outputPath: URL,
        isDirectory: Bool,
        fps: Double,
        settings: FaceRestorationSettings,
        lora: LoRASettings = LoRASettings(),
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        let status = engineManager.status(for: .svfr)
        guard status.isInstalled, let runtimeRoot = status.modelsDirectoryURL else {
            throw EngineManagerError.engineNotInstalled(.svfr)
        }
        guard let bridgeScript = engineManager.svfrBridgeURL() else {
            throw ProcessRunnerError.executableNotFound("svfr_mps_bridge.py")
        }
        let pythonExec = resolveMPSPythonExecutable(in: runtimeRoot)
        var args = [
            "-B",
            bridgeScript.path,
            "--runtime-dir", runtimeRoot.path,
            "--input", inputPath.path,
            "--output", outputPath.path,
            "--task-ids", settings.svfrTaskMode.rawValue,
            "--steps", "\(settings.svfrInferenceSteps)",
            "--overlap", "\(settings.svfrOverlapFrames)",
            "--guidance-scale", String(format: "%.2f", settings.svfrGuidanceScale),
            "--seed", "\(settings.svfrSeed)",
            "--fps", String(format: "%.4f", max(1.0, fps))
        ]
        if isDirectory { args.append("--is-dir") }
        if settings.svfrCropFaceRegion { args.append("--crop-face-region") }
        if settings.svfrUseFP16 { args.append("--fp16") }
        if let mask = settings.svfrMaskPath, !mask.isEmpty {
            args += ["--mask-path", mask]
        }
        if let customDir = settings.customWeightsDir, !customDir.isEmpty {
            args += ["--weights-dir", customDir]
        }
        if let loraJSON = lora.serializedBridgeJSON() {
            args += ["--lora-json", loraJSON]
        }
        if let ffmpeg = ffprobe.ffmpegURL {
            args += ["--ffmpeg", ffmpeg.path]
        }
        let res = try await ProcessRunner.run(executableURL: pythonExec, arguments: args, onOutput: onLog)
        guard res.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "svfr_mps_bridge", code: res.exitCode, stderr: res.stderr)
        }
    }

    /// Ensures Real-CUGAN (model, scale, denoise) always maps to a valid weight file bundled in nihui's release.
    public func normalizeRealCUGANParams(
        model: RealCUGANModel,
        scale: Int,
        denoise: RealCUGANDenoise
    ) -> (RealCUGANModel, Int, RealCUGANDenoise) {
        let clampedScale = min(4, max(2, scale))
        switch model {
        case .modelsNose:
            return (.modelsNose, 2, .conservative)
        case .modelsPro:
            if clampedScale == 4 {
                // models-pro only provides 2x & 3x; automatically use models-se for 4x
                let validNoise: RealCUGANDenoise = (denoise == .denoise1x || denoise == .denoise2x) ? .denoise3x : denoise
                return (.modelsSE, 4, validNoise)
            }
            let validNoise: RealCUGANDenoise
            switch denoise {
            case .noDenoise: validNoise = .noDenoise
            case .conservative: validNoise = .conservative
            case .denoise1x: validNoise = .conservative
            case .denoise2x, .denoise3x: validNoise = .denoise3x
            }
            return (.modelsPro, clampedScale, validNoise)
        case .modelsSE:
            if clampedScale == 2 {
                return (.modelsSE, 2, denoise)
            } else {
                let validNoise: RealCUGANDenoise = (denoise == .denoise1x || denoise == .denoise2x) ? .denoise3x : denoise
                return (.modelsSE, clampedScale, validNoise)
            }
        }
    }

    // MARK: - FFmpeg Video Encoding

    private func encodeFrameSequence(
        ffmpeg: URL,
        framePattern: String,
        fps: Double,
        targetOutputFPS: Double? = nil,
        outputURL: URL,
        config: ProcessingConfig,
        originalMetadata: MediaMetadata
    ) async throws {
        var args = [
            "-y",
            "-framerate", String(format: "%.6f", fps),
            "-i", framePattern
        ]

        let enc = config.encoder
        let isMKV = outputURL.pathExtension.lowercased() == "mkv"
        let outScale = (config.upscaleEngine == .none) ? 1 : max(1, config.scaleFactor)
        let estOutW = max(2, ((originalMetadata.width > 0 ? originalMetadata.width * outScale : 1920) / 2) * 2)
        let estOutH = max(2, ((originalMetadata.height > 0 ? originalMetadata.height * outScale : 1080) / 2) * 2)
        let effectiveFPS = targetOutputFPS ?? fps
        let vbr = enc.resolvedVBRBitratesKbps(outputWidth: max(640, estOutW), outputHeight: max(360, estOutH), outputFPS: effectiveFPS)

        // HDR10 requires 10-bit HEVC (auto-promote H.264/ProRes to HEVC Main10 when chaining SDR->HDR10->Dolby Vision 8.1)
        let hdrActive = config.hdr.enabled
        let forceHEVCForDV = hdrActive && config.hdr.hdrToDolbyVision.enabled
        let effectiveEncoder: VideoEncoder
        if hdrActive && (enc.videoEncoder == .h264VideoToolbox || enc.videoEncoder == .libx264) {
            effectiveEncoder = (enc.videoEncoder == .h264VideoToolbox) ? .hevcVideoToolbox : .libx265
        } else if forceHEVCForDV && enc.videoEncoder == .prores {
            effectiveEncoder = .hevcVideoToolbox
        } else {
            effectiveEncoder = enc.videoEncoder
        }
        let useTenBit = enc.tenBitEnabled || hdrActive
        let hdrPixFmt: String = (effectiveEncoder == .hevcVideoToolbox) ? "p010le" : (effectiveEncoder == .prores ? "yuv422p10le" : "yuv420p10le")

        // Build video filter chain (scale/supersample adjust, anti-blur CAS sharpening, even dims, target FPS, optional SDR2HDR10)
        var vfParts: [String] = []
        let needsSupersampleDownscale = (config.modelStack == .cuganProThenESRGANSuperSample
                || config.modelStack == .celAnimeTripleRestore
                || config.modelStack == .recaVSRThenESRGANAnime)
            || (config.upscaleEngine == .realESRGAN && config.realESRGANModel != .animeVideoV3 && config.scaleFactor < 4)
        if needsSupersampleDownscale && originalMetadata.width > 0 && originalMetadata.height > 0 {
            let targetW = (originalMetadata.width * max(1, config.scaleFactor) / 2) * 2
            let targetH = (originalMetadata.height * max(1, config.scaleFactor) / 2) * 2
            vfParts.append("scale=\(targetW):\(targetH):flags=lanczos")
        } else if !hdrActive {
            vfParts.append("pad=ceil(iw/2)*2:ceil(ih/2)*2")
        }
        if let sharpFilter = config.sharpnessMode.ffmpegFilter {
            vfParts.append(sharpFilter)
        }
        if let outFPS = targetOutputFPS, abs(outFPS - fps) > 0.1 {
            vfParts.append(String(format: "fps=%.4f", outFPS))
        }

        if hdrActive {
            let hdrSpec = try hdrEngine.buildFilterSpec(
                settings: config.hdr,
                preFilters: vfParts,
                outputWidth: estOutW,
                outputHeight: estOutH,
                outputPixFmt: hdrPixFmt
            )
            if hdrSpec.isComplexGraph, let outLabel = hdrSpec.outputStreamLabel {
                args += ["-filter_complex", hdrSpec.filterArgument, "-map", outLabel]
            } else {
                args += ["-vf", hdrSpec.filterArgument]
            }
        } else if !vfParts.isEmpty {
            args += ["-vf", vfParts.joined(separator: ",")]
        }

        switch effectiveEncoder {
        case .hevcVideoToolbox:
            let q = max(20, min(95, enc.quality))
            args += [
                "-c:v", "hevc_videotoolbox",
                "-allow_sw", "1",
                "-pix_fmt", useTenBit ? "p010le" : "yuv420p"
            ]
            if enc.rateControlMode == .vbr {
                // True constrained VBR output (target bitrate + 1.75x peak headroom)
                args += [
                    "-b:v", "\(vbr.target)k",
                    "-maxrate", "\(vbr.maxrate)k",
                    "-bufsize", "\(vbr.bufsize)k"
                ]
            } else {
                args += ["-q:v", "\(q)"]
            }
            if useTenBit {
                args += ["-profile:v", "main10"]
            }
            if hdrActive {
                args += [
                    "-color_primaries", "bt2020",
                    "-color_trc", "smpte2084",
                    "-colorspace", "bt2020nc",
                    "-color_range", "tv",
                    "-bsf:v", "hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9:video_full_range_flag=0"
                ]
            }
            if !isMKV { args += ["-tag:v", "hvc1"] }
        case .h264VideoToolbox:
            let q = max(20, min(95, enc.quality))
            args += [
                "-c:v", "h264_videotoolbox",
                "-allow_sw", "1",
                "-pix_fmt", "yuv420p"
            ]
            if enc.rateControlMode == .vbr {
                args += [
                    "-b:v", "\(vbr.target)k",
                    "-maxrate", "\(vbr.maxrate)k",
                    "-bufsize", "\(vbr.bufsize)k"
                ]
            } else {
                args += ["-q:v", "\(q)"]
            }
        case .libx265:
            let crf = max(12, min(28, 32 - Int(Double(enc.quality) * 0.2)))
            args += [
                "-c:v", "libx265",
                "-crf", "\(crf)",
                "-preset", "fast",
                "-pix_fmt", useTenBit ? "yuv420p10le" : "yuv420p"
            ]
            if enc.rateControlMode == .vbr {
                args += ["-maxrate", "\(vbr.maxrate)k", "-bufsize", "\(vbr.bufsize)k"]
            }
            if hdrActive {
                let md = hdrEngine.masteringDisplayString(for: config.hdr)
                let cll = hdrEngine.contentLightLevelString(for: config.hdr)
                args += [
                    "-color_primaries", "bt2020",
                    "-color_trc", "smpte2084",
                    "-colorspace", "bt2020nc",
                    "-color_range", "tv",
                    "-x265-params", "hdr-opt=1:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:master-display=\(md):max-cll=\(cll)"
                ]
            }
            if !isMKV { args += ["-tag:v", "hvc1"] }
        case .libx264:
            let crf = max(12, min(28, 32 - Int(Double(enc.quality) * 0.2)))
            args += [
                "-c:v", "libx264",
                "-crf", "\(crf)",
                "-preset", "fast",
                "-pix_fmt", "yuv420p"
            ]
            if enc.rateControlMode == .vbr {
                args += ["-maxrate", "\(vbr.maxrate)k", "-bufsize", "\(vbr.bufsize)k"]
            }
        case .prores:
            args += [
                "-c:v", "prores_ks",
                "-profile:v", "3",
                "-pix_fmt", "yuv422p10le"
            ]
            if hdrActive {
                args += [
                    "-color_primaries", "bt2020",
                    "-color_trc", "smpte2084",
                    "-colorspace", "bt2020nc",
                    "-color_range", "tv"
                ]
            }
        }

        args.append(outputURL.path)

        let res = try await ProcessRunner.run(executableURL: ffmpeg, arguments: args)
        guard res.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(command: "ffmpeg-encode", code: res.exitCode, stderr: res.stderr)
        }
    }

    // MARK: - Per-Segment Adaptive Multi-Model Router & Fast Supersample Downscaler

    /// Samples up to 3 representative frames in a decoded video chunk (<15ms on CPU) and routes that segment
    /// to the optimal single-model or multi-model restoration chain:
    /// - Clean/sharp cel segment -> fast single crisp model (~2x faster, prevents over-smoothing!)
    /// - Moderate compression -> dual-model stack (Waifu2x 1x or VFX -> Real-ESRGAN x4plus-anime)
    /// - Heavily blurry/blocky/noisy cel segment -> triple cel restoration (VFX -> CUGAN Pro 2x -> ESRGAN 4x + supersample)
    public func resolveSegmentAdaptiveConfig(
        baseConfig: ProcessingConfig,
        chunkFrames: [URL],
        chunkIndex: Int,
        chunkCount: Int
    ) -> (config: ProcessingConfig, logNote: String?) {
        guard !chunkFrames.isEmpty,
              baseConfig.modelStack == .crossSeriesAutoMix || baseConfig.modelStack == .celAnimeAdaptiveHybrid else {
            return (baseConfig, nil)
        }

        // Only dynamically re-route when user chose Cel-Adaptive Hybrid or adaptive routing on 2D/480p-style stacks
        let sampleIndices: [Int]
        if chunkFrames.count >= 3 {
            sampleIndices = [0, chunkFrames.count / 2, chunkFrames.count - 1]
        } else {
            sampleIndices = Array(0..<chunkFrames.count)
        }

        var metrics: [FrameSpatialMetrics] = []
        for i in sampleIndices {
            if let img = FrameMetricsEngine.loadCGImage(from: chunkFrames[i]) {
                metrics.append(FrameMetricsEngine.analyzeSpatialMetrics(image: img))
            }
        }
        guard !metrics.isEmpty else { return (baseConfig, nil) }

        let avgSharp = metrics.map(\.sharpnessScore).reduce(0, +) / Double(metrics.count)
        let avgCelCrisp = metrics.map(\.celLineCrispness).reduce(0, +) / Double(metrics.count)
        let avgBlock = metrics.map(\.blockinessScore).reduce(0, +) / Double(metrics.count)
        let avgNoise = metrics.map(\.noiseScore).reduce(0, +) / Double(metrics.count)
        let avgFlat = metrics.map(\.flatRegionRatio).reduce(0, +) / Double(metrics.count)

        let hasESRGAN = engineManager.status(for: .realesrgan).isInstalled
        let hasCugan = engineManager.status(for: .realcugan).isInstalled
        let hasWaifu = engineManager.status(for: .waifu2x).isInstalled
        let hasSLV = engineManager.status(for: .snowLeopardVision).isInstalled
        let hasReCaVSR = engineManager.status(for: .recaVSR).isInstalled

        var seg = baseConfig

        // Classify segment severity
        let isCleanSharpSegment = avgBlock < 20.0 && avgNoise < 18.0 && avgCelCrisp >= 52.0 && avgSharp >= 44.0
        let isSevereBlurryOrNoisySegment = avgBlock >= 36.0 || avgNoise >= 30.0 || avgCelCrisp < 38.0 || avgSharp < 36.0

        if isCleanSharpSegment {
            // Fast Crisp Single-Model Lane: 2x-3x faster on clean cel dialogue / close-up segments & zero over-smoothing!
            seg.modelStack = .none
            if hasSLV && (baseConfig.upscaleEngine == .snowLeopardVision || baseConfig.modelStack == .crossSeriesAutoMix) {
                seg.upscaleEngine = .snowLeopardVision
                seg.slv.model = .animeJaNaiSPAN4x
            } else if hasESRGAN {
                seg.upscaleEngine = .realESRGAN
                seg.realESRGANModel = .x4plusAnime
            } else if hasCugan {
                seg.upscaleEngine = .realCUGAN
                seg.realCUGANModel = .modelsPro
                seg.realCUGANDenoise = .conservative
            }
            seg.sharpnessMode = avgCelCrisp >= 66.0 ? .natural : .animeLineCrisp
            return (
                seg,
                String(
                    format: "🎯 分段 %d/%d [乾淨賽璐珞段 · 銳度 %.0f/線稿 %.0f/塊 %.0f] → 跨系列極速單模 (%@) 提速並保留原生線條",
                    chunkIndex + 1, chunkCount, avgSharp, avgCelCrisp, avgBlock, seg.upscaleEngine.rawValue
                )
            )
        } else if isSevereBlurryOrNoisySegment {
            // Heavy Cross-Series Restoration Lane: bring in ReCaVSR diffusion or VFX + CUGAN Pro + ESRGAN triple stack!
            if hasReCaVSR && hasESRGAN && baseConfig.scaleFactor >= 3 {
                seg.upscaleEngine = .recaVSR
                seg.modelStack = .recaVSRThenESRGANAnime
                seg.sharpnessMode = .celLineRestore
            } else if hasReCaVSR && hasSLV && baseConfig.scaleFactor >= 3 {
                seg.upscaleEngine = .recaVSR
                seg.modelStack = .recaVSRThenSLVSpan
                seg.sharpnessMode = .celLineRestore
            } else if hasCugan && hasESRGAN && baseConfig.scaleFactor >= 3 {
                seg.upscaleEngine = .realESRGAN
                seg.realESRGANModel = .x4plusAnime
                seg.modelStack = .celAnimeTripleRestore
                seg.sharpnessMode = .celLineRestore
            } else if hasWaifu && hasESRGAN {
                seg.upscaleEngine = .realESRGAN
                seg.realESRGANModel = .x4plusAnime
                seg.modelStack = .waifuDenoiseThenESRGANAnime
                seg.sharpnessMode = .celLineRestore
            } else if hasSLV {
                seg.upscaleEngine = .snowLeopardVision
                seg.slv.model = .animeJaNaiSPAN4x
                seg.modelStack = .vfxArtifactReductionThenSLV
                seg.sharpnessMode = .celLineRestore
            } else {
                seg.modelStack = .none
                seg.sharpnessMode = .strongRestore
            }
            return (
                seg,
                String(
                    format: "🎯 分段 %d/%d [糊噪/複雜背景段 · 銳度 %.0f/線稿 %.0f/塊 %.0f/平塗 %.0f%%] → 跨系列深度重塑 (%@)",
                    chunkIndex + 1, chunkCount, avgSharp, avgCelCrisp, avgBlock, avgFlat * 100, seg.modelStack.shortLabel
                )
            )
        } else {
            // Balanced Dual-Model Lane
            if hasWaifu && hasESRGAN {
                seg.upscaleEngine = .realESRGAN
                seg.realESRGANModel = .x4plusAnime
                seg.modelStack = .waifuDenoiseThenESRGANAnime
                seg.sharpnessMode = .celLineRestore
            } else if hasESRGAN {
                seg.upscaleEngine = .realESRGAN
                seg.realESRGANModel = .x4plusAnime
                seg.modelStack = .none
                seg.sharpnessMode = .celLineRestore
            } else if hasCugan {
                seg.upscaleEngine = .realCUGAN
                seg.realCUGANModel = .modelsPro
                seg.realCUGANDenoise = avgBlock >= 26 ? .denoise2x : .denoise1x
                seg.modelStack = .cuganProCascade
                seg.sharpnessMode = .celLineRestore
            }
            return (
                seg,
                String(
                    format: "🎯 分段 %d/%d [標準賽璐珞段 · 銳度 %.0f/線稿 %.0f/塊 %.0f] → 均衡修復 (%@)",
                    chunkIndex + 1, chunkCount, avgSharp, avgCelCrisp, avgBlock,
                    seg.modelStack == .none ? seg.upscaleEngine.rawValue : seg.modelStack.shortLabel
                )
            )
        }
    }

    /// Immediately downscales 8x supersampled frames (2x -> 4x) to 4x (half W/H) via Lanczos with fast uncompressed PNG
    /// so downstream RIFE interpolation operates at 4x instead of 8x (4x faster RIFE + 75% less GPU memory!).
    private func supersampleDownscaleHalf(from source: URL, to destination: URL, isDirectory: Bool) async throws {
        guard let ffmpeg = ffprobe.ffmpegURL else {
            if isDirectory {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: source, to: destination)
            } else {
                try moveReplacing(from: source, to: destination)
            }
            return
        }

        if isDirectory {
            try normalizeSequentialPNGs(in: source)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let res = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y",
                    "-i", source.appendingPathComponent("frame_%08d.png").path,
                    "-vf", "scale=trunc(iw/4)*2:trunc(ih/4)*2:flags=lanczos",
                    "-compression_level", "0",
                    destination.appendingPathComponent("frame_%08d.png").path
                ]
            )
            if res.exitCode != 0 {
                // Safe fallback: move frames directly and let encodeFrameSequence downscale
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: source, to: destination)
            }
        } else {
            let res = try await ProcessRunner.run(
                executableURL: ffmpeg,
                arguments: [
                    "-y", "-i", source.path,
                    "-vf", "scale=trunc(iw/4)*2:trunc(ih/4)*2:flags=lanczos",
                    "-compression_level", "0",
                    destination.path
                ]
            )
            if res.exitCode != 0 {
                try moveReplacing(from: source, to: destination)
            }
        }
    }

    // MARK: - Helpers

    private func adjustScaleIfNeeded(
        imageURL: URL,
        workDir: URL,
        originalWidth: Int?,
        config: ProcessingConfig
    ) async throws -> URL {
        guard config.upscaleEngine == .realESRGAN,
              config.realESRGANModel != .animeVideoV3,
              config.scaleFactor < 4,
              let ffmpeg = ffprobe.ffmpegURL else {
            return imageURL
        }
        let ratio = Double(config.scaleFactor) / 4.0
        let resized = workDir.appendingPathComponent("resized.png")
        let res = try await ProcessRunner.run(
            executableURL: ffmpeg,
            arguments: [
                "-y", "-i", imageURL.path,
                "-vf", String(format: "scale=trunc(iw*%.4f):trunc(ih*%.4f):flags=lanczos", ratio, ratio),
                resized.path
            ]
        )
        return (res.exitCode == 0 && FileManager.default.fileExists(atPath: resized.path)) ? resized : imageURL
    }

    public func buildOutputURL(for inputURL: URL, mediaType: MediaType, config: ProcessingConfig) -> URL {
        let baseName = inputURL.deletingPathExtension().lastPathComponent
        let parentDir: URL
        if let customOut = config.outputDirectoryPath, !customOut.isEmpty {
            parentDir = URL(fileURLWithPath: customOut, isDirectory: true)
            try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        } else {
            parentDir = inputURL.deletingLastPathComponent()
        }

        var suffixParts: [String] = ["OmniScale"]
        if config.upscaleEngine == .seedVR2 {
            suffixParts.append("SeedVR2_\(config.seedVR2.targetResolution)p")
        } else if config.upscaleEngine == .relayVSR {
            suffixParts.append("RelayVSR_\(config.scaleFactor)x")
        } else if config.upscaleEngine == .ltx {
            suffixParts.append("LTX_\(config.scaleFactor)x")
        } else if config.upscaleEngine != .none {
            suffixParts.append("\(config.scaleFactor)x")
        }
        if config.lora.isActive {
            suffixParts.append("LoRA")
        }
        if config.faceRestoration.isEnabled {
            switch config.faceRestoration.engine {
            case .svfr: suffixParts.append("SVFR")
            case .codeFormer: suffixParts.append("CodeFormer")
            case .auto: suffixParts.append("FaceRestore")
            case .none: break
            }
        } else if config.modelStack == .realesrganThenCodeFormer {
            suffixParts.append("CodeFormer")
        } else if config.modelStack == .seedvr2ThenSVFR {
            suffixParts.append("SVFR")
        }
        if config.interpolationEngine != .none {
            suffixParts.append("RIFE")
        }
        if config.hdr.enabled {
            suffixParts.append("HDR10")
        }
        if config.hdr.hdrToDolbyVision.enabled {
            suffixParts.append("DV81")
        }
        if config.audioSR.enabled {
            suffixParts.append("AudioSR48k")
        }
        if config.surround.enabled {
            suffixParts.append("\(config.surround.targetChannels.shortLabel)Surround")
        }
        if config.fxSound.enabled {
            suffixParts.append("FxSound")
        }
        switch config.topazHandoff.direction {
        case .inputHandoff: suffixParts.append("TopazIn")
        case .outputHandoff: suffixParts.append("ForTopaz")
        case .disabled: break
        }
        let suffix = suffixParts.joined(separator: "_")

        let ext: String
        switch mediaType {
        case .image:
            ext = (config.encoder.outputContainer == .webp) ? "webp" : "png"
        case .animatedImage:
            ext = (config.encoder.outputContainer == .webp || config.encoder.outputContainer == .mp4)
                ? config.encoder.outputContainer.rawValue : "gif"
        case .video:
            let validVideo: [OutputContainer] = [.mp4, .mkv, .mov]
            ext = validVideo.contains(config.encoder.outputContainer) ? config.encoder.outputContainer.rawValue : "mp4"
        case .audio:
            ext = surroundFileExtension(for: config.surround.outputCodec, channels: config.surround.targetChannels)
        }

        var candidate = parentDir.appendingPathComponent("\(baseName)_\(suffix).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parentDir.appendingPathComponent("\(baseName)_\(suffix)_\(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    private func surroundFileExtension(for codec: SurroundAudioCodec, channels: SurroundChannelLayout = .surround51) -> String {
        switch codec {
        case .flac: return "flac"
        case .eac3: return channels == .surround71 ? "m4a" : "eac3"
        case .ac3: return channels == .surround71 ? "m4a" : "ac3"
        case .aac: return "m4a"
        }
    }

    private func createWorkDir(prefix: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_\(prefix)_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func sortedPNGs(in dir: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func normalizeSequentialPNGs(in dir: URL) throws {
        let pngs = sortedPNGs(in: dir)
        for (i, url) in pngs.enumerated() {
            let expectedName = String(format: "frame_%08d.png", i + 1)
            if url.lastPathComponent != expectedName {
                let target = dir.appendingPathComponent(expectedName)
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.moveItem(at: url, to: target)
            }
        }
    }

    private func moveReplacing(from src: URL, to dst: URL) throws {
        if FileManager.default.fileExists(atPath: dst.path) {
            try FileManager.default.removeItem(at: dst)
        }
        try FileManager.default.moveItem(at: src, to: dst)
    }

    private func currentRate(frames: Int, since start: Date) -> Double {
        let dt = Date().timeIntervalSince(start)
        guard dt > 0.2, frames > 0 else { return 0 }
        return Double(frames) / dt
    }

    private func estimateETA(done: Int, total: Int, since start: Date) -> Double? {
        let dt = Date().timeIntervalSince(start)
        let fps = currentRate(frames: done, since: start)
        if fps > 0.01, total > done {
            return Double(total - done) / fps
        }
        guard dt > 1.0, done > 0, total > done else { return nil }
        return dt * Double(total - done) / Double(done)
    }
}
