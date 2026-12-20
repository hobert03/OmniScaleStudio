import Foundation
import OmniScaleCore

private final class AudioQCBox: @unchecked Sendable {
    private let lock = NSLock()
    private var report: AudioQualityReport?
    func set(_ r: AudioQualityReport) { lock.lock(); report = r; lock.unlock() }
    func get() -> AudioQualityReport? { lock.lock(); defer { lock.unlock() }; return report }
}

@main
struct OmniScaleCLI {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            printUsage()
            return
        }

        let cmd = args[1]
        switch cmd {
        case "analyze":
            guard args.count >= 3 else {
                print("用法：omniscale-cli analyze <檔案路徑>")
                return
            }
            await runAnalyze(path: args[2])

        case "auto":
            guard args.count >= 3 else {
                print("用法：omniscale-cli auto <檔案路徑> [--no-rife] [--scale 2] [--engine relayvsr|ltx|recavsr|seedvr2|realesrgan|realcugan] [--lora <權重路徑[:強度]>] [--face-restore svfr|codeformer|auto] [--codeformer-w 0.65] [--qc-seconds 20] [--sample-only] [--no-qc]")
                return
            }
            let disableRife = args.contains("--no-rife")
            let sampleOnly = args.contains("--sample-only")
            let disableQC = args.contains("--no-qc")
            var overrideScale: Int? = nil
            if let sIdx = args.firstIndex(of: "--scale"), sIdx + 1 < args.count {
                overrideScale = Int(args[sIdx + 1])
            }
            var overrideEngine: UpscaleEngine? = nil
            if let eIdx = args.firstIndex(of: "--engine"), eIdx + 1 < args.count {
                switch args[eIdx + 1].lowercased() {
                case "relayvsr", "relay": overrideEngine = .relayVSR
                case "ltx", "ltx2", "ltx-2": overrideEngine = .ltx
                case "recavsr": overrideEngine = .recaVSR
                case "flashvsr": overrideEngine = .flashVSR
                case "seedvr2": overrideEngine = .seedVR2
                case "realesrgan": overrideEngine = .realESRGAN
                case "realcugan": overrideEngine = .realCUGAN
                case "waifu2x": overrideEngine = .waifu2x
                case "slv": overrideEngine = .snowLeopardVision
                case "none", "off": overrideEngine = UpscaleEngine.none
                default: break
                }
            }
            var cliLoRAs: [LoRAAdapterItem] = []
            for idx in args.indices where args[idx] == "--lora" && idx + 1 < args.count {
                let rawSpec = args[idx + 1]
                let comps = rawSpec.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                let pathStr = String(comps[0])
                let strength = (comps.count > 1 ? Double(comps[1]) : nil) ?? 0.80
                cliLoRAs.append(LoRAAdapterItem(name: "", filePath: pathStr, strength: strength, role: .detailerEnhancer))
            }
            var qcSeconds: Int? = nil
            if let qIdx = args.firstIndex(of: "--qc-seconds"), qIdx + 1 < args.count {
                qcSeconds = Int(args[qIdx + 1])
            }
            var faceRestoreMode: FaceRestorationEngine? = nil
            if let fIdx = args.firstIndex(of: "--face-restore"), fIdx + 1 < args.count {
                switch args[fIdx + 1].lowercased() {
                case "svfr": faceRestoreMode = .svfr
                case "codeformer", "cf": faceRestoreMode = .codeFormer
                case "auto": faceRestoreMode = .auto
                case "none", "off": faceRestoreMode = FaceRestorationEngine.none
                default: break
                }
            }
            var codeFormerW: Double? = nil
            if let wIdx = args.firstIndex(of: "--codeformer-w"), wIdx + 1 < args.count {
                codeFormerW = Double(args[wIdx + 1])
            }
            var audioSRVariant: AudioSRModelVariant? = nil
            if let aIdx = args.firstIndex(of: "--audiosr") {
                if aIdx + 1 < args.count && !args[aIdx + 1].hasPrefix("--") {
                    audioSRVariant = args[aIdx + 1].lowercased() == "speech" ? .speech : .basic
                } else {
                    audioSRVariant = .basic
                }
            }
            var fxSoundPreset: FxSoundPreset? = nil
            if let fxIdx = args.firstIndex(of: "--fxsound") {
                let rawFx = (fxIdx + 1 < args.count && !args[fxIdx + 1].hasPrefix("--")) ? args[fxIdx + 1].lowercased() : "movies"
                switch rawFx {
                case "music": fxSoundPreset = .music
                case "voice": fxSoundPreset = .voice
                case "anime": fxSoundPreset = .animeBright
                case "clarity": fxSoundPreset = .clarity
                case "bass", "bassboost": fxSoundPreset = .bassBoost
                case "gaming": fxSoundPreset = .gaming
                case "general": fxSoundPreset = .general
                default: fxSoundPreset = .movies
                }
            }
            await runAuto(
                path: args[2],
                disableRife: disableRife,
                overrideScale: overrideScale,
                overrideEngine: overrideEngine,
                cliLoRAs: cliLoRAs,
                faceRestoreMode: faceRestoreMode,
                codeFormerW: codeFormerW,
                audioSRVariant: audioSRVariant,
                fxSoundPreset: fxSoundPreset,
                qcSeconds: qcSeconds,
                sampleOnly: sampleOnly,
                disableQC: disableQC
            )

        case "install-engines":
            await runInstallEngines()

        case "status":
            printStatus()

        default:
            printUsage()
        }
    }

    static func printUsage() {
        print("""
        OmniScale Studio CLI (macOS ARM Native)
        整合 Real-CUGAN / SLV / ReCaVSR / RelayVSR / LTX / LoRA / FlashVSR+ / SeedVR2 / SVFR / CodeFormer / SVFI-RIFE + 智能片源分析引擎

        指令：
          omniscale-cli status                               查看本機 Apple Silicon 硬體與引擎安裝狀態
          omniscale-cli install-engines                      一鍵下載安裝 macOS ARM 引擎包
          omniscale-cli analyze <檔案路徑>                    分析片源質量並輸出全自動模型與參數推薦報告
          omniscale-cli auto <檔案路徑> [--no-rife]           全自動分析 + 推薦參數 + 執行超分/人臉修復/補幀輸出
                                      [--engine relayvsr|ltx|...] [--lora <路徑[:強度]>]
                                      [--face-restore svfr|codeformer|auto] [--codeformer-w 0.65]
        """)
    }

    static func printStatus() {
        let hw = HardwareProfile.detectCurrent()
        print("硬體：\(hw.chipName) (\(hw.architecture)) · \(hw.totalMemoryGB)GB 統一記憶體 · \(hw.processorCount) 核心 · 可用磁碟 \(String(format: "%.1f", hw.availableDiskGB))GB")
        print("FFmpeg：\(EngineManager.shared.ffmpegAvailable() ? "✅ 已就緒" : "❌ 未安裝")")
        if let mkvPath = MKVToolNixMuxer.locateMKVMerge()?.path {
            print("MKVToolNix (mkvmerge)：✅ 已就緒 (\(mkvPath))")
        } else {
            print("MKVToolNix (mkvmerge)：⬜ 未安裝（可執行 brew install mkvtoolnix；未安裝時自動使用 FFmpeg 封裝）")
        }
        for st in EngineManager.shared.allStatuses() {
            let mark = st.isInstalled ? "✅ 已安裝" : "⬜ 未安裝"
            let models = st.availableModels.isEmpty ? "" : " [模型: \(st.availableModels.joined(separator: ", "))]"
            print("  - \(st.kind.displayName): \(mark)\(models)")
        }
    }

    static func runInstallEngines() async {
        do {
            try await EngineManager.shared.installAllMissing { _, idx, total, msg in
                print("[\(idx + 1)/\(total)] \(msg)")
            }
            print("🎉 所有引擎已就緒！")
        } catch {
            fputs("❌ 安裝失敗：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runAnalyze(path: String) async {
        let url = URL(fileURLWithPath: path)
        let analyzer = MediaQualityAnalyzer()
        let recommender = AutoRecommendationEngine()
        let hw = HardwareProfile.detectCurrent()

        do {
            let report = try await analyzer.analyze(url: url) { stage in
                print("  • \(stage)")
            }
            let rec = recommender.recommend(for: report, hardware: hw)
            print("\n========== 智能片源診斷報告 ==========")
            print("檔案：\(url.lastPathComponent) (\(report.mediaType.displayName))")
            print("規格：\(report.metadata.resolutionLabel) · \(String(format: "%.2f", report.metadata.fps)) fps · \(report.metadata.codecName) · \(report.metadata.bitrateMbpsString)")
            print("內容分類：\(report.contentType.displayName) (動漫 \(Int(report.animeConfidence * 100))% / 實拍 \(Int(report.liveActionConfidence * 100))% / 3D \(Int(report.cg3DConfidence * 100))%)")
            print("綜合評級：\(report.detailedGrade.rawValue) (\(Int(report.overallScore))/100) — \(report.detailedGrade.videoDescription)")
            print(String(format: "細節指標：清晰度 %.0f | 噪點 %.0f | 塊效應 %.0f | 色帶 %.0f | 重複幀 %.0f%% (%@)",
                         report.sharpnessScore, report.noiseScore, report.blockinessScore, report.bandingScore,
                         report.duplicateFrameRatio * 100, report.cadence.rawValue))
            if report.audioInputTracks.count > 1 {
                print("輸入多音軌診斷（EBU R128 DSP · 共 \(report.audioInputTracks.count) 軌）：")
                for tr in report.audioInputTracks {
                    print("  • [\(tr.trackDisplayName)] \(tr.summary)")
                }
            } else if let aqc = report.audioInputQuality {
                print("輸入音訊：\(aqc.summary)")
            }
            print("\n========== 全自動推薦方案 ==========")
            print("方案名稱：\(rec.profileTitle)")
            print("執行管線：\(rec.summary)")
            print("預期輸出：\(rec.estimatedOutputResolution) @ \(rec.estimatedOutputFPS)")
            for r in rec.reasons { print("  ✓ \(r)") }
            for w in rec.warnings { print("  ⚠ \(w)") }
        } catch {
            fputs("❌ 分析失敗：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runAuto(
        path: String,
        disableRife: Bool,
        overrideScale: Int?,
        overrideEngine: UpscaleEngine?,
        cliLoRAs: [LoRAAdapterItem],
        faceRestoreMode: FaceRestorationEngine?,
        codeFormerW: Double?,
        audioSRVariant: AudioSRModelVariant?,
        fxSoundPreset: FxSoundPreset?,
        qcSeconds: Int?,
        sampleOnly: Bool,
        disableQC: Bool
    ) async {
        let url = URL(fileURLWithPath: path)
        let analyzer = MediaQualityAnalyzer()
        let recommender = AutoRecommendationEngine()
        let pipeline = ProcessingPipeline()
        let hw = HardwareProfile.detectCurrent()

        do {
            print("🔍 正在智能分析片源...")
            let report = try await analyzer.analyze(url: url)
            let rec = recommender.recommend(for: report, hardware: hw)
            var cfg = rec.recommendedConfig
            if disableRife { cfg.interpolationEngine = .none }
            if let s = overrideScale { cfg.scaleFactor = s }
            if let eng = overrideEngine { cfg.upscaleEngine = eng }
            if !cliLoRAs.isEmpty {
                cfg.lora.enabled = true
                cfg.lora.adapters = cliLoRAs
            }
            if let fr = faceRestoreMode { cfg.faceRestoration.engine = fr }
            if let w = codeFormerW { cfg.faceRestoration.codeFormerFidelityWeight = min(1.0, max(0.0, w)) }
            if let asr = audioSRVariant {
                cfg.audioSR.enabled = true
                cfg.audioSR.modelVariant = asr
            }
            if let fxp = fxSoundPreset {
                cfg.fxSound = FxSoundSettings(enabled: true, preset: fxp)
            }
            if let sec = qcSeconds { cfg.outputQC.sampleDurationSeconds = min(60, max(15, sec)) }
            if sampleOnly { cfg.outputQC.mode = .sampleOnly }
            if disableQC { cfg.outputQC.mode = .disabled }

            print("🤖 推薦方案：\(rec.profileTitle)")
            print("⚙️  管線設定：\(rec.summary)")

            let audioBox = AudioQCBox()
            let outURL = try await pipeline.process(
                inputURL: url,
                config: cfg,
                metadata: report.metadata,
                contentType: report.contentType,
                inputAudioReport: report.audioInputQuality,
                onProgress: { p in
                    print(String(format: "  [%3d%%] %@", Int(p.progress * 100), p.stage))
                },
                onQCReport: { qc in
                    print("🛡️  畫面輸出質檢：\(qc.summary)")
                },
                onAudioOutputQC: { aqc in
                    audioBox.set(aqc)
                    print("🎧  音訊輸出質檢：\(aqc.summary)")
                },
                onNotice: { notice in
                    print("🔔  [自動優化提示] \(notice)")
                },
                onLog: { msg in
                    print("  \(msg)")
                }
            )
            print("🎉 完成輸出：\(outURL.path)")

            if let aqc = audioBox.get(), !aqc.passed {
                let inspector = AudioQualityInspector()
                let (fixedCfg, fixes) = inspector.remediateAudioConfig(current: cfg, report: aqc, mediaType: report.mediaType)
                print("\n🔔  [免授權自動提示] 輸出音訊評分不佳（\(Int(aqc.score.rounded()))/100 · \(aqc.audioGrade.rawValue) 級），自動套用優化並重跑：")
                for f in fixes { print("   • \(f)") }
                let retryOut = try await pipeline.process(
                    inputURL: url,
                    config: fixedCfg,
                    metadata: report.metadata,
                    contentType: report.contentType,
                    inputAudioReport: report.audioInputQuality,
                    onProgress: { p in print(String(format: "  [%3d%%] %@", Int(p.progress * 100), p.stage)) },
                    onAudioOutputQC: { retryAQC in print("🎧  重跑後音訊質檢：\(retryAQC.summary)") },
                    onNotice: { notice in print("🔔  [自動優化提示] \(notice)") },
                    onLog: { msg in print("  \(msg)") }
                )
                print("🎉 自動重新處理完成：\(retryOut.path)")
            }
        } catch {
            fputs("❌ 處理失敗：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
