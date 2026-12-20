import Foundation
import SwiftUI
import AppKit
import OmniScaleCore

public enum WorkspaceTab: String, CaseIterable, Identifiable {
    case analysis = "智能診斷"
    case settings = "模型與參數"
    case engines = "引擎與模型庫"
    case compare = "預覽與日誌"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .analysis: return "wand.and.stars"
        case .settings: return "slider.horizontal.3"
        case .engines: return "cpu"
        case .compare: return "rectangle.split.2x1"
        }
    }
}

public struct LogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let level: LogLevel
    public let message: String

    public enum LogLevel: Sendable {
        case info, success, warning, error
    }
}

public struct AutoNoticeItem: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let title: String
    public let detail: String

    public init(title: String, detail: String, timestamp: Date = Date()) {
        self.title = title
        self.detail = detail
        self.timestamp = timestamp
    }
}

@MainActor
public final class AppState: ObservableObject {
    @Published public var tasks: [MediaTaskItem] = []
    @Published public var selectedTaskID: UUID?
    @Published public var selectedTab: WorkspaceTab = .analysis

    @Published public var hardware: HardwareProfile = HardwareProfile.detectCurrent()
    @Published public var engineStatuses: [EngineInstallStatus] = []
    @Published public var ffmpegReady: Bool = false
    @Published public var customModels: [URL] = []
    @Published public var localLoRAs: [URL] = []

    @Published public var isInstallingEngines: Bool = false
    @Published public var engineInstallMessage: String = ""
    @Published public var engineInstallProgress: Double = 0

    @Published public var isProcessingQueue: Bool = false
    @Published public var logs: [LogEntry] = []

    // Before / After comparison preview images
    @Published public var beforePreviewURL: URL?
    @Published public var afterPreviewURL: URL?

    // Non-blocking notice banner (免授權、只提示) for model stacking, QC parameter iterations, and audio auto-reprocess
    @Published public var activeNotice: AutoNoticeItem?

    private let analyzer = MediaQualityAnalyzer()
    private let recommender = AutoRecommendationEngine()
    private let topazAdvisor = TopazAdvisorEngine()
    private let pipeline = ProcessingPipeline()
    private let audioInspector = AudioQualityInspector()
    private let ffprobe = FFprobeService()
    private var activeRunTask: Task<Void, Never>?

    public init() {
        refreshEnvironment()
        appendLog(.info, "OmniScale Studio 已啟動 · \(hardware.chipName) (\(hardware.totalMemoryGB)GB 統一記憶體)")
    }

    public var selectedTaskIndex: Int? {
        guard let id = selectedTaskID else { return nil }
        return tasks.firstIndex(where: { $0.id == id })
    }

    public var selectedTask: MediaTaskItem? {
        guard let idx = selectedTaskIndex else { return nil }
        return tasks[idx]
    }

    public var allEnginesInstalled: Bool {
        ffmpegReady && engineStatuses.allSatisfy(\.isInstalled)
    }

    public func refreshEnvironment() {
        hardware = HardwareProfile.detectCurrent()
        engineStatuses = EngineManager.shared.allStatuses()
        ffmpegReady = EngineManager.shared.ffmpegAvailable()
        customModels = EngineManager.shared.listCustomModels()
        localLoRAs = EngineManager.shared.listLocalLoRAs()
    }

    public func appendLog(_ level: LogEntry.LogLevel, _ message: String) {
        logs.append(LogEntry(timestamp: Date(), level: level, message: message))
        if logs.count > 1000 {
            logs.removeFirst(logs.count - 1000)
        }
    }

    public func addFiles(_ urls: [URL], autoAnalyze: Bool = true) {
        var addedIDs: [UUID] = []
        for url in urls {
            guard !tasks.contains(where: { $0.inputURL == url }) else { continue }
            let item = MediaTaskItem(inputURL: url)
            tasks.append(item)
            addedIDs.append(item.id)
        }
        if selectedTaskID == nil, let first = addedIDs.first ?? tasks.first?.id {
            selectedTaskID = first
        }
        if autoAnalyze {
            for id in addedIDs {
                Task { await analyzeTask(id: id) }
            }
        }
    }

    public func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.movie, .video, .image, .gif, .png, .jpeg, .webP, .audio, .mp3, .wav, .mpeg4Audio]
        panel.title = "選擇要超分、補幀或 2.0→5.1/7.1 升混的影片 / 音訊 / 圖片 / GIF"
        if panel.runModal() == .OK {
            addFiles(panel.urls, autoAnalyze: true)
        }
    }

    public func launchSurroundWebMixer() {
        let status = EngineManager.shared.status(for: .surroundUpmixer)
        guard status.isInstalled, let root = status.modelsDirectoryURL else {
            appendLog(.error, "找不到 2TO5.1 / 2TO7.1 引擎目錄")
            return
        }
        let launcher = root.appendingPathComponent("start_macos.command")
        if FileManager.default.fileExists(atPath: launcher.path) {
            NSWorkspace.shared.open(launcher)
            appendLog(.success, "已啟動 2TO5.1 / 2TO7.1 獨立進階混音台（Vue 3 Web GUI）")
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([root])
        }
    }

    public func importSurroundPortPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.title = "匯入本地移植版 2TO5.1-OR-2TO7.1-macos (.zip 或資料夾)"
        if panel.runModal() == .OK, let url = panel.url {
            isInstallingEngines = true
            engineInstallProgress = 0.25
            engineInstallMessage = "正在匯入本地移植版 2TO5.1 / 2TO7.1..."
            Task {
                do {
                    _ = try await EngineManager.shared.importSurroundPort(from: url) { [weak self] msg in
                        Task { @MainActor in
                            self?.engineInstallMessage = msg
                            self?.appendLog(.info, msg)
                        }
                    }
                    refreshEnvironment()
                    engineInstallProgress = 1.0
                    engineInstallMessage = "本地移植版 2TO5.1 / 2TO7.1 匯入完成！"
                } catch {
                    engineInstallMessage = "匯入失敗：\(error.localizedDescription)"
                    appendLog(.error, "2TO5.1 移植包匯入失敗：\(error.localizedDescription)")
                }
                isInstallingEngines = false
            }
        }
    }

    public func repairSurroundPermissions() {
        guard !isInstallingEngines else { return }
        isInstallingEngines = true
        engineInstallProgress = 0.4
        engineInstallMessage = "正在修復 2TO5.1 / 2TO7.1 本地移植版 .venv 簽署與權限..."
        Task {
            do {
                try await EngineManager.shared.repairSurroundRuntimePermissions { [weak self] msg in
                    Task { @MainActor in
                        self?.engineInstallMessage = msg
                        self?.appendLog(.info, msg)
                    }
                }
                refreshEnvironment()
                engineInstallProgress = 1.0
            } catch {
                engineInstallMessage = "修復失敗：\(error.localizedDescription)"
                appendLog(.error, "簽署修復失敗：\(error.localizedDescription)")
            }
            isInstallingEngines = false
        }
    }

    public func importCustomModelPicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.title = "匯入 B站 .pth / SeedVR2 (.gguf/.safetensors) / 本地 ncnn 模型資料夾"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let imported = try EngineManager.shared.importCustomModel(from: url)
                refreshEnvironment()
                appendLog(.success, "已匯入自訂模型：\(imported.lastPathComponent)")
                if let idx = selectedTaskIndex {
                    let ext = imported.pathExtension.lowercased()
                    if ext == "onnx" {
                        tasks[idx].config.upscaleEngine = .snowLeopardVision
                        tasks[idx].config.slv.model = .customWeight
                        tasks[idx].config.slv.customWeightPath = imported.path
                    } else if ext == "gguf" || ext == "safetensors" {
                        tasks[idx].config.upscaleEngine = .seedVR2
                        tasks[idx].config.seedVR2.customWeightsDir = EngineManager.shared.customModelsDirectory.path
                        if let matched = SeedVR2Model(rawValue: imported.lastPathComponent) {
                            tasks[idx].config.seedVR2.model = matched
                        }
                    } else {
                        tasks[idx].config.customModelPath = imported.path
                        if ext == "pth" {
                            tasks[idx].config.upscaleEngine = .pytorchMPS
                        }
                    }
                }
            } catch {
                appendLog(.error, "匯入模型失敗：\(error.localizedDescription)")
            }
        }
    }

    public func selectSeedVR2WeightsDir() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "選擇 SeedVR2 模型權重資料夾（含 .gguf/.safetensors 與 ema_vae_fp16.safetensors）"
        if panel.runModal() == .OK, let url = panel.url, let idx = selectedTaskIndex {
            tasks[idx].config.seedVR2.customWeightsDir = url.path
            appendLog(.info, "已指定 SeedVR2 權重資料夾：\(url.path)")
        }
    }

    public func selectFaceRestorationWeightsDir() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "選擇 SVFR / CodeFormer 權重資料夾（含 codeformer.pth 或 svd_xt / unet.pth）"
        if panel.runModal() == .OK, let url = panel.url, let idx = selectedTaskIndex {
            tasks[idx].config.faceRestoration.customWeightsDir = url.path
            appendLog(.info, "已指定人臉修復權重資料夾：\(url.path)")
        }
    }

    public func selectSVFRMaskFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .png, .jpeg, .movie, .video]
        panel.title = "選擇 SVFR 破損遮罩圖檔或遮罩影片（用於 --task_ids 0,1,2）"
        if panel.runModal() == .OK, let url = panel.url, let idx = selectedTaskIndex {
            tasks[idx].config.faceRestoration.svfrMaskPath = url.path
            appendLog(.info, "已指定 SVFR 補全遮罩路徑：\(url.lastPathComponent)")
        }
    }

    public func selectRelayVSRWeightsDir() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "選擇 RelayVSR 權重資料夾（含 wan.safetensors 與 flash.safetensors）"
        if panel.runModal() == .OK, let url = panel.url, let idx = selectedTaskIndex {
            tasks[idx].config.relayVSR.customWeightsDir = url.path
            appendLog(.info, "已指定 RelayVSR 權重資料夾：\(url.path)")
        }
    }

    public func selectLTXWeightsDir() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.title = "選擇 LTX-2 / LTX-2.5 / LTX-Video 權重資料夾"
        if panel.runModal() == .OK, let url = panel.url, let idx = selectedTaskIndex {
            tasks[idx].config.ltx.customWeightsDir = url.path
            appendLog(.info, "已指定 LTX 權重資料夾：\(url.path)")
        }
    }

    public func selectLTXFilePicker(forDetailingLoRA: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = forDetailingLoRA
            ? "選擇 LTX Detailing / Pixel Spatial Upscaler IC-LoRA (.safetensors)"
            : "選擇 LTX Latent Spatial Upsampler (.safetensors)"
        if panel.runModal() == .OK, let url = panel.url, let idx = selectedTaskIndex {
            if forDetailingLoRA {
                tasks[idx].config.ltx.detailingLoRAPath = url.path
                appendLog(.info, "已指定 LTX IC-LoRA / Detailer：\(url.lastPathComponent)")
            } else {
                tasks[idx].config.ltx.spatialUpsamplerPath = url.path
                appendLog(.info, "已指定 LTX Spatial Upsampler：\(url.lastPathComponent)")
            }
        }
    }

    public func importLoRAPickerAndAttach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "匯入並掛載 LoRA / IC-LoRA 權重檔（.safetensors / .pt / .ckpt）"
        if panel.runModal() == .OK {
            for url in panel.urls {
                do {
                    let imported = try EngineManager.shared.importLoRA(from: url)
                    refreshEnvironment()
                    appendLog(.success, "已匯入 LoRA 權重：\(imported.lastPathComponent)")
                    attachLoRAToSelectedTask(fileURL: imported)
                } catch {
                    appendLog(.error, "匯入 LoRA 失敗：\(error.localizedDescription)")
                }
            }
        }
    }

    public func attachLoRAToSelectedTask(fileURL: URL) {
        guard let idx = selectedTaskIndex else { return }
        let path = fileURL.path
        if tasks[idx].config.lora.adapters.contains(where: { $0.filePath == path }) {
            tasks[idx].config.lora.enabled = true
            return
        }
        let lower = fileURL.lastPathComponent.lowercased()
        let inferredRole: LoRARole
        if lower.contains("upscal") || lower.contains("ic-lora") || lower.contains("ic_lora") {
            inferredRole = .spatialUpscalerIC
        } else if lower.contains("distill") {
            inferredRole = .distilledStepAccel
        } else if lower.contains("anime") || lower.contains("cel") {
            inferredRole = .animeLineRestore
        } else if lower.contains("film") || lower.contains("skin") || lower.contains("real") {
            inferredRole = .filmGrainRealism
        } else {
            inferredRole = .detailerEnhancer
        }
        let item = LoRAAdapterItem(
            name: fileURL.deletingPathExtension().lastPathComponent,
            filePath: path,
            strength: inferredRole == .spatialUpscalerIC ? 1.0 : 0.80,
            role: inferredRole
        )
        tasks[idx].config.lora.enabled = true
        tasks[idx].config.lora.adapters.append(item)
        appendLog(.info, "已掛載 LoRA 至當前任務：\(item.name)（角色：\(inferredRole.displayName)）")
    }

    public func removeTask(id: UUID) {
        tasks.removeAll { $0.id == id }
        if selectedTaskID == id {
            selectedTaskID = tasks.first?.id
        }
    }

    public func selectAudioTrack(for taskID: UUID, trackIndex: Int) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[idx].config.surround.selectedAudioTrackIndex = max(0, trackIndex)
        appendLog(.info, "已切換目標主音軌 / 環繞升混軌為：軌 #\(trackIndex + 1)")
    }

    public func applyTopazHandoffMode(for taskID: UUID, direction: TopazHandoffDirection) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let report = tasks[idx].analysis
        let baseName = tasks[idx].inputURL.deletingPathExtension().lastPathComponent
        if direction == .disabled, let rec = tasks[idx].recommendation {
            let savedUsedInput = tasks[idx].config.topazHandoff.usedTopazModelsInput
            tasks[idx].config = rec.recommendedConfig
            tasks[idx].config.topazHandoff.direction = .disabled
            tasks[idx].config.topazHandoff.usedTopazModelsInput = savedUsedInput
            appendLog(.info, "已關閉 Topaz Video AI 接手模式，還原為 OmniScale 獨立全流程方案：\(rec.profileTitle)")
            return
        }
        tasks[idx].config = topazAdvisor.applyHandoffPreset(
            to: tasks[idx].config,
            direction: direction,
            report: report,
            inputFileName: baseName
        )
        let detected = TopazAdvisorEngine.resolveUsedModels(
            manualInput: tasks[idx].config.topazHandoff.usedTopazModelsInput,
            fileName: baseName
        )
        let modelNote = detected.isEmpty
            ? "（尚未識別到已用 Topaz 模型，可手動輸入簡稱如 prob4, gcg5, nyx3, apo8 或全稱如 Proteus v4）"
            : "（已識別曾用 Topaz 模型：\(detected.map(\.badgeLabel).joined(separator: " + "))）"
        let upscaleNote = tasks[idx].config.upscaleEngine == .none
            ? "畫質已達標，預設不重複超分（仍可隨時手動開啟）"
            : "已自動啟用二次超分：\(tasks[idx].config.upscaleEngine.rawValue) \(tasks[idx].config.scaleFactor)x"

        appendLog(.info, "已切換 Topaz Video AI 接手模式：\(direction.shortLabel)\(direction == .inputHandoff ? " \(modelNote) · \(upscaleNote)" : "")")
        if direction != .disabled {
            postNotice(
                title: "Topaz Video AI 接手模式已套用",
                detail: direction == .inputHandoff
                    ? "已切換為 Input 接手\(modelNote)：\(upscaleNote)，並同步載入針對性 Topaz 調參建議。"
                    : "已切換為 Output 接手：啟用前置去塊與 ProRes/HEVC10 母帶輸出，並自動生成 Topaz Video AI 模型與 6 滑桿調校建議。"
            )
        }
    }

    public func updateUsedTopazModels(for taskID: UUID, rawInput: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[idx].config.topazHandoff.usedTopazModelsInput = rawInput
        if tasks[idx].config.topazHandoff.direction == .inputHandoff {
            let baseName = tasks[idx].inputURL.deletingPathExtension().lastPathComponent
            let used = TopazAdvisorEngine.resolveUsedModels(manualInput: rawInput, fileName: baseName)
            let decision = topazAdvisor.evaluateInputHandoffUpscale(usedModels: used, report: tasks[idx].analysis)

            // Dynamically re-evaluate whether Input Handoff should enable secondary super-resolution
            tasks[idx].config.upscaleEngine = decision.engine
            tasks[idx].config.scaleFactor = decision.scaleFactor
            tasks[idx].config.modelStack = decision.modelStack
            tasks[idx].config.outputQC.adaptiveSegmentModelRouting = (
                decision.modelStack == .celAnimeAdaptiveHybrid || decision.modelStack == .crossSeriesAutoMix
            )
            if decision.modelStack == .none {
                tasks[idx].config.outputQC.allowModelStacking = false
            }
            tasks[idx].config.sharpnessMode = decision.sharpnessMode
            if let esr = decision.realESRGANModel {
                tasks[idx].config.realESRGANModel = esr
            }
            if let cugan = decision.realCUGANModel {
                tasks[idx].config.realCUGANModel = cugan
            }
            if let denoise = decision.realCUGANDenoise {
                tasks[idx].config.realCUGANDenoise = denoise
            }
            tasks[idx].config.nvidiaVFX.preFilterEnabled = decision.enableVFXPreFilter
            if decision.engine == .nvidiaVFX {
                tasks[idx].config.nvidiaVFX.effectMode = decision.enableVFXPreFilter ? .artifactReductionAndSuperRes : .superResolutionOnly
                tasks[idx].config.nvidiaVFX.strength = decision.vfxStrength
            }
            tasks[idx].config.outputQC.mode = (decision.shouldUpscale && decision.scaleFactor >= 2) ? .preflightSample : .disabled

            if used.contains(where: \.isInterpolationModel) && tasks[idx].config.interpolationEngine != .none {
                tasks[idx].config.interpolationEngine = .none
                appendLog(.info, "檢測到 Topaz 已使用補幀模型（\(used.filter(\.isInterpolationModel).map(\.shortCode).joined(separator: ", "))），自動關閉 OmniScale 重複 RIFE 補幀。")
            }
            if used.contains(where: \.isHDRModel) && tasks[idx].config.hdr.enabled {
                tasks[idx].config.hdr.enabled = false
                appendLog(.info, "檢測到 Topaz 已使用 Hyperion HDR，自動關閉 OmniScale 重複 SDR→HDR10 轉換。")
            }
        }
    }

    public func appendUsedTopazModelToken(for taskID: UUID, token: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let current = tasks[idx].config.topazHandoff.usedTopazModelsInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingModels = TopazAdvisorEngine.parseModels(from: current, isFilename: false)
        let candidateModels = TopazAdvisorEngine.parseModels(from: token, isFilename: false)
        if let first = candidateModels.first, existingModels.contains(first) {
            return
        }
        let updated = current.isEmpty ? token : "\(current), \(token)"
        updateUsedTopazModels(for: taskID, rawInput: updated)
    }

    public func redetectTopazModelsFromFilename(for taskID: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let baseName = tasks[idx].inputURL.deletingPathExtension().lastPathComponent
        let detected = TopazAdvisorEngine.parseModels(from: baseName, isFilename: true)
        if detected.isEmpty {
            updateUsedTopazModels(for: taskID, rawInput: "")
            postNotice(
                title: "檔名未含 Topaz 模型標籤",
                detail: "「\(tasks[idx].fileName)」未偵測到 prob4 / gcg5 / rhea1 / iris2 / apo8 等標籤，您可直接手動輸入簡稱或全稱。"
            )
        } else {
            let codes = detected.map(\.shortCode).joined(separator: ", ")
            updateUsedTopazModels(for: taskID, rawInput: codes)
            postNotice(
                title: "已從檔名自動識別 Topaz 模型",
                detail: "識別到：\(detected.map(\.badgeLabel).joined(separator: " + "))，已同步更新 Input 接手防重複規則與調參建議。"
            )
        }
    }

    public func topazAdvice(for task: MediaTaskItem, overrideDirection: TopazHandoffDirection? = nil) -> TopazTuningAdvice? {
        guard let report = task.analysis else { return nil }
        let dir = overrideDirection ?? task.config.topazHandoff.direction
        let baseName = task.inputURL.deletingPathExtension().lastPathComponent
        return topazAdvisor.advise(for: report, direction: dir, config: task.config, inputFileName: baseName)
    }

    public func copyTopazAdviceToClipboard(for task: MediaTaskItem) {
        guard let advice = topazAdvice(for: task) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(advice.copyableSummary, forType: .string)
        appendLog(.success, "📋 已複製 Topaz Video AI 模型與參數調校建議至剪貼簿")
        postNotice(title: "已複製 Topaz 調校建議", detail: "可直接貼上對照 Topaz Video AI (\(advice.primaryModel)) 填寫滑桿數值。")
    }

    /// Lets the user switch detected content type (e.g. Live-Action TV Drama vs 2D Anime vs 3D CG) in 1 click
    /// and immediately recalculates optimal models, parameters, HDR style, and Topaz tuning advice!
    public func overrideContentType(for taskID: UUID, to newType: ContentType) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }),
              let old = tasks[idx].analysis else { return }
        guard old.contentType != newType else { return }

        let newCadence: AnimationCadence
        if newType == .liveAction && old.cadence.needsDedup {
            newCadence = .fullMotion
        } else {
            newCadence = old.cadence
        }
        var updatedTags = old.diagnosticTags
        if !updatedTags.isEmpty {
            updatedTags[0] = newType.displayName
        }

        let rescored = MediaQualityAnalyzer.computeSourceQualityScore(
            mediaType: old.mediaType,
            metadata: old.metadata,
            contentType: newType,
            avgSharpness: old.sharpnessScore,
            avgCelCrispness: old.sharpnessScore,
            avgNoise: old.noiseScore,
            measuredBlockiness: old.blockinessScore,
            avgBanding: old.bandingScore
        )

        let updatedReport = QualityAnalysisReport(
            mediaType: old.mediaType,
            metadata: old.metadata,
            contentType: newType,
            animeConfidence: newType == .anime2D || newType == .illustration ? 0.92 : 0.04,
            liveActionConfidence: newType == .liveAction ? 0.92 : 0.04,
            cg3DConfidence: newType == .cg3D ? 0.92 : 0.04,
            overallScore: rescored.overallScore,
            qualityGrade: rescored.qualityGrade,
            sharpnessScore: old.sharpnessScore,
            noiseScore: old.noiseScore,
            blockinessScore: rescored.effectiveBlockiness,
            bandingScore: old.bandingScore,
            flatRegionRatio: old.flatRegionRatio,
            lineArtRatio: old.lineArtRatio,
            duplicateFrameRatio: old.duplicateFrameRatio,
            cadence: newCadence,
            averageMotionScore: old.averageMotionScore,
            detectedSceneCuts: old.detectedSceneCuts,
            suggestedSceneThreshold: old.suggestedSceneThreshold,
            audioInputQuality: old.audioInputQuality,
            audioInputTracks: old.audioInputTracks,
            diagnosticTags: updatedTags,
            summaryNotes: old.summaryNotes
        )

        let newRec = recommender.recommend(for: updatedReport, hardware: hardware)
        tasks[idx].analysis = updatedReport
        tasks[idx].recommendation = newRec
        tasks[idx].config = newRec.recommendedConfig
        appendLog(.info, "已手動校正片源類型為「\(newType.displayName)」並即時重算最佳模型方案：\(newRec.profileTitle)")
        postNotice(title: "已切換片源類型：\(newType.displayName)", detail: "已自動重算最佳推薦模型：\(newRec.profileTitle)")
    }

    public func analyzeTask(id: UUID) async {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        let inputURL = tasks[idx].inputURL
        tasks[idx].status = .analyzing
        tasks[idx].stageDescription = "正在智能識別片源質量..."
        tasks[idx].errorMessage = nil
        appendLog(.info, "開始智能分析：\(inputURL.lastPathComponent)")

        do {
            let report = try await analyzer.analyze(url: inputURL) { [weak self] step in
                Task { @MainActor in
                    if let i = self?.tasks.firstIndex(where: { $0.id == id }) {
                        self?.tasks[i].stageDescription = step
                    }
                }
            }
            let recommendation = recommender.recommend(for: report, hardware: hardware)

            // Extract preview thumbnail
            let thumbDir = FileManager.default.temporaryDirectory.appendingPathComponent("omniscale_thumbs")
            try? FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)
            let thumbURL = thumbDir.appendingPathComponent("\(id.uuidString)_before.png")
            let thumbOK = await ffprobe.extractThumbnail(for: inputURL, to: thumbURL, duration: report.metadata.durationSeconds)

            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].analysis = report
                tasks[i].recommendation = recommendation
                if tasks[i].autoPilotEnabled {
                    tasks[i].config = recommendation.recommendedConfig
                }
                // Keep Topaz Handoff DISABLED by default!
                // If the filename contains Topaz model tags, only pre-fill usedTopazModelsInput & log a hint without auto-enabling Handoff.
                let baseName = inputURL.deletingPathExtension().lastPathComponent
                let detectedTopaz = TopazAdvisorEngine.parseModels(from: baseName, isFilename: true)
                if !detectedTopaz.isEmpty && tasks[i].config.topazHandoff.usedTopazModelsInput.isEmpty {
                    tasks[i].config.topazHandoff.usedTopazModelsInput = detectedTopaz.map(\.shortCode).joined(separator: ", ")
                    let names = detectedTopaz.map(\.badgeLabel).joined(separator: " + ")
                    appendLog(.info, "💡 偵測到檔名含 Topaz 模型標籤（\(names)）；接手模式預設保持關閉，如需接手請手動點選「Input 接手」。")
                }
                if thumbOK {
                    tasks[i].previewImagePath = thumbURL
                }
                tasks[i].status = .ready
                tasks[i].stageDescription = "已推薦：\(recommendation.profileTitle)"
            }

            if selectedTaskID == id, thumbOK {
                beforePreviewURL = thumbURL
                afterPreviewURL = nil
            }
            appendLog(.success, "分析完成 [\(inputURL.lastPathComponent)] → 評級 \(report.detailedGrade.rawValue) (\(report.contentType.displayName)) · 推薦：\(recommendation.summary)")
        } catch {
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].status = .failed
                tasks[i].errorMessage = error.localizedDescription
                tasks[i].stageDescription = "分析失敗"
            }
            appendLog(.error, "分析失敗 [\(inputURL.lastPathComponent)]：\(error.localizedDescription)")
        }
    }

    public func applyRecommendation(for id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }),
              let rec = tasks[idx].recommendation else { return }
        tasks[idx].config = rec.recommendedConfig
        tasks[idx].autoPilotEnabled = true
        appendLog(.info, "已套用全自動推薦參數：\(rec.profileTitle)")
    }

    public func startSingleTask(id: UUID) {
        guard !isProcessingQueue else { return }
        isProcessingQueue = true
        activeRunTask = Task {
            await executeTask(id: id)
            isProcessingQueue = false
        }
    }

    public func runSampleQCOnly(id: UUID) {
        guard !isProcessingQueue, let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        let originalMode = tasks[idx].config.outputQC.mode
        tasks[idx].config.outputQC.mode = .sampleOnly
        isProcessingQueue = true
        activeRunTask = Task {
            await executeTask(id: id)
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].config.outputQC.mode = originalMode
            }
            isProcessingQueue = false
        }
    }

    public func startQueue() {
        guard !isProcessingQueue else { return }
        isProcessingQueue = true
        let pendingIDs = tasks.filter { $0.status == .ready || $0.status == .idle || $0.status == .failed }.map(\.id)
        activeRunTask = Task {
            for id in pendingIDs {
                if Task.isCancelled { break }
                if let idx = tasks.firstIndex(where: { $0.id == id }), tasks[idx].analysis == nil {
                    await analyzeTask(id: id)
                }
                if Task.isCancelled { break }
                await executeTask(id: id)
            }
            isProcessingQueue = false
        }
    }

    public func cancelProcessing() {
        activeRunTask?.cancel()
        ProcessRegistry.shared.terminateAll()
        isProcessingQueue = false
        for i in tasks.indices where tasks[i].status == .processing {
            tasks[i].status = .cancelled
            tasks[i].stageDescription = "已由使用者取消"
        }
        appendLog(.warning, "已中止所有進行中的處理任務")
    }

    public func postNotice(title: String, detail: String) {
        activeNotice = AutoNoticeItem(title: title, detail: detail)
        appendLog(.warning, "🔔 [\(title)] \(detail)")
    }

    public func dismissNotice() {
        activeNotice = nil
    }

    private func executeTask(id: UUID, audioRetryDepth: Int = 0) async {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        let inputURL = tasks[idx].inputURL
        let config = tasks[idx].config
        let metadata = tasks[idx].analysis?.metadata
        let contentType = tasks[idx].analysis?.contentType ?? .anime2D
        let inputAudioReport = tasks[idx].analysis?.audioInputQuality
        let mediaType = tasks[idx].mediaType
        let fileName = tasks[idx].fileName

        tasks[idx].status = .processing
        tasks[idx].progress = 0.02
        tasks[idx].errorMessage = nil
        if audioRetryDepth == 0 {
            tasks[idx].qcReport = nil
        }
        tasks[idx].audioOutputQC = nil
        tasks[idx].stageDescription = audioRetryDepth == 0 ? "正在初始化管線..." : "正在免授權自動重跑音訊修復..."

        if config.modelStack != .none && audioRetryDepth == 0 {
            postNotice(
                title: "已啟用多模型疊加",
                detail: "\(fileName) 使用「\(config.modelStack.shortLabel)」+ \(config.sharpnessMode.rawValue) 進行高品質修復。"
            )
        }

        do {
            let outputURL = try await pipeline.process(
                inputURL: inputURL,
                config: config,
                metadata: metadata,
                contentType: contentType,
                analysisReport: tasks.first(where: { $0.id == id })?.analysis,
                inputAudioReport: inputAudioReport,
                onProgress: { [weak self] prog in
                    Task { @MainActor in
                        guard let i = self?.tasks.firstIndex(where: { $0.id == id }) else { return }
                        self?.tasks[i].progress = prog.progress
                        self?.tasks[i].stageDescription = prog.stage
                        self?.tasks[i].currentFPS = prog.fps
                        self?.tasks[i].etaSeconds = prog.etaSeconds
                    }
                },
                onQCReport: { [weak self] report in
                    Task { @MainActor in
                        guard let i = self?.tasks.firstIndex(where: { $0.id == id }) else { return }
                        self?.tasks[i].qcReport = report
                    }
                },
                onAudioOutputQC: { [weak self] audioQC in
                    Task { @MainActor in
                        guard let i = self?.tasks.firstIndex(where: { $0.id == id }) else { return }
                        self?.tasks[i].audioOutputQC = audioQC
                    }
                },
                onNotice: { [weak self] text in
                    Task { @MainActor in
                        let title: String
                        if text.contains("Dolby Vision") || text.contains("dovi_tool") {
                            title = "Dolby Vision 8.1 串聯提示"
                        } else if text.contains("疊加") || text.contains("跨系列") || text.contains("三階") || text.contains("級聯") {
                            title = "自動模型疊加與參數迭代"
                        } else {
                            title = "QC 自動參數優化提示"
                        }
                        self?.postNotice(title: title, detail: text)
                    }
                },
                onLog: { [weak self] msg in
                    Task { @MainActor in
                        self?.appendLog(.info, msg)
                    }
                }
            )

            let capturedAudioQC = tasks.first(where: { $0.id == id })?.audioOutputQC

            // Non-blocking auto-reprocess when post-output audio score is poor (免授權、只提示, up to 1 auto retry)
            if let audioQC = capturedAudioQC, !audioQC.passed, audioRetryDepth < 1, !Task.isCancelled {
                let (fixedConfig, fixes) = audioInspector.remediateAudioConfig(
                    current: config,
                    report: audioQC,
                    mediaType: mediaType
                )
                if let i = tasks.firstIndex(where: { $0.id == id }) {
                    tasks[i].config = fixedConfig
                }
                postNotice(
                    title: "音訊質檢未達標 · 已自動重新處理",
                    detail: "\(fileName) 輸出音訊評分 \(Int(audioQC.score.rounded()))/100 (\(audioQC.grade.rawValue) 級)，已免授權自動套用：\(fixes.joined(separator: "；")) 並重跑。"
                )
                await executeTask(id: id, audioRetryDepth: audioRetryDepth + 1)
                return
            }

            // Generate after-comparison thumbnail
            let thumbDir = FileManager.default.temporaryDirectory.appendingPathComponent("omniscale_thumbs")
            let afterThumb = thumbDir.appendingPathComponent("\(id.uuidString)_after.png")
            let dur = metadata?.durationSeconds ?? 0
            let afterOK = await ffprobe.extractThumbnail(for: outputURL, to: afterThumb, duration: dur)

            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].outputURL = outputURL
                tasks[i].status = .completed
                tasks[i].progress = 1.0
                tasks[i].stageDescription = "已完成：\(outputURL.lastPathComponent)"
            }
            if selectedTaskID == id {
                beforePreviewURL = tasks.first(where: { $0.id == id })?.previewImagePath
                if afterOK { afterPreviewURL = afterThumb }
            }
            appendLog(.success, "🎉 任務完成：\(outputURL.path)")
        } catch is CancellationError {
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].status = .cancelled
                tasks[i].stageDescription = "已取消"
            }
        } catch {
            if let i = tasks.firstIndex(where: { $0.id == id }) {
                tasks[i].status = .failed
                tasks[i].errorMessage = error.localizedDescription
                tasks[i].stageDescription = "處理失敗"
            }
            appendLog(.error, "任務失敗 [\(inputURL.lastPathComponent)]：\(error.localizedDescription)")
        }
    }

    public func installAllEngines() {
        guard !isInstallingEngines else { return }
        isInstallingEngines = true
        engineInstallProgress = 0.05
        engineInstallMessage = "正在檢查缺失的 macOS ARM 引擎..."

        Task {
            do {
                try await EngineManager.shared.installAllMissing { [weak self] _, idx, total, msg in
                    Task { @MainActor in
                        self?.engineInstallMessage = msg
                        self?.engineInstallProgress = Double(idx + 1) / Double(max(1, total))
                        self?.appendLog(.info, msg)
                    }
                }
                refreshEnvironment()
                engineInstallMessage = "所有 macOS ARM 引擎安裝完成！"
                engineInstallProgress = 1.0
                appendLog(.success, "✅ 所有 AI 引擎已就緒（Apple Metal / MoltenVK 加速）")
            } catch {
                engineInstallMessage = "安裝失敗：\(error.localizedDescription)"
                appendLog(.error, "引擎安裝失敗：\(error.localizedDescription)")
            }
            isInstallingEngines = false
        }
    }

    public func installSingleEngine(_ kind: EngineKind) {
        guard !isInstallingEngines else { return }
        isInstallingEngines = true
        engineInstallMessage = "正在安裝 \(kind.displayName)..."
        engineInstallProgress = 0.3

        Task {
            do {
                _ = try await EngineManager.shared.installEngine(kind) { [weak self] msg in
                    Task { @MainActor in
                        self?.engineInstallMessage = msg
                        self?.appendLog(.info, msg)
                    }
                }
                refreshEnvironment()
                engineInstallMessage = "\(kind.displayName) 已安裝完成"
                engineInstallProgress = 1.0
            } catch {
                engineInstallMessage = "安裝失敗：\(error.localizedDescription)"
                appendLog(.error, "\(kind.displayName) 安裝失敗：\(error.localizedDescription)")
            }
            isInstallingEngines = false
        }
    }

    public func reprocessTaskWithAudioFix(id: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }),
              let audioQC = tasks[idx].audioOutputQC else { return }
        let (fixed, reasons) = audioInspector.remediateAudioConfig(
            current: tasks[idx].config,
            report: audioQC,
            mediaType: tasks[idx].mediaType
        )
        tasks[idx].config = fixed
        appendLog(.info, "🔧 套用音訊修復方案並重新處理：\(reasons.joined(separator: "；"))")
        startSingleTask(id: id)
    }

    /// Creates a follow-up lossless HDR10 -> Dolby Vision Profile 8.1 task directly from an already-completed SDR->HDR10 output file!
    public func continueHDRToDolbyVision(from sourceTaskID: UUID, autoStart: Bool = true) {
        guard let src = tasks.first(where: { $0.id == sourceTaskID }),
              let hdrOutURL = src.outputURL,
              FileManager.default.fileExists(atPath: hdrOutURL.path) else {
            postNotice(title: "找不到已完成的 HDR10 輸出檔", detail: "請先完成 SDR → HDR10 輸出，或確認輸出檔案仍在原路徑。")
            return
        }

        // Reuse existing queued DV8.1 continuation task if already created for this HDR10 file
        if let existing = tasks.first(where: { $0.inputURL == hdrOutURL && $0.config.hdr.hdrToDolbyVision.enabled }) {
            selectedTaskID = existing.id
            if autoStart && existing.status != .processing && existing.status != .completed {
                startSingleTask(id: existing.id)
            }
            return
        }

        var dvConfig = ProcessingConfig()
        dvConfig.upscaleEngine = .none
        dvConfig.scaleFactor = 1
        dvConfig.modelStack = .none
        dvConfig.interpolationEngine = .none
        dvConfig.surround.enabled = false
        dvConfig.svfi.preserveAudioAndSubtitles = true
        dvConfig.outputQC.mode = .disabled
        dvConfig.outputQC.allowModelStacking = false
        dvConfig.outputQC.adaptiveSegmentModelRouting = false
        dvConfig.hdr.enabled = false
        dvConfig.hdr.hdrToDolbyVision = src.config.hdr.hdrToDolbyVision
        dvConfig.hdr.hdrToDolbyVision.enabled = true
        if src.config.hdr.enabled {
            dvConfig.hdr.hdrToDolbyVision.targetPeakNits = max(400, Int(src.config.hdr.effectivePeakNits.rounded()))
        }
        dvConfig.encoder.outputContainer = hdrOutURL.pathExtension.lowercased() == "mkv" ? .mkv : .mp4

        var nextTask = MediaTaskItem(inputURL: hdrOutURL)
        nextTask.config = dvConfig
        nextTask.stageDescription = "待執行：HDR10 → Dolby Vision 8.1 無損 RPU 升級"
        tasks.append(nextTask)
        selectedTaskID = nextTask.id

        appendLog(.info, "🌈 已從「\(hdrOutURL.lastPathComponent)」建立接續任務：HDR10 → Dolby Vision Profile 8.1（無損動態 L1 RPU 注入，峰值 \(dvConfig.hdr.hdrToDolbyVision.targetPeakNits) nit）")
        if autoStart {
            startSingleTask(id: nextTask.id)
        }
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
