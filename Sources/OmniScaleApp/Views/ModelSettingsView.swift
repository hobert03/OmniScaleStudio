import SwiftUI
import OmniScaleCore

struct ModelSettingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedSection: SettingsSection = .visual
    @State private var slideForward: Bool = true
    @Namespace private var sectionTabNamespace

    enum SettingsSection: String, CaseIterable, Identifiable {
        case visual = "畫質 / 人臉 / LoRA"
        case motionHDR = "補幀 / HDR / DV"
        case audio = "音訊 / 環繞 / EQ"
        case swiftNative = "Swift 原生"
        case qcExport = "質檢 / 封裝 / Topaz"
        case all = "全部展開"

        var id: String { rawValue }

        var iconName: String {
            switch self {
            case .visual: return "sparkles"
            case .motionHDR: return "sun.max.fill"
            case .audio: return "hifispeaker.2.fill"
            case .swiftNative: return "swift"
            case .qcExport: return "shippingbox.fill"
            case .all: return "rectangle.grid.1x2.fill"
            }
        }

        var shortcutKey: KeyEquivalent {
            switch self {
            case .visual: return "1"
            case .motionHDR: return "2"
            case .audio: return "3"
            case .swiftNative: return "4"
            case .qcExport: return "5"
            case .all: return "6"
            }
        }
    }

    private func switchSection(to target: SettingsSection) {
        guard target != selectedSection else { return }
        let all = SettingsSection.allCases
        let oldIdx = all.firstIndex(of: selectedSection) ?? 0
        let newIdx = all.firstIndex(of: target) ?? 0
        slideForward = (newIdx >= oldIdx)
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            selectedSection = target
        }
    }

    private func stepSection(delta: Int) {
        let all = SettingsSection.allCases
        guard let cur = all.firstIndex(of: selectedSection) else { return }
        let next = cur + delta
        guard next >= 0 && next < all.count else { return }
        switchSection(to: all[next])
    }

    private func activeBadgeCount(for section: SettingsSection, task: MediaTaskItem, config: ProcessingConfig) -> Int {
        switch section {
        case .visual:
            var n = 0
            if task.mediaType != .audio && config.upscaleEngine != .none { n += 1 }
            if config.faceRestoration.isEnabled { n += 1 }
            if config.lora.isActive { n += 1 }
            return n
        case .motionHDR:
            var n = 0
            if config.interpolationEngine != .none { n += 1 }
            if config.hdr.enabled { n += 1 }
            if config.hdr.hdrToDolbyVision.enabled { n += 1 }
            return n
        case .audio:
            var n = 0
            if config.surround.enabled { n += 1 }
            if config.audioSR.enabled { n += 1 }
            if config.fxSound.enabled { n += 1 }
            return n
        case .swiftNative:
            var n = 1 // Apple Silicon VideoToolbox / CoreGraphics always native
            if config.hdr.enabled || config.hdr.hdrToDolbyVision.enabled { n += 1 }
            if config.fxSound.enabled { n += 1 }
            if config.mkvToolNix.preferMKVToolNixMuxer && MKVToolNixMuxer.locateMKVMerge() != nil { n += 1 }
            return n
        case .qcExport:
            var n = 0
            if config.outputQC.mode != .disabled { n += 1 }
            if config.topazHandoff.isEnabled { n += 1 }
            return n
        case .all:
            return 0
        }
    }

    var body: some View {
        if let idx = appState.selectedTaskIndex {
            let binding = $appState.tasks[idx].config
            let task = appState.tasks[idx]
            let showVisual = (selectedSection == .visual || selectedSection == .all)
            let showMotionHDR = (selectedSection == .motionHDR || selectedSection == .all)
            let showAudio = (selectedSection == .audio || selectedSection == .all)
            let showSwiftNative = (selectedSection == .swiftNative || selectedSection == .all)
            let showQCExport = (selectedSection == .qcExport || selectedSection == .all)

            VStack(spacing: 0) {
                // Sticky Top Bar: Title + Actions + Live Active Pipeline Pills + SwiftUI Gliding Tab Bar
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("模型與處理管線參數")
                                .font(.title2.bold())
                            Text("當前編輯：\(task.fileName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if task.recommendation != nil {
                            Button(action: { appState.applyRecommendation(for: task.id) }) {
                                Label("還原全自動推薦", systemImage: "wand.and.stars")
                            }
                            .buttonStyle(.bordered)
                        }
                        Button(action: { appState.startSingleTask(id: task.id) }) {
                            Label("開始處理此項目", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .disabled(appState.isProcessingQueue)
                    }

                    // Live Active Pipeline Summary Pills (click any pill to jump straight to its tab!)
                    activePipelineSummaryBar(task: task, config: binding.wrappedValue)

                    if task.mediaType != .audio {
                        swiftSlidingSectionBar(task: task, config: binding.wrappedValue)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 12)
                .background(.ultraThinMaterial)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {

                    // Card S: Swift Native & Apple Silicon Core Control Center (Zero-Python Native Engines!)
                    if showSwiftNative {
                        swiftNativeControlCard(task: task, binding: binding)
                    }

                    // Card 0: Topaz Video AI Handoff Mode (Input Handoff & Output Handoff + Model/Param Tuning Advisor)
                    if task.mediaType == .video && showQCExport {
                        settingsCard(title: "0. Topaz Video AI 接手模式 (Input 接手 / Output 接手 + 調校建議)", icon: "arrow.left.arrow.right.circle.fill") {
                            Picker("接手模式", selection: Binding(
                                get: { binding.wrappedValue.topazHandoff.direction },
                                set: { newDir in
                                    appState.applyTopazHandoffMode(for: task.id, direction: newDir)
                                }
                            )) {
                                ForEach(TopazHandoffDirection.allCases) { dir in
                                    Text(dir.rawValue).tag(dir)
                                }
                            }

                            if binding.wrappedValue.topazHandoff.isEnabled {
                                if binding.wrappedValue.topazHandoff.direction == .inputHandoff {
                                    topazInputUsedModelsEditor(task: task, binding: binding)
                                }

                                if binding.wrappedValue.topazHandoff.direction == .outputHandoff {
                                    Picker("交接母帶格式 (給 Topaz 讀取)", selection: Binding(
                                        get: { binding.wrappedValue.topazHandoff.intermediateFormat },
                                        set: { fmt in
                                            binding.wrappedValue.topazHandoff.intermediateFormat = fmt
                                            appState.applyTopazHandoffMode(for: task.id, direction: .outputHandoff)
                                        }
                                    )) {
                                        ForEach(TopazIntermediateFormat.allCases) { fmt in
                                            Text(fmt.rawValue).tag(fmt)
                                        }
                                    }
                                    Toggle("OmniScale 先做 2x 淨化預放大（如 480p→960p，Topaz 只需再 2x 更銳利）", isOn: Binding(
                                        get: { binding.wrappedValue.topazHandoff.outputPreUpscale2x },
                                        set: { val in
                                            binding.wrappedValue.topazHandoff.outputPreUpscale2x = val
                                            appState.applyTopazHandoffMode(for: task.id, direction: .outputHandoff)
                                        }
                                    ))
                                }

                                Toggle("輸出時自動於旁生成 `_Topaz調校建議.txt` 參數表", isOn: binding.topazHandoff.writeTuningGuideSidecar)

                                if let advice = appState.topazAdvice(for: task) {
                                    Divider()
                                    topazAdvicePanel(advice: advice, task: task)
                                } else {
                                    Text("請先點擊「智能診斷」分析片源，系統將自動計算精確的 Topaz Video AI 模型與 6 滑桿調校建議。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    // Card 1: Super-Resolution Engine (Video / Image / GIF)
                    if task.mediaType != .audio && showVisual {
                    settingsCard(title: "1. 超分辨率與擴散修復引擎 (Real-CUGAN / SLV / ReCaVSR / RelayVSR / LTX / FlashVSR+ / SeedVR2 / VFX)", icon: "sparkles") {
                        Picker("超分引擎", selection: binding.upscaleEngine) {
                            ForEach(UpscaleEngine.allCases) { eng in
                                Text(eng.rawValue).tag(eng)
                            }
                        }

                        Text(binding.wrappedValue.upscaleEngine.shortDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if binding.wrappedValue.upscaleEngine != .none {
                            Divider()

                            if binding.wrappedValue.upscaleEngine != .seedVR2 {
                                HStack(spacing: 20) {
                                    Picker("放大倍率", selection: binding.scaleFactor) {
                                        Text("1x (僅降噪)").tag(1)
                                        Text("2x").tag(2)
                                        Text("3x").tag(3)
                                        Text("4x").tag(4)
                                    }
                                    .frame(maxWidth: 260)

                                    Picker("Tile 分塊 (省記憶體)", selection: binding.tileSize) {
                                        Text("自動 (0)").tag(0)
                                        Text("100 px (極省 8GB)").tag(100)
                                        Text("128 px").tag(128)
                                        Text("160 px (M2 8GB 推薦)").tag(160)
                                        Text("200 px").tag(200)
                                        Text("256 px").tag(256)
                                        Text("400 px (16GB+)").tag(400)
                                    }
                                    .frame(maxWidth: 260)
                                }
                            }

                            switch binding.wrappedValue.upscaleEngine {
                            case .realCUGAN:
                                Picker("Real-CUGAN 權重版本", selection: binding.realCUGANModel) {
                                    ForEach(RealCUGANModel.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }
                                Picker("降噪強度", selection: binding.realCUGANDenoise) {
                                    ForEach(RealCUGANDenoise.allCases) { d in
                                        Text(d.displayName).tag(d)
                                    }
                                }
                                Picker("Sync-Gap 色彩一致性", selection: binding.realCUGANSyncGap) {
                                    Text("0 (關閉 · 最快)").tag(0)
                                    Text("1 (基礎同步)").tag(1)
                                    Text("2 (中度同步)").tag(2)
                                    Text("3 (完全同步 · 防分塊色差推薦)").tag(3)
                                }
                                if binding.wrappedValue.scaleFactor == 4 {
                                    Toggle("4x 啟用 Pro 雙階級聯 (2x 降噪 → 2x 無降噪，大幅改善 480p→1920p 發虛)", isOn: binding.realCUGANCascade4x)
                                }

                            case .snowLeopardVision:
                                Picker("SLV 雪豹視覺模型 (SPAN / RealPLKSR)", selection: binding.slv.model) {
                                    ForEach(SLVModelPreset.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }
                                HStack(spacing: 24) {
                                    Toggle("優先使用 Apple CoreML ONNX 加速", isOn: binding.slv.useCoreMLONNX)
                                    Toggle("啟用 FP16 半精度提速", isOn: binding.slv.halfPrecisionFP16)
                                }
                                HStack {
                                    TextField("自訂 SLV 模型權重 (.onnx / .pth / .safetensors)", text: Binding(
                                        get: { binding.wrappedValue.slv.customWeightPath ?? "" },
                                        set: { binding.wrappedValue.slv.customWeightPath = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("匯入權重") {
                                        appState.importCustomModelPicker()
                                    }
                                }

                            case .recaVSR:
                                Picker("解碼器模式 (FlashDecoder / Wan2.2 VAE)", selection: binding.recaVSR.decoderMode) {
                                    ForEach(ReCaVSRDecoderMode.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }
                                Picker("層級 KV 緩存路由預算 (Learned Cache Routing)", selection: binding.recaVSR.cacheBudget) {
                                    ForEach(ReCaVSRCacheBudget.allCases) { b in
                                        Text(b.displayName).tag(b)
                                    }
                                }
                                Picker("流式滾動區塊幀數 (Streaming Block Size)", selection: binding.recaVSR.blockFrames) {
                                    Text("4 幀 (8GB Mac 推薦)").tag(4)
                                    Text("8 幀 (16GB M4 標準)").tag(8)
                                    Text("12 幀 (24GB+ 高速)").tag(12)
                                    Text("16 幀 (大記憶體極速)").tag(16)
                                }
                                .frame(maxWidth: 320)
                                HStack(spacing: 20) {
                                    Toggle("啟用循環潛變量 (Recycled Latents)", isOn: binding.recaVSR.recycledLatents)
                                    Toggle("FP16 + SDPA (Apple Silicon MPS)", isOn: binding.recaVSR.useFP16)
                                    Toggle("色彩對齊 (Color Fix)", isOn: binding.recaVSR.colorFix)
                                }
                                TextField("自訂 ReCaVSR 權重資料夾 (留空則使用 kopper/ReCaVSR 預設目錄)", text: Binding(
                                    get: { binding.wrappedValue.recaVSR.customWeightsDir ?? "" },
                                    set: { binding.wrappedValue.recaVSR.customWeightsDir = $0.isEmpty ? nil : $0 }
                                ))

                            case .relayVSR:
                                let relayInstalled = appState.engineStatuses.first(where: { $0.kind == .relayVSR })?.isInstalled ?? false
                                HStack(spacing: 12) {
                                    Label(
                                        relayInstalled ? "RelayVSR (kopperx/RelayVSR)：已安裝" : "RelayVSR (kopperx/RelayVSR)：未安裝",
                                        systemImage: relayInstalled ? "checkmark.circle.fill" : "arrow.down.circle"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(relayInstalled ? Color.green : Color.orange)
                                    if !relayInstalled {
                                        Button("一鍵安裝 RelayVSR") {
                                            appState.installSingleEngine(.relayVSR)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(appState.isInstallingEngines)
                                    }
                                    Spacer()
                                }

                                HStack(spacing: 20) {
                                    Picker("稀疏關鍵幀接力步距 (Relay Stride)", selection: binding.relayVSR.relayStride) {
                                        Text("每 8 幀 (極致細節)").tag(8)
                                        Text("每 12 幀 (高保真)").tag(12)
                                        Text("每 15 幀 (論文標準推薦)").tag(15)
                                        Text("每 20 幀 (8GB Mac 提速)").tag(20)
                                        Text("每 24 幀 (高速長片)").tag(24)
                                        Text("每 30 幀 (極速接力)").tag(30)
                                    }
                                    .frame(maxWidth: 280)

                                    Picker("Tile 重疊像素", selection: binding.relayVSR.tileOverlap) {
                                        Text("0 px (關閉分塊)").tag(0)
                                        Text("32 px (推薦防接縫)").tag(32)
                                        Text("48 px (平滑融合)").tag(48)
                                        Text("64 px (高解析專用)").tag(64)
                                    }
                                    .frame(maxWidth: 230)
                                }

                                Picker("記憶體與雙記憶 Transformer 模式", selection: binding.relayVSR.memoryMode) {
                                    ForEach(RelayVSRMemoryMode.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }

                                HStack(spacing: 20) {
                                    Toggle("FP16 + SDPA (Apple Silicon MPS)", isOn: binding.relayVSR.useFP16)
                                    Toggle("色彩對齊 (Color Fix)", isOn: binding.relayVSR.colorFix)
                                }

                                HStack {
                                    TextField("自訂 RelayVSR 權重目錄（含 wan.safetensors & flash.safetensors）", text: Binding(
                                        get: { binding.wrappedValue.relayVSR.customWeightsDir ?? "" },
                                        set: { binding.wrappedValue.relayVSR.customWeightsDir = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("選擇資料夾") {
                                        appState.selectRelayVSRWeightsDir()
                                    }
                                }

                            case .ltx:
                                let ltxInstalled = appState.engineStatuses.first(where: { $0.kind == .ltx })?.isInstalled ?? false
                                HStack(spacing: 12) {
                                    Label(
                                        ltxInstalled ? "LTX (Lightricks/LTX-2)：已安裝" : "LTX (Lightricks/LTX-2)：未安裝",
                                        systemImage: ltxInstalled ? "checkmark.circle.fill" : "arrow.down.circle"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(ltxInstalled ? Color.green : Color.orange)
                                    if !ltxInstalled {
                                        Button("一鍵安裝 LTX") {
                                            appState.installSingleEngine(.ltx)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(appState.isInstallingEngines)
                                    }
                                    Spacer()
                                }

                                Picker("LTX 執行管線模式", selection: binding.ltx.pipelineMode) {
                                    ForEach(LTXPipelineMode.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }

                                Picker("LTX 模型規格", selection: binding.ltx.modelVariant) {
                                    ForEach(LTXModelVariant.allCases) { v in
                                        Text(v.displayName).tag(v)
                                    }
                                }

                                if binding.wrappedValue.ltx.modelVariant.recommendedMinMemoryGB > appState.hardware.totalMemoryGB {
                                    Label(
                                        "提示：\(binding.wrappedValue.ltx.modelVariant.rawValue) 建議至少 \(binding.wrappedValue.ltx.modelVariant.recommendedMinMemoryGB)GB 統一記憶體（本機為 \(appState.hardware.totalMemoryGB)GB），建議優先改選 LTX-Video 2B Distilled 並保持空間分塊開啟。",
                                        systemImage: "exclamationmark.triangle.fill"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(Color.orange)
                                }

                                HStack(spacing: 18) {
                                    HStack {
                                        Text("步數：\(binding.wrappedValue.ltx.inferenceSteps)")
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 64, alignment: .leading)
                                        Slider(
                                            value: Binding(
                                                get: { Double(binding.wrappedValue.ltx.inferenceSteps) },
                                                set: { binding.ltx.inferenceSteps.wrappedValue = Int($0.rounded()) }
                                            ),
                                            in: 4...40,
                                            step: 1
                                        )
                                    }
                                    HStack {
                                        Text(String(format: "CFG：%.1f", binding.wrappedValue.ltx.guidanceScale))
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 68, alignment: .leading)
                                        Slider(value: binding.ltx.guidanceScale, in: 1.0...7.5, step: 0.5)
                                    }
                                }

                                HStack(spacing: 18) {
                                    HStack {
                                        Text(String(format: "重繪強度 Denoise：%.2f", binding.wrappedValue.ltx.denoiseStrength))
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 145, alignment: .leading)
                                        Slider(value: binding.ltx.denoiseStrength, in: 0.10...0.85, step: 0.05)
                                    }
                                    HStack(spacing: 6) {
                                        Text("Seed").font(.caption)
                                        TextField("42", value: binding.ltx.seed, format: .number)
                                            .frame(width: 68)
                                    }
                                }

                                HStack(spacing: 18) {
                                    Toggle("空間分塊 Tiling (--tile)", isOn: binding.ltx.enableSpatialTiling)
                                    Picker("分塊尺寸", selection: binding.ltx.tilePixels) {
                                        Text("384 px (8GB)").tag(384)
                                        Text("512 px (標準)").tag(512)
                                        Text("768 px (24GB+)").tag(768)
                                    }
                                    .frame(maxWidth: 180)
                                    Toggle("BF16 / FP16 (MPS)", isOn: binding.ltx.useHalfPrecision)
                                }

                                TextField("畫質強化引導提示詞 (Prompt，自動附加下方已啟用 LoRA 觸發詞)", text: binding.ltx.prompt)

                                HStack {
                                    TextField("LTX Detailing / Pixel Spatial IC-LoRA (.safetensors，選填)", text: Binding(
                                        get: { binding.wrappedValue.ltx.detailingLoRAPath ?? "" },
                                        set: { binding.ltx.detailingLoRAPath.wrappedValue = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("選擇 IC-LoRA") {
                                        appState.selectLTXFilePicker(forDetailingLoRA: true)
                                    }
                                }

                                HStack {
                                    TextField("LTX Latent Spatial Upsampler (.safetensors，選填)", text: Binding(
                                        get: { binding.wrappedValue.ltx.spatialUpsamplerPath ?? "" },
                                        set: { binding.ltx.spatialUpsamplerPath.wrappedValue = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("選擇 Upsampler") {
                                        appState.selectLTXFilePicker(forDetailingLoRA: false)
                                    }
                                }

                                HStack {
                                    TextField("自訂 LTX 權重資料夾 (留空則自動掃描 models/)", text: Binding(
                                        get: { binding.wrappedValue.ltx.customWeightsDir ?? "" },
                                        set: { binding.ltx.customWeightsDir.wrappedValue = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("選擇資料夾") {
                                        appState.selectLTXWeightsDir()
                                    }
                                }

                            case .flashVSR:
                                Picker("FlashVSR+ 模型版本", selection: binding.flashVSR.preset) {
                                    ForEach(FlashVSRPreset.allCases) { p in
                                        Text(p.displayName).tag(p)
                                    }
                                }
                                HStack(spacing: 20) {
                                    Picker("時序壓縮率 (大動態建議調低)", selection: binding.flashVSR.temporalCompression) {
                                        Text("4 (極速標準)").tag(4)
                                        Text("2 (大動態推薦)").tag(2)
                                        Text("1 (極致連貫)").tag(1)
                                    }
                                    Picker("流式解碼視窗 (防 OOM)", selection: binding.flashVSR.decodeEvery) {
                                        Text("16 幀 (8GB Mac)").tag(16)
                                        Text("24 幀 (16GB 推薦)").tag(24)
                                        Text("32 幀 (24GB+)").tag(32)
                                    }
                                }
                                Toggle("啟用低頻小波色彩校正 (Color Fix)", isOn: binding.flashVSR.colorFix)

                            case .nvidiaVFX:
                                Picker("NVIDIA VFX 效果模式 (macOS ARM 原生移植加速)", selection: binding.nvidiaVFX.effectMode) {
                                    ForEach(NVIDIAVFXEffectMode.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }
                                Picker("去塊強度 (ArtifactReduction Mode)", selection: binding.nvidiaVFX.artifactReductionLevel) {
                                    Text("Mode 0 (溫和保真)").tag(0)
                                    Text("Mode 1 (強力去壓縮塊)").tag(1)
                                }
                                .pickerStyle(.segmented)
                                HStack {
                                    Text(String(format: "超分銳化強度：%.2f", binding.wrappedValue.nvidiaVFX.strength))
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 140, alignment: .leading)
                                    Slider(value: binding.nvidiaVFX.strength, in: 0.1...1.0, step: 0.05)
                                }
                                HStack {
                                    Text(String(format: "時空降噪強度：%.2f", binding.wrappedValue.nvidiaVFX.denoiseStrength))
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 140, alignment: .leading)
                                    Slider(value: binding.nvidiaVFX.denoiseStrength, in: 0.0...1.0, step: 0.05)
                                }

                            case .seedVR2:
                                Picker("SeedVR2 DiT 模型 (3B / 7B · GGUF / FP8)", selection: binding.seedVR2.model) {
                                    ForEach(SeedVR2Model.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }

                                if binding.wrappedValue.seedVR2.model.recommendedMinMemoryGB > appState.hardware.totalMemoryGB {
                                    Label(
                                        "提示：此模型建議至少 \(binding.wrappedValue.seedVR2.model.recommendedMinMemoryGB)GB 統一記憶體（目前本機為 \(appState.hardware.totalMemoryGB)GB），建議優先選用 3B GGUF Q4_K_M 並保持 VAE Tiling 開啟。",
                                        systemImage: "exclamationmark.triangle.fill"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                }

                                HStack(spacing: 20) {
                                    Picker("目標短邊解析度", selection: binding.seedVR2.targetResolution) {
                                        Text("720p").tag(720)
                                        Text("1080p (Full HD)").tag(1080)
                                        Text("1440p (2K)").tag(1440)
                                        Text("2160p (4K)").tag(2160)
                                    }
                                    .frame(maxWidth: 260)

                                    Picker("時序 Batch (4n+1 規則)", selection: binding.seedVR2.batchSize) {
                                        Text("1 (圖片 / 8GB 極省記憶體)").tag(1)
                                        Text("5 (16GB 推薦時序連貫)").tag(5)
                                        Text("9 (24GB 推薦)").tag(9)
                                        Text("13 (32GB+)").tag(13)
                                        Text("21 (頂配電影連貫)").tag(21)
                                    }
                                    .frame(maxWidth: 280)
                                }

                                Picker("色彩還原演算法 (防偏色)", selection: binding.seedVR2.colorCorrection) {
                                    ForEach(SeedVR2ColorCorrection.allCases) { cc in
                                        Text(cc.displayName).tag(cc)
                                    }
                                }

                                HStack(spacing: 24) {
                                    Toggle("啟用 VAE Tiling (Apple Silicon 防爆記憶體必開)", isOn: binding.seedVR2.vaeTiling)
                                    HStack(spacing: 6) {
                                        Text("隨機種子 (Seed)")
                                            .font(.caption)
                                        TextField("42", value: binding.seedVR2.seed, format: .number)
                                            .frame(width: 72)
                                    }
                                }

                                HStack {
                                    TextField("自訂 SeedVR2 權重資料夾（留空則使用內建 / 自動從 HuggingFace 下載）", text: Binding(
                                        get: { binding.wrappedValue.seedVR2.customWeightsDir ?? "" },
                                        set: { binding.wrappedValue.seedVR2.customWeightsDir = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("選擇資料夾") {
                                        appState.selectSeedVR2WeightsDir()
                                    }
                                }

                            case .waifu2x:
                                Picker("Waifu2x 模型", selection: binding.waifu2xModel) {
                                    ForEach(Waifu2xModel.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }
                                Picker("降噪等級", selection: binding.waifu2xNoise) {
                                    Text("-1 (關閉)").tag(-1)
                                    Text("0 (極輕)").tag(0)
                                    Text("1 (輕度)").tag(1)
                                    Text("2 (中度)").tag(2)
                                    Text("3 (強力)").tag(3)
                                }

                            case .realESRGAN:
                                Picker("Real-ESRGAN 模型", selection: binding.realESRGANModel) {
                                    ForEach(RealESRGANModel.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }

                            case .pytorchMPS:
                                HStack {
                                    TextField("選擇從 B站網盤下載的 .pth 權重檔路徑", text: Binding(
                                        get: { binding.wrappedValue.customModelPath ?? "" },
                                        set: { binding.wrappedValue.customModelPath = $0 }
                                    ))
                                    Button("匯入 .pth") {
                                        appState.importCustomModelPicker()
                                    }
                                }

                            case .none:
                                EmptyView()
                            }

                            Picker("多模型疊加鏈 (抗發虛 / 極致修復)", selection: binding.modelStack) {
                                ForEach(ModelStackPreset.allCases) { stack in
                                    Text(stack.rawValue).tag(stack)
                                }
                            }
                            .onChange(of: binding.wrappedValue.modelStack) { _, newStack in
                                if newStack == .none {
                                    // User explicitly chose Single Model: disable both per-segment routing AND QC auto-stack escalation!
                                    binding.outputQC.adaptiveSegmentModelRouting.wrappedValue = false
                                    binding.outputQC.allowModelStacking.wrappedValue = false
                                } else {
                                    let isAdaptive = (newStack == .celAnimeAdaptiveHybrid || newStack == .crossSeriesAutoMix)
                                    binding.outputQC.adaptiveSegmentModelRouting.wrappedValue = isAdaptive
                                    binding.outputQC.allowModelStacking.wrappedValue = true
                                }
                            }

                            if binding.wrappedValue.modelStack == .none && binding.wrappedValue.outputQC.allowModelStacking {
                                Text("⚠️ 目前已手動勾選下方 QC「允許自動升級多模型疊加」：若第 1 輪單模型質檢未達標，第 2 輪將自動升級疊加；如需全程鎖定純單模型，請取消下方 QC 勾選。")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }

                            Toggle("啟用 NVIDIA VFX 前置去塊與降噪濾鏡（於任意超分模型前即時淨化壓縮塊）", isOn: binding.nvidiaVFX.preFilterEnabled)

                            Picker("抗發虛 / 線條銳化強化 (FidelityFX CAS)", selection: binding.sharpnessMode) {
                                ForEach(UpscaleSharpnessMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }

                            if binding.wrappedValue.upscaleEngine != .seedVR2 {
                                HStack(spacing: 24) {
                                    Toggle("啟用 TTA 測試增強 (畫質略升 · 耗時 8x)", isOn: binding.ttaEnabled)
                                    HStack {
                                        Text("執行緒 (讀:算:寫)")
                                            .font(.caption)
                                        TextField("1:2:2", text: binding.threadSpec)
                                            .frame(width: 80)
                                    }
                                }
                            }
                        }
                    }
                    }

                    // Card 1.5: Dedicated Face Restoration Engine (SVFR CVPR 2025 & CodeFormer NeurIPS 2022)
                    if task.mediaType != .audio && showVisual {
                        let codeFormerInstalled = appState.engineStatuses.first(where: { $0.kind == .codeFormer })?.isInstalled ?? false
                        let svfrInstalled = appState.engineStatuses.first(where: { $0.kind == .svfr })?.isInstalled ?? false
                        let faceChainActive = binding.wrappedValue.upscaleEngine != .none
                            && (binding.wrappedValue.modelStack == .realesrganThenCodeFormer || binding.wrappedValue.modelStack == .seedvr2ThenSVFR)

                        settingsCard(title: "1.5 人臉專屬修復引擎 (SVFR CVPR 2025 時序擴散 · CodeFormer 碼本還原)", icon: "face.smiling.inverse") {
                            Picker("人臉修復引擎", selection: binding.faceRestoration.engine) {
                                ForEach(FaceRestorationEngine.allCases) { eng in
                                    Text(eng.rawValue).tag(eng)
                                }
                            }

                            HStack(spacing: 12) {
                                Label(
                                    codeFormerInstalled ? "CodeFormer：已安裝" : "CodeFormer：未安裝",
                                    systemImage: codeFormerInstalled ? "checkmark.circle.fill" : "arrow.down.circle"
                                )
                                .font(.caption)
                                .foregroundStyle(codeFormerInstalled ? Color.green : Color.orange)

                                if !codeFormerInstalled {
                                    Button("一鍵安裝 CodeFormer") {
                                        appState.installSingleEngine(.codeFormer)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(appState.isInstallingEngines)
                                }

                                Spacer().frame(width: 8)

                                Label(
                                    svfrInstalled ? "SVFR (CVPR 2025)：已安裝" : "SVFR (CVPR 2025)：未安裝",
                                    systemImage: svfrInstalled ? "checkmark.circle.fill" : "arrow.down.circle"
                                )
                                .font(.caption)
                                .foregroundStyle(svfrInstalled ? Color.green : Color.orange)

                                if !svfrInstalled {
                                    Button("一鍵安裝 SVFR") {
                                        appState.installSingleEngine(.svfr)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(appState.isInstallingEngines)
                                } else {
                                    Button("複製 SVFR 依賴與權重安裝指令") {
                                        let root = EngineManager.shared.status(for: .svfr).modelsDirectoryURL?.path
                                            ?? "\(EngineManager.shared.enginesDirectory.path)/svfr-mps/SVFR-main"
                                        let cmd = """
                                        cd "\(root)" && python3 -m venv .venv && .venv/bin/pip install -U pip && .venv/bin/pip install torch torchvision diffusers transformers einops omegaconf insightface onnxruntime ultralytics opencv-python huggingface_hub && .venv/bin/huggingface-cli download wangzhiyaoo/SVFR --local-dir models
                                        """
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(cmd, forType: .string)
                                        appState.postNotice(
                                            title: "已複製 SVFR 環境與權重一鍵安裝指令",
                                            detail: "請貼上至終端機執行：將於 SVFR 目錄自動建立獨立 .venv 並下載官方權重（macOS ARM 缺少 decord 會由 OmniScale 內建相容層自動接管）。"
                                        )
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Spacer()
                            }

                            if faceChainActive {
                                Text("🔗 已於上方「多模型疊加鏈」啟用 \(binding.wrappedValue.modelStack.shortLabel)：Pass 2 將直接採用下方人臉參數執行（自動防重複執行）。")
                                    .font(.caption)
                                    .foregroundStyle(Color.cyan)
                            } else if binding.wrappedValue.faceRestoration.isEnabled {
                                Text("支援獨立執行（可將超分設為「停用超分」）或自動接續於超分之後、RIFE 補幀之前執行，兼顧五官極致清晰與零閃爍時序連貫。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            let showCodeFormerParams = binding.wrappedValue.faceRestoration.engine == .codeFormer
                                || binding.wrappedValue.faceRestoration.engine == .auto
                                || binding.wrappedValue.modelStack == .realesrganThenCodeFormer
                            let showSVFRParams = binding.wrappedValue.faceRestoration.engine == .svfr
                                || binding.wrappedValue.faceRestoration.engine == .auto
                                || binding.wrappedValue.modelStack == .seedvr2ThenSVFR

                            if showCodeFormerParams {
                                Divider()
                                Text("CodeFormer 參數 (NeurIPS 2022 · sczhou/CodeFormer)")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)

                                HStack {
                                    Text(String(format: "保真權重 w：%.2f（0=最高畫質 · 1=最忠於原貌）", binding.wrappedValue.faceRestoration.codeFormerFidelityWeight))
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 290, alignment: .leading)
                                    Slider(value: binding.faceRestoration.codeFormerFidelityWeight, in: 0.0...1.0, step: 0.05)
                                }

                                HStack(spacing: 20) {
                                    Picker("人臉偵測器", selection: binding.faceRestoration.codeFormerDetector) {
                                        ForEach(CodeFormerFaceDetector.allCases) { det in
                                            Text(det.displayName).tag(det)
                                        }
                                    }
                                    Picker("CodeFormer 額外放大", selection: binding.faceRestoration.codeFormerUpscale) {
                                        Text("1x (接於超分後推薦)").tag(1)
                                        Text("2x (獨立人像超分)").tag(2)
                                        Text("4x (低清特寫)").tag(4)
                                    }
                                    .frame(maxWidth: 230)
                                }

                                HStack(spacing: 18) {
                                    Toggle("人臉細節二次精修 (--face_upsample)", isOn: binding.faceRestoration.codeFormerFaceUpsample)
                                    Toggle("內建 RealESRGAN 背景超分 (--bg_upsampler)", isOn: binding.faceRestoration.codeFormerBackgroundUpsampler)
                                }
                                HStack(spacing: 18) {
                                    Toggle("僅修復畫面中央主角臉 (--only_center_face)", isOn: binding.faceRestoration.codeFormerOnlyCenterFace)
                                    Toggle("輸入已為 512×512 對齊裁切臉 (--has_aligned)", isOn: binding.faceRestoration.codeFormerHasAligned)
                                }
                            }

                            if showSVFRParams {
                                Divider()
                                Text("SVFR 參數 (CVPR 2025 · wangzhiyaoo/SVFR · Stable Video Diffusion)")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)

                                Picker("統一任務模式 (--task_ids)", selection: binding.faceRestoration.svfrTaskMode) {
                                    ForEach(SVFRTaskMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }

                                HStack(spacing: 20) {
                                    HStack {
                                        Text("擴散步數：\(binding.wrappedValue.faceRestoration.svfrInferenceSteps)")
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 86, alignment: .leading)
                                        Slider(
                                            value: Binding(
                                                get: { Double(binding.wrappedValue.faceRestoration.svfrInferenceSteps) },
                                                set: { binding.faceRestoration.svfrInferenceSteps.wrappedValue = Int($0.rounded()) }
                                            ),
                                            in: 10...50,
                                            step: 1
                                        )
                                    }
                                    HStack {
                                        Text("時序重疊幀：\(binding.wrappedValue.faceRestoration.svfrOverlapFrames)")
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 96, alignment: .leading)
                                        Slider(
                                            value: Binding(
                                                get: { Double(binding.wrappedValue.faceRestoration.svfrOverlapFrames) },
                                                set: { binding.faceRestoration.svfrOverlapFrames.wrappedValue = Int($0.rounded()) }
                                            ),
                                            in: 4...12,
                                            step: 1
                                        )
                                    }
                                }

                                HStack(spacing: 20) {
                                    HStack {
                                        Text(String(format: "引導係數 CFG：%.1f", binding.wrappedValue.faceRestoration.svfrGuidanceScale))
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 112, alignment: .leading)
                                        Slider(value: binding.faceRestoration.svfrGuidanceScale, in: 1.0...7.5, step: 0.5)
                                    }
                                    HStack(spacing: 6) {
                                        Text("Seed")
                                            .font(.caption)
                                        TextField("42", value: binding.faceRestoration.svfrSeed, format: .number)
                                            .frame(width: 68)
                                    }
                                }

                                HStack(spacing: 20) {
                                    Toggle("自動偵測人臉並無縫貼回全畫面 (--crop_face_region)", isOn: binding.faceRestoration.svfrCropFaceRegion)
                                    Toggle("FP16 半精度 (Apple Silicon MPS 省記憶體)", isOn: binding.faceRestoration.svfrUseFP16)
                                }

                                if binding.wrappedValue.faceRestoration.svfrTaskMode == .fullUnified {
                                    HStack {
                                        TextField("破損區域遮罩路徑 (--mask_path，選填)", text: Binding(
                                            get: { binding.wrappedValue.faceRestoration.svfrMaskPath ?? "" },
                                            set: { binding.faceRestoration.svfrMaskPath.wrappedValue = $0.isEmpty ? nil : $0 }
                                        ))
                                        Button("選擇遮罩") {
                                            appState.selectSVFRMaskFile()
                                        }
                                    }
                                }
                            }

                            if showCodeFormerParams || showSVFRParams {
                                HStack {
                                    TextField("自訂權重資料夾（留空則使用引擎預設 weights/ 或 models/ 目錄）", text: Binding(
                                        get: { binding.wrappedValue.faceRestoration.customWeightsDir ?? "" },
                                        set: { binding.faceRestoration.customWeightsDir.wrappedValue = $0.isEmpty ? nil : $0 }
                                    ))
                                    Button("選擇資料夾") {
                                        appState.selectFaceRestorationWeightsDir()
                                    }
                                }
                            }
                        }
                    }

                    // Card 1.6: Universal LoRA / IC-LoRA Multi-Adapter Manager
                    if task.mediaType != .audio && showVisual {
                        settingsCard(title: "1.6 LoRA / IC-LoRA 多權重掛載管理器 (跨引擎：LTX · RelayVSR · ReCaVSR · FlashVSR+ · SeedVR2 · SVFR)", icon: "puzzlepiece.extension.fill") {
                            HStack(spacing: 16) {
                                Toggle("啟用 LoRA / IC-LoRA 權重掛載", isOn: binding.lora.enabled)
                                Toggle("MPS 推論前預融合權重 (零運行耗時)", isOn: binding.lora.fuseWeightsBeforeInference)
                                Spacer()
                            }

                            HStack(spacing: 10) {
                                Button(action: { appState.importLoRAPickerAndAttach() }) {
                                    Label("匯入並掛載本機 LoRA (.safetensors)", systemImage: "plus.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.indigo)
                                .controlSize(.small)

                                Button(action: {
                                    binding.lora.enabled.wrappedValue = true
                                    binding.lora.adapters.wrappedValue.append(
                                        LoRAAdapterItem(
                                            name: "LTX-2.5 Pixel Spatial IC-LoRA",
                                            filePath: "Lightricks/LTX-2.5-22b-IC-LoRA-Pixel-Spatial-Upscaler",
                                            strength: 1.0,
                                            role: .spatialUpscalerIC
                                        )
                                    )
                                }) {
                                    Label("加入 LTX IC-LoRA 預設 / HF ID", systemImage: "sparkles.rectangle.stack")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button(action: {
                                    binding.lora.enabled.wrappedValue = true
                                    binding.lora.adapters.wrappedValue.append(
                                        LoRAAdapterItem(
                                            name: "自訂 LoRA #\(binding.wrappedValue.lora.adapters.count + 1)",
                                            filePath: "",
                                            strength: 0.80,
                                            role: .detailerEnhancer
                                        )
                                    )
                                }) {
                                    Label("新增空白條目", systemImage: "plus")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Spacer()
                            }

                            if !appState.localLoRAs.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        Text("已匯入本機 LoRA：")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        ForEach(appState.localLoRAs, id: \.path) { loraURL in
                                            Button("+ \(loraURL.deletingPathExtension().lastPathComponent)") {
                                                appState.attachLoRAToSelectedTask(fileURL: loraURL)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            .fixedSize(horizontal: true, vertical: false)
                                        }
                                    }
                                }
                            }

                            if binding.wrappedValue.lora.adapters.isEmpty {
                                Text("尚未掛載任何 LoRA：可點上方按鈕匯入 `.safetensors` / `.pt` 權重，或加入 HuggingFace IC-LoRA ID；已啟用之 LoRA 會自動注入 LTX、RelayVSR、ReCaVSR、FlashVSR+、SeedVR2 與 SVFR 推論管線。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Divider()
                                ForEach(binding.lora.adapters) { $adapter in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 10) {
                                            Toggle("", isOn: $adapter.enabled)
                                                .labelsHidden()
                                            TextField("顯示名稱", text: $adapter.name)
                                                .frame(maxWidth: 210)
                                            Picker("角色", selection: $adapter.role) {
                                                ForEach(LoRARole.allCases) { r in
                                                    Text(r.displayName).tag(r)
                                                }
                                            }
                                            Spacer()
                                            Button(role: .destructive) {
                                                binding.lora.adapters.wrappedValue.removeAll { $0.id == adapter.id }
                                            } label: {
                                                Image(systemName: "trash")
                                            }
                                            .buttonStyle(.borderless)
                                        }

                                        HStack(spacing: 14) {
                                            TextField("本機 .safetensors 路徑或 HuggingFace Repo ID", text: $adapter.filePath)
                                                .font(.caption.monospaced())
                                            HStack(spacing: 6) {
                                                Text(String(format: "強度 %.2f", adapter.strength))
                                                    .font(.caption.monospacedDigit())
                                                    .frame(width: 66, alignment: .leading)
                                                Slider(value: $adapter.strength, in: 0.0...2.0, step: 0.05)
                                                    .frame(width: 130)
                                            }
                                        }

                                        TextField("選填觸發詞 Trigger Prompt（例：sharp details, film grain；留空則不附加）", text: $adapter.triggerPrompt)
                                            .font(.caption)
                                    }
                                    .padding(10)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }

                    // Card 2: Frame Interpolation & SVFI Enhancements
                    if (task.mediaType == .video || task.mediaType == .animatedImage) && showMotionHDR {
                        settingsCard(title: "2. 補幀與 SVFI 進階時序強化 (RIFE / 轉場識別 / 抽幀去重)", icon: "waveform.path.ecg") {
                            Picker("補幀引擎", selection: binding.interpolationEngine) {
                                ForEach(InterpolationEngine.allCases) { eng in
                                    Text(eng.rawValue).tag(eng)
                                }
                            }
                            .pickerStyle(.segmented)

                            if binding.wrappedValue.interpolationEngine != .none {
                                Divider()
                                HStack(spacing: 20) {
                                    Picker("RIFE 模型", selection: binding.rifeModel) {
                                        ForEach(RIFEModel.allCases) { m in
                                            Text(m.displayName).tag(m)
                                        }
                                    }
                                    Picker("補幀倍率", selection: binding.interpolationMultiplier) {
                                        Text("2x (例 24→48 / 30→60)").tag(2)
                                        Text("3x (例 24→72)").tag(3)
                                        Text("4x (例 24→96)").tag(4)
                                    }
                                    .frame(maxWidth: 240)
                                }

                                Toggle("SVFI 轉場識別保護（自動跳過切鏡，徹底消除果凍鬼影）", isOn: binding.svfi.sceneDetectionEnabled)
                                if binding.wrappedValue.svfi.sceneDetectionEnabled {
                                    HStack {
                                        Text(String(format: "轉場靈敏度閾值：%.2f", binding.wrappedValue.svfi.sceneThreshold))
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 170, alignment: .leading)
                                        Slider(value: binding.svfi.sceneThreshold, in: 0.08...0.45, step: 0.01)
                                    }
                                }

                                Toggle("SVFI 動漫抽幀去重 (Dedup) — 自動修復一拍二 / 一拍三頓挫", isOn: binding.svfi.dedupEnabled)
                                if binding.wrappedValue.svfi.dedupEnabled {
                                    HStack {
                                        Text(String(format: "重複幀判定閾值：%.4f", binding.wrappedValue.svfi.dedupThreshold))
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 170, alignment: .leading)
                                        Slider(value: binding.svfi.dedupThreshold, in: 0.002...0.025, step: 0.0005)
                                    }
                                }

                                Toggle("RIFE UHD 模式 (1080p/4K 降低顯存佔用)", isOn: binding.rifeUHDMode)
                            }

                            Divider()
                            Picker("超分與補幀順序", selection: binding.svfi.pipelineOrder) {
                                ForEach(PipelineOrder.allCases) { order in
                                    Text(order.rawValue).tag(order)
                                }
                            }
                            Toggle("bwdif 反交錯濾鏡（修復 DVD / 電視錄製隔行拉絲）", isOn: binding.svfi.deinterlaceEnabled)
                            Toggle("完整回封原始音軌、內嵌字幕與章節 (Video2X 模式)", isOn: binding.svfi.preserveAudioAndSubtitles)
                        }
                    }

                    // Card 3: 2TO5.1 / 2TO7.1 AI Surround Audio Upmix + MKV Multi-Audio-Track Management
                    if (task.mediaType == .video && showAudio) || task.mediaType == .audio {
                        settingsCard(title: "3. MKV 多聲軌管理 & AI 環繞聲升混 (2TO5.1 / 2TO7.1)", icon: "hifispeaker.2.fill") {
                            if task.mediaType == .video {
                                let tracks = task.analysis?.metadata.audioTracks ?? []
                                if tracks.count > 1 {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Label("偵測到 MKV / 影片內含 \(tracks.count) 條音訊軌（點選可切換主軌／輸出將保留語言標籤與音軌名稱）", systemImage: "music.note.list")
                                            .font(.caption.bold())
                                            .foregroundStyle(.cyan)
                                        VStack(alignment: .leading, spacing: 5) {
                                            ForEach(tracks) { tr in
                                                let isSel = (binding.wrappedValue.surround.selectedAudioTrackIndex == tr.audioIndex)
                                                Button(action: {
                                                    binding.wrappedValue.surround.selectedAudioTrackIndex = tr.audioIndex
                                                }) {
                                                    HStack(spacing: 8) {
                                                        Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                                            .foregroundStyle(isSel ? Color.cyan : Color.secondary)
                                                        Text(tr.displayLabel)
                                                            .font(.caption)
                                                            .foregroundStyle(.primary)
                                                            .lineLimit(1)
                                                        Spacer()
                                                        if let aq = task.analysis?.audioInputTracks.first(where: { $0.trackIndex == tr.audioIndex }) {
                                                            Text(String(format: "%.1f LUFS · %d/100 (%@)", aq.integratedLUFS, Int(aq.score.rounded()), aq.audioGrade.rawValue))
                                                                .font(.caption2.monospacedDigit())
                                                                .foregroundStyle(aq.passed ? Color.green : Color.orange)
                                                        }
                                                    }
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 5)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .background(
                                                        (isSel ? Color.cyan.opacity(0.16) : Color.white.opacity(0.04)),
                                                        in: RoundedRectangle(cornerRadius: 7)
                                                    )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .padding(8)
                                    .background(Color.cyan.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                                }

                                Picker("多聲軌輸出策略 (MKV 支援無損直拷全部語音軌)", selection: binding.surround.multiAudioMode) {
                                    ForEach(MultiAudioTrackMode.allCases) { m in
                                        Text(m.rawValue).tag(m)
                                    }
                                }

                                if tracks.count > 1 && binding.wrappedValue.surround.multiAudioMode != .upmixAllStereoTracks {
                                    Picker("指定主音軌 / AI 環繞升混目標軌", selection: binding.surround.selectedAudioTrackIndex) {
                                        ForEach(tracks) { tr in
                                            Text(tr.displayLabel).tag(tr.audioIndex)
                                        }
                                    }
                                }
                                Divider()
                            }

                            Toggle("啟用 2.0 → 5.1 / 7.1 AI 音源分離與去相關環繞混音", isOn: binding.surround.enabled)

                            if binding.wrappedValue.surround.enabled {
                                Divider()
                                HStack(spacing: 20) {
                                    Picker("目標聲道佈局", selection: binding.surround.targetChannels) {
                                        ForEach(SurroundChannelLayout.allCases) { layout in
                                            Text(layout.displayName).tag(layout)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                }

                                Picker("AI 分離模型 (已內建 6 套預訓練權重)", selection: binding.surround.model) {
                                    ForEach(SurroundSeparationModel.allCases) { m in
                                        Text(m.displayName).tag(m)
                                    }
                                }

                                if task.mediaType == .video {
                                    Picker("與影片超分協同模式", selection: binding.surround.executionMode) {
                                        ForEach(SurroundExecutionMode.allCases) { mode in
                                            Text(mode.rawValue).tag(mode)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                }

                                HStack(spacing: 20) {
                                    Picker("推論硬體排程", selection: binding.surround.hardwareDevice) {
                                        ForEach(SurroundHardwareDevice.allCases) { dev in
                                            Text(dev.displayName).tag(dev)
                                        }
                                    }
                                    Picker("輸出音訊編碼", selection: binding.surround.outputCodec) {
                                        ForEach(SurroundAudioCodec.allCases) { c in
                                            Text(c.displayName).tag(c)
                                        }
                                    }
                                }

                                if binding.wrappedValue.surround.targetChannels == .surround71
                                    && ((binding.wrappedValue.encoder.outputContainer != .mkv && binding.wrappedValue.surround.outputCodec == .flac)
                                        || binding.wrappedValue.surround.outputCodec == .eac3
                                        || binding.wrappedValue.surround.outputCodec == .ac3) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "info.circle.fill")
                                            .foregroundStyle(.cyan)
                                        Text("7.1 封裝保護：無損 7.1 FLAC 建議選用 MKV 容器；若輸出 MP4 或選 E-AC-3/AC-3，系統將自動轉封為高相容 7.1 AAC 640kbps 以防止播放器中途斷音。")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if task.mediaType == .video && binding.wrappedValue.encoder.outputContainer != .mkv {
                                            Button("切為 MKV 無損 7.1") {
                                                binding.encoder.outputContainer.wrappedValue = .mkv
                                                binding.surround.outputCodec.wrappedValue = .flac
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                    }
                                    .padding(8)
                                    .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                                }

                                HStack(spacing: 24) {
                                    if task.mediaType == .video {
                                        Toggle("保留原始 2.0 音軌作為第二音軌切換", isOn: binding.surround.keepOriginalAudioTrack)
                                    }
                                    Toggle("長片低記憶體 FFmpeg 串流混音保護 (8GB Mac 推薦)", isOn: binding.surround.memorySafeFFmpegMix)
                                }

                                Toggle("分離分軌 (speech/music/sfx 等) 自動轉移至獨立資料夾並刪除原 temp", isOn: binding.surround.exportSeparatedStems)

                                HStack {
                                    Spacer()
                                    Button(action: { appState.launchSurroundWebMixer() }) {
                                        Label("開啟 2TO5.1 完整互動混音台 (Vue 3 Web GUI)", systemImage: "slider.vertical.3")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    // Card 3.5: AudioSR (48 kHz AI Audio Super-Resolution) + FxSound (Native macOS ARM DSP)
                    if (task.mediaType == .video && showAudio) || task.mediaType == .audio {
                        let audioSRInstalled = appState.engineStatuses.first(where: { $0.kind == .audioSR })?.isInstalled ?? false
                        settingsCard(title: "3.5 音訊超分與母帶強化 (AudioSR 48 kHz AI 超分 · FxSound macOS ARM DSP)", icon: "waveform.and.magnifyingglass") {
                            // Part A: AudioSR
                            HStack(spacing: 12) {
                                Toggle("啟用 AudioSR 48 kHz AI 音訊超分辨率（重建低碼率/老片遺失之 8–24 kHz 高頻泛音）", isOn: binding.audioSR.enabled)
                                Spacer()
                            }

                            HStack(spacing: 12) {
                                Label(
                                    audioSRInstalled ? "AudioSR：已安裝" : "AudioSR：未安裝",
                                    systemImage: audioSRInstalled ? "checkmark.circle.fill" : "arrow.down.circle"
                                )
                                .font(.caption)
                                .foregroundStyle(audioSRInstalled ? Color.green : Color.orange)

                                if !audioSRInstalled {
                                    Button("一鍵安裝 AudioSR") {
                                        appState.installSingleEngine(.audioSR)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(appState.isInstallingEngines)
                                }
                                Spacer()
                            }

                            if binding.wrappedValue.audioSR.enabled {
                                Picker("AudioSR 模型版本", selection: binding.audioSR.modelVariant) {
                                    ForEach(AudioSRModelVariant.allCases) { v in
                                        Text(v.displayName).tag(v)
                                    }
                                }

                                HStack(spacing: 18) {
                                    HStack {
                                        Text("DDIM 步數：\(binding.wrappedValue.audioSR.ddimSteps)")
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 96, alignment: .leading)
                                        Slider(
                                            value: Binding(
                                                get: { Double(binding.wrappedValue.audioSR.ddimSteps) },
                                                set: { binding.audioSR.ddimSteps.wrappedValue = Int($0.rounded()) }
                                            ),
                                            in: 20...100,
                                            step: 5
                                        )
                                    }
                                    HStack {
                                        Text(String(format: "引導係數：%.1f", binding.wrappedValue.audioSR.guidanceScale))
                                            .font(.caption.monospacedDigit())
                                            .frame(width: 90, alignment: .leading)
                                        Slider(value: binding.audioSR.guidanceScale, in: 1.5...6.0, step: 0.5)
                                    }
                                }

                                HStack(spacing: 18) {
                                    Picker("滑動分窗長度 (長片防 OOM)", selection: binding.audioSR.chunkSeconds) {
                                        Text("5.12 秒 (8GB Mac 推薦)").tag(5.12)
                                        Text("10.24 秒 (標準最佳連貫)").tag(10.24)
                                    }
                                    .frame(maxWidth: 260)

                                    Picker("推論裝置", selection: binding.audioSR.device) {
                                        Text("Apple MPS (GPU)").tag(SurroundHardwareDevice.mps)
                                        Text("CPU (相容回退)").tag(SurroundHardwareDevice.cpu)
                                    }
                                    .frame(maxWidth: 210)

                                    Toggle("保留真立體聲 (L/R 獨立超分)", isOn: binding.audioSR.preserveStereo)
                                }
                            }

                            Divider()

                            // Part B: FxSound (Native macOS ARM DfxDsp Port - Zero Download!)
                            HStack(spacing: 12) {
                                Toggle("啟用 FxSound 音質強化器（App Core 內建 macOS ARM 原生移植 · 免下載）", isOn: binding.fxSound.enabled)
                                Spacer()
                                Label("原生就緒", systemImage: "checkmark.seal.fill")
                                    .font(.caption2.bold())
                                    .foregroundStyle(Color.green)
                            }

                            if binding.wrappedValue.fxSound.enabled {
                                Picker("FxSound 風格預設", selection: Binding(
                                    get: { binding.wrappedValue.fxSound.preset },
                                    set: { newPreset in
                                        var copy = binding.wrappedValue.fxSound
                                        copy.applyPreset(newPreset)
                                        binding.fxSound.wrappedValue = copy
                                    }
                                )) {
                                    ForEach(FxSoundPreset.allCases) { p in
                                        Text(p.rawValue).tag(p)
                                    }
                                }

                                // 5 Authentic FxSound Enhancement Sliders (0 ... 10)
                                VStack(spacing: 6) {
                                    HStack(spacing: 16) {
                                        fxSliderRow(label: "清晰度 Clarity", value: binding.fxSound.clarity)
                                        fxSliderRow(label: "空間感 Ambience", value: binding.fxSound.ambience)
                                    }
                                    HStack(spacing: 16) {
                                        fxSliderRow(label: "環繞聲場 Surround", value: binding.fxSound.surroundSound)
                                        fxSliderRow(label: "動態提升 DynBoost", value: binding.fxSound.dynamicBoost)
                                    }
                                    HStack(spacing: 16) {
                                        fxSliderRow(label: "重低音 Bass Boost", value: binding.fxSound.bassBoost)
                                        Toggle("啟用 -1.0 dBTP 防削波限幅器 (保護 EBU R128 評分)", isOn: binding.fxSound.truePeakLimiterEnabled)
                                            .font(.caption)
                                    }
                                }

                                // 9-Band FxSound Graphic Equalizer (60 Hz - 16 kHz)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("FxSound 9 段圖形均衡器 (Graphic EQ · -12 至 +12 dB)")
                                            .font(.caption.bold())
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button("EQ 歸零") {
                                            binding.fxSound.eqBandsDB.wrappedValue = Array(repeating: 0.0, count: 9)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    let bandLabels = ["60Hz", "170Hz", "310Hz", "600Hz", "1kHz", "3kHz", "6kHz", "12kHz", "16kHz"]
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 6) {
                                        ForEach(0..<9, id: \.self) { bandIdx in
                                            HStack(spacing: 4) {
                                                Text(bandLabels[bandIdx])
                                                    .font(.caption2.monospacedDigit())
                                                    .frame(width: 38, alignment: .leading)
                                                Slider(
                                                    value: Binding(
                                                        get: { bandIdx < binding.wrappedValue.fxSound.eqBandsDB.count ? binding.wrappedValue.fxSound.eqBandsDB[bandIdx] : 0.0 },
                                                        set: { newVal in
                                                            var eq = binding.wrappedValue.fxSound.eqBandsDB
                                                            while eq.count < 9 { eq.append(0.0) }
                                                            eq[bandIdx] = newVal
                                                            binding.fxSound.eqBandsDB.wrappedValue = eq
                                                            binding.fxSound.preset.wrappedValue = .custom
                                                        }
                                                    ),
                                                    in: -12.0...12.0,
                                                    step: 0.5
                                                )
                                                Text(String(format: "%+.0f", bandIdx < binding.wrappedValue.fxSound.eqBandsDB.count ? binding.wrappedValue.fxSound.eqBandsDB[bandIdx] : 0.0))
                                                    .font(.caption2.monospacedDigit())
                                                    .frame(width: 24, alignment: .trailing)
                                            }
                                        }
                                    }
                                }
                                .padding(10)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }

                    // Card 4: Output Quality Inspection (15-60s Auto Sample + Auto Reprocess)
                    if task.mediaType == .video && showQCExport {
                        settingsCard(title: "4. 輸出質量自動檢測與不佳自動重處理（自動剪出全片 15–60 秒）", icon: "checkmark.shield.fill") {
                            Picker("質檢策略", selection: binding.outputQC.mode) {
                                ForEach(OutputQCMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }

                            if binding.wrappedValue.outputQC.mode != .disabled {
                                Divider()
                                HStack {
                                    Text("自動抽檢片段長度：\(binding.wrappedValue.outputQC.sampleDurationSeconds) 秒")
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 190, alignment: .leading)
                                    Slider(value: Binding(
                                        get: { Double(binding.wrappedValue.outputQC.sampleDurationSeconds) },
                                        set: { binding.wrappedValue.outputQC.sampleDurationSeconds = Int($0) }
                                    ), in: 15...60, step: 5)
                                }

                                HStack {
                                    Text(String(format: "達標最低畫質評分：%.0f / 100", binding.wrappedValue.outputQC.minPassScore))
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 190, alignment: .leading)
                                    Slider(value: binding.outputQC.minPassScore, in: 55...90, step: 1)
                                }

                                HStack(spacing: 20) {
                                    Toggle("免授權自動反覆調參重跑", isOn: binding.outputQC.autoReprocessIfPoor)
                                    Toggle("允許自動升級多模型疊加", isOn: binding.outputQC.allowModelStacking)
                                }
                                HStack(spacing: 20) {
                                    Toggle("分步管線：先畫質達標 (QC OK) 再補 FPS (提速 2.5x)", isOn: binding.outputQC.stagedQualityFirstBeforeFPS)
                                    let adaptiveStackSelected = binding.wrappedValue.modelStack == .celAnimeAdaptiveHybrid
                                        || binding.wrappedValue.modelStack == .crossSeriesAutoMix
                                    Toggle("分段智能多模調度（僅於選用分段/跨系列疊加時生效）", isOn: binding.outputQC.adaptiveSegmentModelRouting)
                                        .disabled(!adaptiveStackSelected)
                                }
                                Toggle("啟用 FFmpeg libvmaf / SSIM 客觀交叉驗證（結果併入質檢報告 · 略增抽檢耗時）", isOn: binding.outputQC.enableVMAFCrossCheck)
                                if binding.wrappedValue.outputQC.autoReprocessIfPoor {
                                    Picker("最多自動優化輪次（只顯示提示，免確認）", selection: binding.outputQC.maxAutoRetries) {
                                        Text("1 輪").tag(1)
                                        Text("2 輪").tag(2)
                                        Text("3 輪 (推薦)").tag(3)
                                        Text("4 輪").tag(4)
                                        Text("5 輪 (極致)").tag(5)
                                    }
                                    .frame(maxWidth: 360)
                                }

                                Text("系統會從全片 25% / 50% / 70% 處自動挑選最具細節的 15–60 秒片段進行前後畫質比對（清晰度、殘留塊效應、噪點、偏色、色帶與補幀鬼影）；若未達標則自動調整降噪/模型/轉場閾值並重試。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Card 4.5: SDR2HDR Desktop + HDR10 -> Dolby Vision Profile 8.1
                    if task.mediaType == .video && showMotionHDR {
                        settingsCard(title: "4.5 SDR → HDR10 & Dolby Vision 8.1 雙向轉換 (PQ/BT.2020 · RPU)", icon: "sun.max.fill") {
                            Toggle("啟用 SDR → HDR10 轉換（可與超分/補幀/2TO5.1 一體直出，或獨立高速直轉）", isOn: binding.hdr.enabled)

                            if binding.wrappedValue.hdr.enabled {
                                Picker("HDR10 映射風格", selection: binding.hdr.style) {
                                    ForEach(SDR2HDRStyle.allCases) { st in
                                        Text(st.displayName).tag(st)
                                    }
                                }
                                .onChange(of: binding.wrappedValue.hdr.effectivePeakNits) { _, newPeak in
                                    if binding.wrappedValue.hdr.hdrToDolbyVision.enabled {
                                        binding.hdr.hdrToDolbyVision.targetPeakNits.wrappedValue = max(400, Int(newPeak.rounded()))
                                    }
                                }
                                Toggle("啟用分場景自適應 HDR 調校（暗場保黑 / 暗底霓虹高光爆發 / 白晝防過曝）", isOn: binding.hdr.perSceneAdaptive)
                                Text("自動依每個場景亮度動態切換專屬 3D LUT 與 PQ 曲線：暗場夜景鎖 BT.1886 Gamma 2.4 保深黑不發灰、暗底高光/特效衝高光峰值、大白晝/雪景平滑壓高光防刺眼。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Picker("杜比視界 (Dolby Vision) → HDR10 處理", selection: binding.hdr.dolbyVisionMode) {
                                    ForEach(DolbyVisionHDRMode.allCases) { m in
                                        Text(m.rawValue).tag(m)
                                    }
                                }
                                HStack(spacing: 24) {
                                    Toggle("HDR 前置輕度去色帶 (Deband)", isOn: binding.hdr.preDeband)
                                    Toggle("HDR 前置輕度降噪 (hqdn3d)", isOn: binding.hdr.preDenoise)
                                    Toggle("自訂曲線微調", isOn: binding.hdr.useCustomCurve)
                                }
                                if binding.wrappedValue.hdr.useCustomCurve && binding.wrappedValue.hdr.style != .vivid {
                                    HStack {
                                        Text(String(format: "Gamma：%.2f", binding.wrappedValue.hdr.gamma))
                                            .font(.caption.monospacedDigit()).frame(width: 150, alignment: .leading)
                                        Slider(value: binding.hdr.gamma, in: 2.00...2.50, step: 0.05)
                                    }
                                    HStack {
                                        Text(String(format: "漫反射基準：%.0f nit", binding.wrappedValue.hdr.baseNits))
                                            .font(.caption.monospacedDigit()).frame(width: 150, alignment: .leading)
                                        Slider(value: binding.hdr.baseNits, in: 140...300, step: 5)
                                    }
                                    HStack {
                                        Text(String(format: "目標峰值亮度：%.0f nit", binding.wrappedValue.hdr.peakNits))
                                            .font(.caption.monospacedDigit()).frame(width: 150, alignment: .leading)
                                        Slider(value: binding.hdr.peakNits, in: 400...1500, step: 50)
                                    }
                                }
                            }

                            Divider()

                            Toggle(
                                binding.wrappedValue.hdr.enabled
                                    ? "SDR → HDR10 完成後繼續執行 HDR10 → Dolby Vision Profile 8.1（雙階無損串聯直出）"
                                    : "啟用 HDR10 → Dolby Vision Profile 8.1 升級（無損注入動態 L1 RPU · 相容 HDR10 與 Apple TV / Infuse / OLED）",
                                isOn: binding.hdr.hdrToDolbyVision.enabled
                            )
                            .onChange(of: binding.wrappedValue.hdr.hdrToDolbyVision.enabled) { _, enabled in
                                if enabled && binding.wrappedValue.hdr.enabled {
                                    binding.hdr.hdrToDolbyVision.targetPeakNits.wrappedValue = max(400, Int(binding.wrappedValue.hdr.effectivePeakNits.rounded()))
                                }
                            }

                            if binding.wrappedValue.hdr.enabled && binding.wrappedValue.hdr.hdrToDolbyVision.enabled {
                                HStack(spacing: 8) {
                                    Image(systemName: "link.circle.fill")
                                        .foregroundStyle(.purple)
                                    Text("雙階串聯已就緒：Step 1 SDR → HDR10 (10-bit HEVC PQ · \(Int(binding.wrappedValue.hdr.effectivePeakNits.rounded())) nit) → Step 2 自動接續無損注入 Dolby Vision 8.1 動態 L1 RPU（零二次視訊重編碼，保留全部多聲軌與 2TO5.1/7.1）")
                                        .font(.caption)
                                        .foregroundStyle(.purple)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            }

                            if binding.wrappedValue.hdr.hdrToDolbyVision.enabled {
                                Picker("動態元資料生成模式", selection: binding.hdr.hdrToDolbyVision.mode) {
                                    ForEach(HDRToDolbyVisionMode.allCases) { m in
                                        Text(m.rawValue).tag(m)
                                    }
                                }
                                Picker("杜比視界 CM 版本", selection: binding.hdr.hdrToDolbyVision.cmVersion) {
                                    ForEach(DolbyVisionCMVersion.allCases) { v in
                                        Text(v.displayName).tag(v)
                                    }
                                }
                                HStack(spacing: 20) {
                                    Picker("母帶目標峰值亮度", selection: binding.hdr.hdrToDolbyVision.targetPeakNits) {
                                        Text("600 nit").tag(600)
                                        Text("1000 nit (標準推薦)").tag(1000)
                                        Text("1500 nit").tag(1500)
                                        Text("2000 nit").tag(2000)
                                        Text("4000 nit (高階母帶)").tag(4000)
                                    }
                                    .frame(maxWidth: 260)

                                    Picker("Level 5 上下黑邊裁切 (px)", selection: binding.hdr.hdrToDolbyVision.cropTopBottomPx) {
                                        Text("0 px (全滿畫面)").tag(0)
                                        Text("132 px (2.35:1)").tag(132)
                                        Text("140 px (2.39:1 4K)").tag(140)
                                        Text("276 px (2.39:1 4K 寬銀幕)").tag(276)
                                    }
                                    .frame(maxWidth: 260)
                                }
                                let doviInstalled = appState.engineStatuses.first(where: { $0.kind == .doviTool })?.isInstalled ?? false
                                if !doviInstalled {
                                    HStack(spacing: 8) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundStyle(.orange)
                                        Text("本機尚未安裝 `dovi_tool`，無法注入 Dolby Vision RPU（若走串聯管線將自動保留 Step 1 HDR10 成品）。")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                        Spacer()
                                        Button("一鍵安裝 dovi_tool") {
                                            appState.installSingleEngine(.doviTool)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.orange)
                                        .controlSize(.mini)
                                        .disabled(appState.isInstallingEngines)
                                    }
                                    .padding(8)
                                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                                }
                                Text("支援「已有 HDR10 影片零重編碼直轉 Dolby Vision 8.1」或「SDR → HDR10 → Dolby Vision 8.1 一步直出」，並自動寫入 MP4 `dvh1`+`dvcC` 與 MKV `BlockAdditionMapping` 確保播放器點燈。")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Card 5: Apple Silicon Hardware Encoding & Output
                    if showQCExport || task.mediaType == .audio {
                    settingsCard(title: "5. 輸出封裝與 Apple Silicon 硬體編碼", icon: "externaldrive.fill.badge.checkmark") {
                        if task.mediaType == .video {
                            Picker("視訊編碼器", selection: binding.encoder.videoEncoder) {
                                ForEach(VideoEncoder.allCases) { enc in
                                    Text(enc.displayName).tag(enc)
                                }
                            }
                            Picker("碼率控制模式", selection: binding.encoder.rateControlMode) {
                                ForEach(VideoRateControlMode.allCases) { rc in
                                    Text(rc.rawValue).tag(rc)
                                }
                            }
                            .pickerStyle(.segmented)

                            if binding.wrappedValue.encoder.rateControlMode == .vbr {
                                HStack {
                                    Text(binding.wrappedValue.encoder.vbrTargetBitrateMbps <= 0.4
                                         ? "VBR 目標碼率：智能自適應 (依解析度/幀率自動計算，峰值 1.75x)"
                                         : String(format: "VBR 目標碼率：%.1f Mbps (峰值 %.1f Mbps)",
                                                  binding.wrappedValue.encoder.vbrTargetBitrateMbps,
                                                  binding.wrappedValue.encoder.vbrTargetBitrateMbps * 1.75))
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 310, alignment: .leading)
                                    Slider(value: binding.encoder.vbrTargetBitrateMbps, in: 0...50, step: 1)
                                }
                            }
                            HStack {
                                Text("畫質品質係數：\(binding.wrappedValue.encoder.quality) / 100")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 170, alignment: .leading)
                                Slider(value: Binding(
                                    get: { Double(binding.wrappedValue.encoder.quality) },
                                    set: { binding.wrappedValue.encoder.quality = Int($0) }
                                ), in: 40...95, step: 1)
                            }
                            HStack(spacing: 24) {
                                Toggle("10-bit 色深 (有效消除動漫暗部色帶)", isOn: binding.encoder.tenBitEnabled)
                                Picker("分段幀數 (防 SSD 爆滿)", selection: binding.encoder.chunkFrames) {
                                    Text("120 幀 (極省空間)").tag(120)
                                    Text("180 幀 (8GB 平衡)").tag(180)
                                    Text("240 幀").tag(240)
                                    Text("300 幀 (16GB+ 高速推薦)").tag(300)
                                }
                                .frame(maxWidth: 260)
                            }
                        }

                        Picker("輸出封裝格式", selection: binding.encoder.outputContainer) {
                            ForEach(OutputContainer.allCases) { c in
                                Text(c.displayName).tag(c)
                            }
                        }
                        .pickerStyle(.segmented)

                        if task.mediaType == .video && binding.wrappedValue.encoder.outputContainer == .mkv {
                            Divider()
                            let mkvMergeURL = MKVToolNixMuxer.locateMKVMerge()
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Label(
                                        mkvMergeURL != nil
                                            ? "MKVToolNix (mkvmerge)：已偵測就緒"
                                            : "MKVToolNix (mkvmerge)：未安裝（將自動回退 FFmpeg 封裝）",
                                        systemImage: mkvMergeURL != nil ? "shippingbox.fill" : "wrench.and.screwdriver"
                                    )
                                    .font(.caption.bold())
                                    .foregroundStyle(mkvMergeURL != nil ? Color.green : Color.orange)
                                    Spacer()
                                    if mkvMergeURL == nil {
                                        Button("複製 brew install mkvtoolnix") {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString("brew install mkvtoolnix", forType: .string)
                                            appState.postNotice(
                                                title: "已複製 MKVToolNix 安裝指令",
                                                detail: "請於終端機執行 `brew install mkvtoolnix`，安裝完成後點擊「引擎與模型庫 → 重新掃描」即可自動啟用 mkvmerge 專業封裝。"
                                            )
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }

                                Toggle("輸出 .mkv 時優先使用 MKVToolNix (mkvmerge) 無損封裝（完整保留章節 / ASS 字體附件 / Dolby Vision 標頭 / 7.1 索引）", isOn: binding.mkvToolNix.preferMKVToolNixMuxer)

                                if binding.wrappedValue.mkvToolNix.preferMKVToolNixMuxer {
                                    HStack(spacing: 18) {
                                        Toggle("保留章節 (Chapters)", isOn: binding.mkvToolNix.preserveChapters)
                                        Toggle("保留 ASS 字體與封面附件", isOn: binding.mkvToolNix.preserveAttachments)
                                        Toggle("寫入軌統計標籤", isOn: binding.mkvToolNix.writeTrackStatisticsTags)
                                    }
                                    HStack(spacing: 14) {
                                        TextField("選填 MKV 影片標題 (--title)", text: Binding(
                                            get: { binding.wrappedValue.mkvToolNix.customTitle ?? "" },
                                            set: { binding.mkvToolNix.customTitle.wrappedValue = $0.isEmpty ? nil : $0 }
                                        ))
                                        TextField("主音軌語言覆寫 (如 yue / chi / jpn / eng)", text: Binding(
                                            get: { binding.wrappedValue.mkvToolNix.defaultAudioLanguageOverride ?? "" },
                                            set: { binding.mkvToolNix.defaultAudioLanguageOverride.wrappedValue = $0.isEmpty ? nil : $0 }
                                        ))
                                        .frame(maxWidth: 260)
                                    }
                                }
                            }
                        }
                    }
                    }
                    }
                    .padding(22)
                    .id(selectedSection)
                    .transition(.asymmetric(
                        insertion: .move(edge: slideForward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: slideForward ? .leading : .trailing).combined(with: .opacity)
                    ))
                }
                .animation(.spring(response: 0.30, dampingFraction: 0.84), value: selectedSection)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 40, coordinateSpace: .local)
                        .onEnded { value in
                            guard task.mediaType != .audio else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            // Horizontal-dominant swipe guard so vertical scroll & Slider drags never misfire
                            if abs(dx) > 68 && abs(dx) > abs(dy) * 1.8 {
                                stepSection(delta: dx < 0 ? 1 : -1)
                            }
                        }
                )
            }
            .onChange(of: task.id) { _, _ in
                if task.mediaType == .audio {
                    selectedSection = .audio
                } else if selectedSection == .audio {
                    selectedSection = .visual
                }
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("請先從左側任務佇列加入並選擇一個媒體檔案")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func activePipelineSummaryBar(task: MediaTaskItem, config: ProcessingConfig) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if task.mediaType != .audio {
                    pipelinePill(
                        label: config.upscaleEngine == .none
                            ? "超分：關閉"
                            : "\(config.upscaleEngine.rawValue.components(separatedBy: " ").first ?? config.upscaleEngine.rawValue) \(config.upscaleEngine == .seedVR2 ? "\(config.seedVR2.targetResolution)p" : "\(config.scaleFactor)x")",
                        icon: "sparkles",
                        color: config.upscaleEngine == .none ? Color.gray : Color.purple,
                        target: .visual
                    )
                    if config.modelStack != .none {
                        pipelinePill(label: config.modelStack.shortLabel, icon: "square.stack.3d.up.fill", color: Color.indigo, target: .visual)
                    }
                    if config.faceRestoration.isEnabled {
                        pipelinePill(label: config.faceRestoration.engine.shortLabel, icon: "face.smiling.inverse", color: Color.pink, target: .visual)
                    }
                    if config.lora.isActive {
                        pipelinePill(label: "LoRA ×\(config.lora.activeAdapters.count)", icon: "puzzlepiece.extension.fill", color: Color.mint, target: .visual)
                    }
                }
                if task.mediaType == .video || task.mediaType == .animatedImage {
                    if config.interpolationEngine != .none {
                        pipelinePill(label: "RIFE \(config.interpolationMultiplier)x", icon: "waveform.path.ecg", color: Color.blue, target: .motionHDR)
                    }
                }
                if task.mediaType == .video {
                    if config.hdr.enabled && config.hdr.hdrToDolbyVision.enabled {
                        pipelinePill(label: "SDR→HDR10→DV 8.1", icon: "sun.max.fill", color: Color.orange, target: .motionHDR)
                    } else if config.hdr.hdrToDolbyVision.enabled {
                        pipelinePill(label: "HDR→DV 8.1", icon: "sun.max.fill", color: Color.orange, target: .motionHDR)
                    } else if config.hdr.enabled {
                        pipelinePill(label: "HDR10 (\(config.hdr.style.rawValue))", icon: "sun.max.fill", color: Color.yellow, target: .motionHDR)
                    }
                }
                if task.mediaType == .video || task.mediaType == .audio {
                    if config.audioSR.enabled {
                        pipelinePill(label: "AudioSR 48k", icon: "waveform.and.magnifyingglass", color: Color.teal, target: .audio)
                    }
                    if config.surround.enabled {
                        pipelinePill(label: "2TO\(config.surround.targetChannels.shortLabel)", icon: "hifispeaker.2.fill", color: Color.cyan, target: .audio)
                    }
                    if config.fxSound.enabled {
                        pipelinePill(label: "FxSound", icon: "slider.vertical.3", color: Color.green, target: .audio)
                    }
                }
                if task.mediaType == .video {
                    let mkvReady = config.encoder.outputContainer == .mkv && config.mkvToolNix.preferMKVToolNixMuxer && MKVToolNixMuxer.locateMKVMerge() != nil
                    pipelinePill(
                        label: mkvReady ? "MKV (mkvmerge)" : config.encoder.outputContainer.rawValue.uppercased(),
                        icon: "shippingbox.fill",
                        color: Color.secondary,
                        target: .qcExport
                    )
                    if config.topazHandoff.isEnabled {
                        pipelinePill(label: "Topaz \(config.topazHandoff.direction.shortLabel)", icon: "arrow.left.arrow.right.circle.fill", color: Color.orange, target: .qcExport)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func swiftSlidingSectionBar(task: MediaTaskItem, config: ProcessingConfig) -> some View {
        HStack(spacing: 6) {
            Button(action: { stepSection(delta: -1) }) {
                Image(systemName: "chevron.left")
                    .font(.caption.bold())
                    .frame(width: 24, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(selectedSection == SettingsSection.allCases.first)
            .help("上一個分頁（或向左滑動）")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(SettingsSection.allCases) { sec in
                        let isSel = (selectedSection == sec)
                        let badge = activeBadgeCount(for: sec, task: task, config: config)
                        Button(action: { switchSection(to: sec) }) {
                            HStack(spacing: 5) {
                                Image(systemName: sec.iconName)
                                    .font(.caption2.bold())
                                Text(sec.rawValue)
                                    .font(.caption.weight(isSel ? .semibold : .regular))
                                if badge > 0 {
                                    Text("\(badge)")
                                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                                        .foregroundStyle(isSel ? Color.purple : Color.white)
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1)
                                        .background(isSel ? Color.white.opacity(0.92) : Color.purple.opacity(0.75), in: Capsule())
                                }
                            }
                            .foregroundStyle(isSel ? Color.white : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background {
                                if isSel {
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: sec == .swiftNative ? [Color.orange, Color.pink] : [Color.purple, Color.indigo],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .matchedGeometryEffect(id: "ActiveSettingsTabPill", in: sectionTabNamespace)
                                        .shadow(color: (sec == .swiftNative ? Color.orange : Color.purple).opacity(0.28), radius: 4, y: 1)
                                } else {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.05))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(sec.shortcutKey, modifiers: [.command])
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(3)
                .background(Color.primary.opacity(0.04), in: Capsule())
            }

            Button(action: { stepSection(delta: 1) }) {
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .frame(width: 24, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(selectedSection == SettingsSection.allCases.last)
            .help("下一個分頁（或向右滑動 · 支援 ⌘1–⌘6）")
        }
    }

    private func swiftNativeControlCard(task: MediaTaskItem, binding: Binding<ProcessingConfig>) -> some View {
        let hw = appState.hardware
        let mkvPath = MKVToolNixMuxer.locateMKVMerge()?.path
        return settingsCard(title: "Swift 原生引擎與 Apple Silicon 核心控制台（100% 編譯原生 · 零 Python 延遲）", icon: "swift") {
            // 1. Apple Silicon Hardware & Memory Telemetry
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("\(hw.chipName) (\(hw.architecture.uppercased())) · \(hw.totalMemoryGB)GB 統一記憶體 · \(hw.processorCount) 核心", systemImage: "cpu.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(Color.orange)
                    Text(String(format: "可用 SSD：%.1f GB  |  Tile：%d px  |  分段：%d 幀  |  執行緒：%@", hw.availableDiskGB, binding.wrappedValue.tileSize, binding.wrappedValue.encoder.chunkFrames, binding.wrappedValue.threadSpec))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("一鍵套用 Apple Silicon 最佳化") {
                    let metaW = task.analysis?.metadata.width ?? 1920
                    let metaH = task.analysis?.metadata.height ?? 1080
                    binding.tileSize.wrappedValue = hw.recommendedTileSize(forWidth: metaW, height: metaH, engine: binding.wrappedValue.upscaleEngine)
                    binding.threadSpec.wrappedValue = hw.recommendedThreadSpec
                    binding.encoder.chunkFrames.wrappedValue = hw.recommendedChunkFrames
                    binding.encoder.videoEncoder.wrappedValue = .hevcVideoToolbox
                    binding.encoder.rateControlMode.wrappedValue = .vbr
                    appState.postNotice(
                        title: "已套用 Apple Silicon 原生最佳化",
                        detail: "已針對 \(hw.chipName) (\(hw.totalMemoryGB)GB) 自動鎖定 Tile=\(binding.wrappedValue.tileSize)、分段=\(binding.wrappedValue.encoder.chunkFrames) 幀、HEVC VideoToolbox VBR 與最佳執行緒。"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))

            Divider()

            // 2. Native Swift Core Modules Quick Cockpit (2x2 Grid)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                // Module A: Apple VideoToolbox Hardware Encoder
                VStack(alignment: .leading, spacing: 6) {
                    Label("Apple VideoToolbox 硬體編碼", systemImage: "bolt.horizontal.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Color.purple)
                    if task.mediaType == .video {
                        Toggle("10-bit HEVC 抗色帶 (Main10)", isOn: binding.encoder.tenBitEnabled)
                            .font(.caption)
                        Text("目前編碼：\(binding.wrappedValue.encoder.videoEncoder.rawValue) · \(binding.wrappedValue.encoder.rateControlMode.rawValue)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("純圖片/音訊模式：自動啟用 CoreGraphics / Accelerate 原生運算。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Module B: Native Swift SDR2HDR + Dolby Vision 8.1 Box Injector
                VStack(alignment: .leading, spacing: 6) {
                    Label("Swift 原生 SDR2HDR + DV 8.1", systemImage: "sun.max.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Color.orange)
                    if task.mediaType == .video {
                        Toggle("SDR → HDR10 (49³ 3D LUT)", isOn: binding.hdr.enabled)
                            .font(.caption)
                        Toggle("分場景自適應 HDR + 流式 DV dvcC", isOn: binding.hdr.perSceneAdaptive)
                            .font(.caption)
                    } else {
                        Text("影片任務專用：支援 49³ BT.2020 3D LUT 與 4 MB 串流 ISO-BMFF dvcC 注入。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Module C: Native Swift FxSound DfxDsp Port
                VStack(alignment: .leading, spacing: 6) {
                    Label("Swift 原生 FxSound DSP", systemImage: "slider.vertical.3")
                        .font(.caption.bold())
                        .foregroundStyle(Color.green)
                    Toggle("啟用 FxSound (5 滑桿 + 9 段 EQ)", isOn: binding.fxSound.enabled)
                        .font(.caption)
                    Text("目前預設：\(binding.wrappedValue.fxSound.preset.rawValue)（含 -1 dBTP 限幅）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Module D: Native Swift MKVToolNix + Apple Vision/CoreGraphics QC
                VStack(alignment: .leading, spacing: 6) {
                    Label("MKVToolNix & Vision 質檢核心", systemImage: "checkmark.shield.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Color.cyan)
                    Toggle("優先 MKVToolNix 無損封裝", isOn: binding.mkvToolNix.preferMKVToolNixMuxer)
                        .font(.caption)
                    Text(mkvPath != nil ? "mkvmerge：已就緒 (\(URL(fileURLWithPath: mkvPath!).lastPathComponent))" : "mkvmerge：未安裝（自動使用 FFmpeg）")
                        .font(.caption2)
                        .foregroundStyle(mkvPath != nil ? Color.green : Color.orange)
                        .lineLimit(1)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                Image(systemName: "hand.draw.fill")
                    .foregroundStyle(Color.secondary)
                Text("操作提示：可於此頁面**左右滑動 (Swipe)**、點擊上方膠囊或按 **`⌘1`–`⌘6`** 快速切換 6 大分頁。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func pipelinePill(label: String, icon: String, color: Color, target: SettingsSection) -> some View {
        Button(action: { switchSection(to: target) }) {
            Label(label, systemImage: icon)
                .font(.caption2.bold())
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func fxSliderRow(label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(String(format: "%@：%.1f", label, value.wrappedValue))
                .font(.caption.monospacedDigit())
                .frame(width: 145, alignment: .leading)
            Slider(value: value, in: 0.0...10.0, step: 0.5)
        }
    }

    private static let quickTopazModelChips: [(label: String, token: String)] = [
        ("Proteus (prob4)", "prob4"),
        ("Gaia CG (gcg5)", "gcg5"),
        ("Rhea (rhea1)", "rhea1"),
        ("Iris MQ (iris2)", "iris2"),
        ("Artemis MQ (amq13)", "amq13"),
        ("Nyx (nyx3)", "nyx3"),
        ("Starlight (slm)", "slm"),
        ("Apollo (apo8)", "apo8"),
        ("Chronos Fast (chf3)", "chf3"),
        ("Aion (aion1)", "aion1"),
        ("Hyperion HDR (hyp1)", "hyp1")
    ]

    private func topazInputUsedModelsEditor(task: MediaTaskItem, binding: Binding<ProcessingConfig>) -> some View {
        let baseName = task.inputURL.deletingPathExtension().lastPathComponent
        let manualRaw = binding.wrappedValue.topazHandoff.usedTopazModelsInput
        let manualParsed = TopazAdvisorEngine.parseModels(from: manualRaw, isFilename: false)
        let fileParsed = TopazAdvisorEngine.parseModels(from: baseName, isFilename: true)
        let resolved = !manualParsed.isEmpty ? manualParsed : fileParsed
        let sourceTag = !manualParsed.isEmpty ? "手動輸入" : (!fileParsed.isEmpty ? "檔名自動識別" : "未識別")

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("已使用過的 Topaz 模型（自動從檔名識別，或手動輸入簡稱 / 全稱）", systemImage: "tag.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.cyan)
                Spacer()
                Text("識別來源：\(sourceTag)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField(
                    "輸入簡稱或全稱（如 prob4, apo8 / Proteus v4 + Gaia CG / Rhea XL）",
                    text: Binding(
                        get: { binding.wrappedValue.topazHandoff.usedTopazModelsInput },
                        set: { appState.updateUsedTopazModels(for: task.id, rawInput: $0) }
                    )
                )
                .textFieldStyle(.roundedBorder)

                Button(action: { appState.redetectTopazModelsFromFilename(for: task.id) }) {
                    Label("從檔名識別", systemImage: "text.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if !manualRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("清除") {
                        appState.updateUsedTopazModels(for: task.id, rawInput: "")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if !resolved.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("已鎖定模型：")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(resolved) { m in
                            Text(m.badgeLabel)
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    (m.isInterpolationModel ? Color.purple : (m.isHDRModel ? Color.orange : Color.cyan)).opacity(0.20),
                                    in: Capsule()
                                )
                                .foregroundStyle(m.isInterpolationModel ? .purple : (m.isHDRModel ? .orange : .cyan))
                        }
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("快選加入：")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach(Self.quickTopazModelChips, id: \.token) { chip in
                        Button(chip.label) {
                            appState.appendUsedTopazModelToken(for: task.id, token: chip.token)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: binding.wrappedValue.upscaleEngine == .none ? "checkmark.circle" : "sparkles")
                    .foregroundStyle(binding.wrappedValue.upscaleEngine == .none ? Color.secondary : Color.green)
                Text(
                    binding.wrappedValue.upscaleEngine == .none
                        ? "目前 Input 接手二次超分：已關閉（畫質已達標，您仍可於下方「1. 超分辨率引擎」自由開啟超分）"
                        : "目前 Input 接手二次超分：已啟用 \(binding.wrappedValue.upscaleEngine.rawValue) \(binding.wrappedValue.scaleFactor)x（依已用 Topaz 模型與片源畫質素質自動判斷，可於下方自由調整）"
                )
                .font(.caption2)
                .foregroundStyle(binding.wrappedValue.upscaleEngine == .none ? Color.secondary : Color.green)
            }
        }
        .padding(10)
        .background(Color.cyan.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    private func topazAdvicePanel(advice: TopazTuningAdvice, task: MediaTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("🎯 Topaz Video AI 6.x 模型與參數調校建議")
                        .font(.subheadline.bold())
                    Text(advice.headline)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: { appState.copyTopazAdviceToClipboard(for: task) }) {
                    Label("一鍵複製建議", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !advice.detectedUsedModels.isEmpty {
                HStack(spacing: 6) {
                    Text("已用模型：")
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                    Text(advice.detectedUsedModels.map(\.badgeLabel).joined(separator: " + "))
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("• 推薦主模型：\(advice.primaryModel)")
                    .font(.callout.bold())
                if let sec = advice.secondaryModel {
                    Text("• \(sec)")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                Text("• 參數模式：\(advice.parameterMode)  |  縮放建議：\(advice.targetScaleLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                topazSliderPill(name: "Revert Compression", value: "\(advice.sliders.revertCompression)")
                topazSliderPill(name: "Recover Detail", value: "\(advice.sliders.recoverDetails)")
                topazSliderPill(name: "Sharpen", value: "\(advice.sliders.sharpen)")
                topazSliderPill(name: "Reduce Noise", value: "\(advice.sliders.reduceNoise)")
                topazSliderPill(name: "Dehalo", value: "\(advice.sliders.dehalo)")
                topazSliderPill(name: "Anti-Alias/Deblur", value: "\(advice.sliders.antiAliasDeblur)")
                topazSliderPill(name: "Recover Orig.", value: "\(advice.sliders.recoverOriginalDetail)%")
                topazSliderPill(name: "Add Grain", value: "\(advice.sliders.addGrainAmount)")
            }

            Text("🎞️ 補幀：\(advice.frameInterpolationAdvice)")
                .font(.caption)
            Text("📦 交接：\(advice.exportAdvice)")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(advice.diagnosticNotes, id: \.self) { note in
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func topazSliderPill(name: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.callout.bold().monospacedDigit())
                .foregroundStyle(.cyan)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func settingsCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
