import Foundation

/// Expert Advisor & Workflow Orchestrator for Topaz Video AI 5.x / 6.x Handoff Mode.
/// Supports BOTH:
/// 1. Input Handoff  (Topaz Video AI output -> OmniScale Studio for SVFI-RIFE / SDR->HDR10 / 2TO5.1/7.1 / deband)
///    + reverse-diagnoses the imported Topaz output and recommends exact Topaz model & slider re-tuning!
/// 2. Output Handoff (OmniScale Studio pre-clean / VFX deblock / optional 2x pre-upscale -> ProRes/10-bit HEVC master -> Topaz)
///    + generates exact Topaz Video AI 6.x model, Second Enhancement, 6-slider values, grain & export recipe!
public struct TopazAdvisorEngine: Sendable {
    public init() {}

    // MARK: - Topaz Model Parser (Auto-detect from Filename OR Manual Short-Code / Full-Name Input)

    /// Parses Topaz Video AI models from a filename (e.g. `ep01_prob4_apo8_2x.mov`) or user-typed text
    /// accepting both short codes (`prob4`, `gcg5`, `rhea1`, `iris2`, `amq13`, `nyx3`, `apo8`, `chf3`, `aion`)
    /// and full names (`Proteus v4`, `Gaia CG`, `Rhea XL`, `Iris MQ`, `Artemis LQ`, `Starlight Mini`, `Apollo`, `Chronos Fast`).
    public static func parseModels(from rawText: String, isFilename: Bool = false) -> [TopazKnownModel] {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let lower = trimmed.lowercased()
        // Tokenize on non-alphanumeric separators (underscores, hyphens, dots, spaces, commas, plus, slashes, brackets)
        let tokens = lower
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let tokenSet = Set(tokens)
        let joinedSpaces = " " + tokens.joined(separator: " ") + " "

        var found: [TopazKnownModel] = []
        func add(_ m: TopazKnownModel) {
            if !found.contains(m) { found.append(m) }
        }

        // Helper for exact token prefix + digits:
        // In filenames (isFilename == true), short codes require version digits (e.g. prob4, gcg5, apo8) to avoid false positives;
        // in manual input, digits are optional (e.g. prob or prob4 both match).
        func hasCode(_ prefix: String, allowBareInFilename: Bool = false) -> Bool {
            let suffix = (isFilename && !allowBareInFilename) ? "[0-9]+" : "[0-9]*"
            guard let regex = try? NSRegularExpression(pattern: "^\(prefix)\(suffix)$") else { return false }
            return tokens.contains { tok in
                let range = NSRange(tok.startIndex..<tok.endIndex, in: tok)
                return regex.firstMatch(in: tok, range: range) != nil
            }
        }

        // 1. Enhancement / Upscale / Denoise Models
        if hasCode("prob") || joinedSpaces.contains(" proteus ") {
            add(.proteus)
        }
        if hasCode("gcg") || joinedSpaces.contains(" gaia cg ") || joinedSpaces.contains(" gaiacg ") {
            add(.gaiaCG)
        }
        if hasCode("ghq") || joinedSpaces.contains(" gaia hq ") || joinedSpaces.contains(" gaiahq ") {
            add(.gaiaHQ)
        } else if !isFilename && joinedSpaces.contains(" gaia ") && !found.contains(.gaiaCG) {
            add(.gaiaCG)
        }
        if hasCode("rxl") || hasCode("rhxl") || joinedSpaces.contains(" rhea xl ") || joinedSpaces.contains(" rheaxl ") {
            add(.rheaXL)
        } else if hasCode("rhea", allowBareInFilename: true) || joinedSpaces.contains(" rhea ") {
            add(.rhea)
        }
        if hasCode("iris2", allowBareInFilename: true) || hasCode("irismq", allowBareInFilename: true) || joinedSpaces.contains(" iris mq ") || joinedSpaces.contains(" iris medium ") {
            add(.irisMQ)
        } else if hasCode("iris1", allowBareInFilename: true) || hasCode("iris3", allowBareInFilename: true) || hasCode("irislq", allowBareInFilename: true) || joinedSpaces.contains(" iris lq ") || joinedSpaces.contains(" iris low ") {
            add(.irisLQ)
        } else if !isFilename && (hasCode("iris") || joinedSpaces.contains(" iris ")) {
            add(.irisMQ)
        } else if isFilename && hasCode("iris") {
            add(.irisMQ)
        }
        if hasCode("amq") || joinedSpaces.contains(" artemis mq ") || joinedSpaces.contains(" artemis medium ") {
            add(.artemisMQ)
        }
        if hasCode("alq") || joinedSpaces.contains(" artemis lq ") || joinedSpaces.contains(" artemis low ") {
            add(.artemisLQ)
        }
        if hasCode("ahq") || joinedSpaces.contains(" artemis hq ") || joinedSpaces.contains(" artemis high ") {
            add(.artemisHQ)
        } else if !isFilename && joinedSpaces.contains(" artemis ") && !found.contains(.artemisMQ) && !found.contains(.artemisLQ) {
            add(.artemisMQ)
        }
        if hasCode("nxf") || joinedSpaces.contains(" nyx fast ") || joinedSpaces.contains(" nyxfast ") {
            add(.nyxFast)
        } else if hasCode("nyx") || (!isFilename && joinedSpaces.contains(" nyx ")) {
            add(.nyx)
        }
        if hasCode("slm", allowBareInFilename: true) || hasCode("slmini", allowBareInFilename: true) || hasCode("stlt", allowBareInFilename: true) || joinedSpaces.contains(" starlight ") {
            add(.starlight)
        }
        if hasCode("thm") || joinedSpaces.contains(" themis ") {
            add(.themis)
        }
        if hasCode("dtv") || hasCode("ddv") || hasCode("dtd") || joinedSpaces.contains(" dione ") {
            add(.dione)
        }
        if hasCode("hyp") || joinedSpaces.contains(" hyperion ") {
            add(.hyperionHDR)
        }

        // 2. Frame Interpolation Models
        if hasCode("apf") || joinedSpaces.contains(" apollo fast ") || joinedSpaces.contains(" apollofast ") {
            add(.apolloFast)
        } else if hasCode("apo") || joinedSpaces.contains(" apollo ") {
            add(.apollo)
        }
        if hasCode("chf") || joinedSpaces.contains(" chronos fast ") || joinedSpaces.contains(" chronosfast ") {
            add(.chronosFast)
        } else if hasCode("chr") || joinedSpaces.contains(" chronos ") {
            add(.chronos)
        }
        if hasCode("aion", allowBareInFilename: true) || tokenSet.contains("aion") {
            add(.aion)
        }

        return found
    }

    /// Resolves already-used Topaz models for Input Handoff: prioritizes manual user input, falling back to auto-parsing filename.
    public static func resolveUsedModels(manualInput: String, fileName: String?) -> [TopazKnownModel] {
        let manual = parseModels(from: manualInput, isFilename: false)
        if !manual.isEmpty {
            return manual
        }
        if let name = fileName {
            return parseModels(from: name, isFilename: true)
        }
        return []
    }

    /// Generates exact Topaz Video AI 6.x model & parameter tuning advice for either Input or Output Handoff.
    public func advise(
        for report: QualityAnalysisReport,
        direction: TopazHandoffDirection,
        config: ProcessingConfig,
        inputFileName: String? = nil
    ) -> TopazTuningAdvice {
        let effectiveDirection = (direction == .disabled) ? .outputHandoff : direction
        let usedModels = (effectiveDirection == .inputHandoff)
            ? Self.resolveUsedModels(manualInput: config.topazHandoff.usedTopazModelsInput, fileName: inputFileName)
            : []
        let meta = report.metadata
        let degradation = max(report.blockinessScore, report.noiseScore * 0.9)
        let isLowRes = meta.height <= 540
        let is480pCelAnime = report.contentType == .anime2D && isLowRes

        let primaryModel: String
        let secondaryModel: String?
        let parameterMode: String
        let sliders: TopazSliderPreset
        let targetScaleLabel: String
        var notes: [String] = []

        if effectiveDirection == .inputHandoff {
            // Input Handoff: diagnose the imported Topaz-rendered clip AND tell the user how to tune Topaz better if needed!
            targetScaleLabel = meta.height >= 1440 ? "維持現有解析度 (已由 Topaz 放大至 \(meta.resolutionLabel))" : "若重跑 Topaz：建議放大至 2x / 1080p–4K"

            switch report.contentType {
            case .anime2D, .illustration:
                if report.sharpnessScore < 48 {
                    primaryModel = "Proteus v4 (手動精調) 或 Gaia CG v5"
                    secondaryModel = isLowRes ? "Second Enhancement：Rhea v1 (2x) 或 Gaia CG v5 (1x 銳化)" : "Second Enhancement：關閉（避免二度塗抹）"
                    parameterMode = "Manual (手動精調)"
                    sliders = TopazSliderPreset(
                        revertCompression: Int(min(80, max(35, report.blockinessScore + 18))),
                        recoverDetails: 48,
                        sharpen: 38,
                        reduceNoise: Int(min(45, max(15, report.noiseScore * 0.8))),
                        dehalo: 35,
                        antiAliasDeblur: 46,
                        recoverOriginalDetail: 18,
                        addGrainAmount: 0
                    )
                    notes.append("🔍 診斷 Topaz 輸入片線條仍偏軟（清晰度 \(Int(report.sharpnessScore))/100）：若要回 Topaz 重調，建議將 Proteus 的 Anti-Alias/Deblur 調至 45–55、Sharpen 調至 35–42，或改用 Gaia CG v5 強化賽璐珞黑線。")
                } else if report.sharpnessScore > 78 && report.noiseScore < 14 {
                    primaryModel = "Gaia CG v5 (防過銳化) 或 Proteus v4 (Relative to Auto)"
                    secondaryModel = nil
                    parameterMode = "Relative to Auto (相對自動微調)"
                    sliders = TopazSliderPreset(
                        revertCompression: 30,
                        recoverDetails: 25,
                        sharpen: 12,
                        reduceNoise: 18,
                        dehalo: 45,
                        antiAliasDeblur: 15,
                        recoverOriginalDetail: 30,
                        addGrainAmount: 1
                    )
                    notes.append("⚠️ 診斷 Topaz 輸入片邊緣銳度偏高（\(Int(report.sharpnessScore))/100），容易在黑線旁產生白邊光暈：建議在 Topaz 將 Sharpen 降至 10–18 並提高 Dehalo 至 45；OmniScale 接手時已自動停用超分避免二次過銳。")
                } else {
                    primaryModel = "Proteus v4 (平衡保真) / Gaia CG v5"
                    secondaryModel = nil
                    parameterMode = "Manual (手動精調)"
                    sliders = TopazSliderPreset(
                        revertCompression: Int(min(65, max(25, report.blockinessScore))),
                        recoverDetails: 35,
                        sharpen: 24,
                        reduceNoise: 20,
                        dehalo: 28,
                        antiAliasDeblur: 28,
                        recoverOriginalDetail: 25,
                        addGrainAmount: 0
                    )
                    notes.append("✅ Topaz 輸入片畫質均衡（評分 \(Int(report.overallScore))/100），可直接交由 OmniScale 接手補幀、SDR→HDR10 與 2TO5.1 環繞聲升混，無須重複超分。")
                }

            case .liveAction:
                if report.blockinessScore >= 35 || report.noiseScore >= 32 {
                    primaryModel = "Iris MQ v2 (含人臉修復) 或 Proteus v4"
                    secondaryModel = "Second Enhancement：Nyx Fast v1 (1x 殘留降噪)"
                    parameterMode = "Manual (手動精調)"
                    sliders = TopazSliderPreset(
                        revertCompression: Int(min(80, max(40, report.blockinessScore + 15))),
                        recoverDetails: 40,
                        sharpen: 22,
                        reduceNoise: Int(min(65, max(30, report.noiseScore))),
                        dehalo: 25,
                        antiAliasDeblur: 25,
                        recoverOriginalDetail: 28,
                        addGrainAmount: 2
                    )
                    notes.append("🔍 偵測 Topaz 輸入片仍有殘留噪點/塊效應（噪點 \(Int(report.noiseScore))、塊效應 \(Int(report.blockinessScore))）：若在 Topaz 重調建議開 Second Enhancement「Nyx Fast 1x」並補 Add Noise=2 消除塑膠感。")
                } else {
                    primaryModel = "Proteus v4 或 Rhea v1 (細節重建)"
                    secondaryModel = nil
                    parameterMode = "Relative to Auto (相對自動微調)"
                    sliders = TopazSliderPreset(
                        revertCompression: 28,
                        recoverDetails: 32,
                        sharpen: 18,
                        reduceNoise: 18,
                        dehalo: 20,
                        antiAliasDeblur: 18,
                        recoverOriginalDetail: 35,
                        addGrainAmount: 2
                    )
                    notes.append("✅ Topaz 實拍輸出狀態良好（清晰度 \(Int(report.sharpnessScore))/100），OmniScale 接手將專注於無損 10-bit VBR / HDR10 (Adaptive 膚色保護) 與 2TO5.1 環繞聲。")
                }

            case .cg3D, .audioTrack:
                primaryModel = "Gaia HQ v5 / Proteus v4"
                secondaryModel = nil
                parameterMode = "Manual (手動精調)"
                sliders = TopazSliderPreset(
                    revertCompression: 30,
                    recoverDetails: 42,
                    sharpen: 26,
                    reduceNoise: 15,
                    dehalo: 22,
                    antiAliasDeblur: 24,
                    recoverOriginalDetail: 30,
                    addGrainAmount: 0
                )
                notes.append("🎮 3D/CG 輸入片可直接交由 OmniScale 接手 RIFE 60fps 補幀與 HDR10 封裝。")
            }

            if report.bandingScore >= 22 {
                notes.append("🎨 偵測 Topaz 輸出含色帶（\(Int(report.bandingScore))/100）：OmniScale 接手已強制開啟 10-bit HEVC 並建議開啟去色帶濾鏡消除暗部斷層。")
            }
            if meta.isStereoAudio {
                notes.append("🎵 偵測 2.0 立體聲音軌：Topaz 僅支援音訊直拷，OmniScale Input 接手已自動啟用內嵌 2TO5.1 環繞聲升混。")
            }

            // Model-specific diagnostic & re-tuning recommendations for ALREADY-USED Topaz models!
            if !usedModels.isEmpty {
                let modelBadges = usedModels.map(\.badgeLabel).joined(separator: " + ")
                notes.insert("🏷️ 已識別來源經過 Topaz 模型處理：\(modelBadges)", at: 0)

                for m in usedModels {
                    switch m {
                    case .proteus:
                        if report.sharpnessScore < 50 {
                            notes.append("🔧 [針對已用 Proteus] 輸出線條仍偏軟（銳度 \(Int(report.sharpnessScore))）：建議在 Topaz 將 Anti-Alias/Deblur 調升至 \(sliders.antiAliasDeblur)、Recover Detail 至 \(sliders.recoverDetails)，並把 Reduce Noise 壓低至 \(sliders.reduceNoise) 以下。")
                        } else if report.sharpnessScore > 76 {
                            notes.append("🔧 [針對已用 Proteus] 偵測略過銳化：建議回 Topaz 調低 Sharpen 至 10–18、拉高 Dehalo 至 40–45，並補 Recover Original Detail 30%。")
                        } else {
                            notes.append("✅ [針對已用 Proteus] 畫質平衡佳，建議保留現有 Proteus 成果，直接由 OmniScale 接手補幀 / HDR10 / 2TO5.1。")
                        }
                    case .gaiaCG, .gaiaHQ:
                        notes.append("🔧 [針對已用 \(m.fullName)] 此模型為固定權重（無手動 6 滑桿）：若發現殘留壓縮塊或略微發虛，建議在 Topaz 先前掛 Artemis MQ (amq13) 或改用 Proteus v4 (prob4) 手動微調（Dehalo \(sliders.dehalo)、Deblur \(sliders.antiAliasDeblur)）。")
                    case .rhea, .rheaXL:
                        notes.append("🔧 [針對已用 \(m.fullName)] Rhea 4x 生成力度強：若電視劇人臉偏塑膠或動漫線條過粗，建議回 Topaz 提高 Recover Original Detail 至 30–40%、加 Add Grain=2，或改用 Proteus v4 / Iris MQ。")
                    case .irisMQ, .irisLQ:
                        notes.append("🔧 [針對已用 \(m.fullName)] Iris 專攻低清人臉修復：若膚質過滑建議提高 Recover Original Detail 至 30% + Add Grain=2；進 OmniScale 建議開啟 SDR→HDR10 的「Adaptive 膚色保護」風格。")
                    case .artemisMQ, .artemisLQ, .artemisHQ:
                        notes.append("🔧 [針對已用 \(m.fullName)] Artemis 無手動滑桿，容易在 480p 邊緣偏軟：建議在 Topaz 加掛 Second Enhancement「Proteus v4 (1x)」或「Gaia CG v5」，並於 OmniScale 關閉二次超分。")
                    case .nyx, .nyxFast:
                        notes.append("🔧 [針對已用 \(m.fullName)] Nyx 主打降噪而非強細節重建：若覺得解析度細節不足，建議在 Topaz 改疊加 Proteus v4 (2x) 或 Rhea。")
                    case .starlight:
                        notes.append("✨ [針對已用 Starlight 擴散修復] 紋理已由擴散模型完整重建，OmniScale 接手切勿再施加銳化或降噪，直接進行 10-bit VBR / Adaptive HDR10 / Dolby Vision 8.1 與 2TO5.1 封裝即可！")
                    case .hyperionHDR:
                        notes.append("🌈 [針對已用 Hyperion HDR] 來源已由 Topaz 轉為 HDR：OmniScale Input 接手已自動關閉重複 SDR→HDR10，建議直接開啟「HDR10 → Dolby Vision Profile 8.1」無損升級！")
                    case .apollo, .apolloFast, .chronos, .chronosFast, .aion:
                        notes.append("🎞️ [針對已用 \(m.fullName)] 來源已由 Topaz 完成補幀：OmniScale Input 接手已自動關閉 RIFE 防止二次插幀頓挫。")
                    case .themis, .dione:
                        notes.append("ℹ️ [針對已用 \(m.fullName)] 已完成反交錯／去運動模糊前處理，OmniScale 接手可直接進行後段封裝或環繞聲處理。")
                    }
                }
            }

            let upscaleDecision = evaluateInputHandoffUpscale(usedModels: usedModels, report: report)
            notes.insert(upscaleDecision.reason, at: 0)

            let alreadyInterpolatedByTopaz = usedModels.contains(where: \.isInterpolationModel)
            let interpAdvice: String
            if alreadyInterpolatedByTopaz {
                let names = usedModels.filter(\.isInterpolationModel).map(\.badgeLabel).joined(separator: " / ")
                interpAdvice = "已偵測來源經過 Topaz 補幀（\(names)），OmniScale 已自動關閉 RIFE 避免二次補幀鬼影；若原片轉場有果凍感，建議在 Topaz 調高 Replace Duplicate Frames 或改交由 OmniScale RIFE v4.6 處理。"
            } else if meta.fps > 0 && meta.fps < 45 {
                interpAdvice = "來源尚未在 Topaz 補幀，建議直接由 OmniScale Input 接手執行 RIFE v4.6 + SVFI 轉場保護（比 Topaz Apollo/Chronos 更快且更少切鏡鬼影）。"
            } else {
                interpAdvice = "輸入片已為高幀率（\(String(format: "%.1f", meta.fps)) fps），雙方皆可關閉補幀。"
            }
            let exportAdvice = "若需回 Topaz 重出再給 OmniScale 接手：Topaz Export 請選「Apple ProRes 422 HQ (.mov)」或「H.265 Main10 (40–60 Mbps)」，Audio 選「Copy」，避免 8-bit 二次壓縮斷層。"

            let usedTag = usedModels.isEmpty ? "" : " · 已用：\(usedModels.map(\.shortCode).joined(separator: "+"))"
            let upscaleSummaryTag = upscaleDecision.shouldUpscale
                ? "啟用二次超分：\(upscaleDecision.engine.rawValue) \(upscaleDecision.scaleFactor)x"
                : "預設不重複超分（可手動開啟）"
            let headline = "Input 接手方案：Topaz Video AI\(usedTag) → OmniScale Studio（\(upscaleSummaryTag)）"
            let summary = buildCopyableSummary(
                headline: headline,
                direction: effectiveDirection,
                usedModels: usedModels,
                primaryModel: primaryModel,
                secondaryModel: secondaryModel,
                parameterMode: parameterMode,
                targetScaleLabel: targetScaleLabel,
                sliders: sliders,
                interpAdvice: interpAdvice,
                exportAdvice: exportAdvice,
                notes: notes
            )
            return TopazTuningAdvice(
                direction: effectiveDirection,
                detectedUsedModels: usedModels,
                headline: headline,
                primaryModel: primaryModel,
                secondaryModel: secondaryModel,
                parameterMode: parameterMode,
                targetScaleLabel: targetScaleLabel,
                sliders: sliders,
                frameInterpolationAdvice: interpAdvice,
                exportAdvice: exportAdvice,
                diagnosticNotes: notes,
                copyableSummary: summary
            )
        } else {
            // Output Handoff: OmniScale pre-cleans (VFX deblock / bwdif / optional 2x Real-CUGAN Pro) -> exports ProRes 422 HQ -> Topaz!
            let omniPre2x = config.topazHandoff.outputPreUpscale2x
            let omniPreDeblocked = config.nvidiaVFX.preFilterEnabled || config.upscaleEngine == .waifu2x || config.upscaleEngine == .realCUGAN

            if is480pCelAnime {
                if omniPre2x {
                    primaryModel = "Gaia CG v5 (2x 精修) 或 Proteus v4 (Manual · 2x)"
                    secondaryModel = nil
                    targetScaleLabel = "2x（OmniScale 已先 2x 淨化至 960p，Topaz 只需再 2x 至 1920p，比單跑 4x 銳利 2 倍！）"
                    parameterMode = "Manual (手動精調)"
                    sliders = TopazSliderPreset(
                        revertCompression: 18,
                        recoverDetails: 45,
                        sharpen: 32,
                        reduceNoise: 12,
                        dehalo: 35,
                        antiAliasDeblur: 42,
                        recoverOriginalDetail: 22,
                        addGrainAmount: 0
                    )
                    notes.append("✨ 480p 賽璐珞兩段協作黃金法則：OmniScale 先以 NVIDIA VFX + Real-CUGAN Pro 2x 徹底清除 MPEG 蚊噪與塊效應並輸出 ProRes 422 HQ，進 Topaz 後大幅降低 Revert Compression (18) 與 Reduce Noise (12)，專心拉銳黑線！")
                } else {
                    primaryModel = degradation >= 45 ? "Proteus v4 (Manual · 4x) 或 Artemis LQ v13" : "Rhea v1 (4x) 或 Gaia CG v5 (4x)"
                    secondaryModel = "Second Enhancement：Gaia CG v5 (1x 收緊賽璐珞黑線)"
                    targetScaleLabel = "4x（480p → 1920p / 4K）"
                    parameterMode = "Manual (手動精調)"
                    sliders = TopazSliderPreset(
                        revertCompression: omniPreDeblocked ? 28 : Int(min(82, max(45, report.blockinessScore + 12))),
                        recoverDetails: 52,
                        sharpen: 36,
                        reduceNoise: omniPreDeblocked ? 16 : Int(min(50, max(22, report.noiseScore))),
                        dehalo: 38,
                        antiAliasDeblur: 48,
                        recoverOriginalDetail: 16,
                        addGrainAmount: 0
                    )
                    notes.append("🎯 480p 賽璐珞老番直進 Topaz：建議關閉 Auto 改用 Manual，將 Anti-Alias/Deblur 設 45–50、Dehalo 設 35–40 避免黑線發虛與白邊；若開啟「Output 預淨化 2x」效果會更乾淨。")
                }
            } else if report.contentType == .anime2D || report.contentType == .illustration {
                primaryModel = "Gaia CG v5 (動漫銳利線稿) 或 Proteus v4"
                secondaryModel = nil
                targetScaleLabel = meta.height >= 1080 ? "2x (1080p → 4K)" : "2x–4x (至 1440p/4K)"
                parameterMode = "Manual (手動精調)"
                sliders = TopazSliderPreset(
                    revertCompression: omniPreDeblocked ? 15 : Int(min(55, max(20, report.blockinessScore))),
                    recoverDetails: 38,
                    sharpen: 26,
                    reduceNoise: omniPreDeblocked ? 10 : Int(min(35, max(12, report.noiseScore * 0.8))),
                    dehalo: 28,
                    antiAliasDeblur: 26,
                    recoverOriginalDetail: 28,
                    addGrainAmount: 0
                )
                notes.append("🎨 高清 2D 動漫交由 Topaz：因 OmniScale 已完成前置去塊／反交錯，Topaz 內無需過高降噪，保留原畫線條筆觸。")
            } else if report.contentType == .liveAction {
                if report.overallScore < 54 || isLowRes {
                    primaryModel = "Starlight Mini (擴散老片修復) 或 Iris LQ v2 (人臉＋低清)"
                    secondaryModel = "Second Enhancement：Proteus v4 (1x 細節微調)"
                    targetScaleLabel = omniPre2x ? "2x（接續 OmniScale 2x）" : "4x（重建老片自然紋理）"
                    parameterMode = "Manual (手動精調)"
                    sliders = TopazSliderPreset(
                        revertCompression: omniPreDeblocked ? 26 : 62,
                        recoverDetails: 46,
                        sharpen: 20,
                        reduceNoise: omniPreDeblocked ? 18 : 42,
                        dehalo: 22,
                        antiAliasDeblur: 30,
                        recoverOriginalDetail: 24,
                        addGrainAmount: 2
                    )
                    notes.append("🎬 嚴重劣化／低清實拍：Topaz 6.x 建議優先試用 Starlight Mini 或 Iris LQ v2 救回人臉結構，並加 Add Noise=2 防止蠟像館塑膠皮膚。")
                } else {
                    primaryModel = "Proteus v4 (實拍全能) 或 Nyx v3 (高畫質降噪)"
                    secondaryModel = nil
                    targetScaleLabel = meta.height >= 1080 ? "2x (4K)" : "2x–4x"
                    parameterMode = "Relative to Auto (相對自動微調)"
                    sliders = TopazSliderPreset(
                        revertCompression: omniPreDeblocked ? 18 : 35,
                        recoverDetails: 36,
                        sharpen: 18,
                        reduceNoise: omniPreDeblocked ? 12 : 28,
                        dehalo: 18,
                        antiAliasDeblur: 18,
                        recoverOriginalDetail: 35,
                        addGrainAmount: 2
                    )
                    notes.append("📷 實拍片源進入 Topaz：建議開啟 Recover Original Detail = 35% 與 Add Noise = 2 保留自然膠片感。")
                }
            } else {
                primaryModel = "Gaia HQ v5 或 Proteus v4"
                secondaryModel = nil
                targetScaleLabel = "2x"
                parameterMode = "Manual (手動精調)"
                sliders = TopazSliderPreset(
                    revertCompression: 20,
                    recoverDetails: 40,
                    sharpen: 24,
                    reduceNoise: 12,
                    dehalo: 20,
                    antiAliasDeblur: 22,
                    recoverOriginalDetail: 30,
                    addGrainAmount: 0
                )
                notes.append("🎮 3D/CG 畫面進 Topaz 建議選 Gaia HQ v5，對 PBR 材質與抗鋸齒邊緣最自然。")
            }

            let interpAdvice: String
            if config.interpolationEngine != .none {
                interpAdvice = "OmniScale 已於前段處理補幀，進 Topaz 後請務必「關閉 Frame Interpolation」避免重複插幀。"
            } else if report.contentType == .anime2D {
                interpAdvice = "若要在 Topaz 補幀：動漫選「Apollo v8」並開啟 Replace Duplicate Frames (Sensitivity 12–18)；或 Topaz 先只出超分母帶，再切回 OmniScale「Input 接手」跑 RIFE v4.6 + 2TO5.1！"
            } else {
                interpAdvice = "實拍在 Topaz 補幀建議選「Chronos Fast v4」(2x) 或「Aion」(大動態 4x)。"
            }

            let exportAdvice = "OmniScale Output 接手將匯出「\(config.topazHandoff.intermediateFormat.rawValue)」母帶並自動於旁生成 `_Topaz調校建議.txt`。在 Topaz 完成精修後，推薦再丟回 OmniScale 選「Input 接手」補做 SDR→HDR10 與 2TO5.1 環繞聲！"

            let headline = "Output 接手方案：OmniScale Studio 預處理 → Topaz Video AI 精修"
            let summary = buildCopyableSummary(
                headline: headline,
                direction: effectiveDirection,
                usedModels: [],
                primaryModel: primaryModel,
                secondaryModel: secondaryModel,
                parameterMode: parameterMode,
                targetScaleLabel: targetScaleLabel,
                sliders: sliders,
                interpAdvice: interpAdvice,
                exportAdvice: exportAdvice,
                notes: notes
            )
            return TopazTuningAdvice(
                direction: effectiveDirection,
                detectedUsedModels: [],
                headline: headline,
                primaryModel: primaryModel,
                secondaryModel: secondaryModel,
                parameterMode: parameterMode,
                targetScaleLabel: targetScaleLabel,
                sliders: sliders,
                frameInterpolationAdvice: interpAdvice,
                exportAdvice: exportAdvice,
                diagnosticNotes: notes,
                copyableSummary: summary
            )
        }
    }

    public struct InputHandoffUpscaleDecision: Sendable, Equatable {
        public let shouldUpscale: Bool
        public let engine: UpscaleEngine
        public let scaleFactor: Int
        public let realESRGANModel: RealESRGANModel?
        public let realCUGANModel: RealCUGANModel?
        public let realCUGANDenoise: RealCUGANDenoise?
        public let modelStack: ModelStackPreset
        public let sharpnessMode: UpscaleSharpnessMode
        public let enableVFXPreFilter: Bool
        public let vfxStrength: Double
        public let reason: String
    }

    /// Evaluates whether Input Handoff should enable secondary OmniScale super-resolution
    /// based on BOTH the Topaz model(s) already used AND the clip's measured quality metrics (resolution, sharpness, blockiness, noise, content type).
    public func evaluateInputHandoffUpscale(
        usedModels: [TopazKnownModel],
        report: QualityAnalysisReport?
    ) -> InputHandoffUpscaleDecision {
        let usedUpscaler = usedModels.contains(where: \.isUpscaleModel)
        let usedStarlight = usedModels.contains(.starlight)
        let usedSoftProne = usedModels.contains(where: \.isSoftProneModel)
        let usedOnlyNonUpscaler = !usedModels.isEmpty && !usedUpscaler
        let usedNames = usedModels.map(\.shortCode).joined(separator: "+")

        guard let rep = report else {
            if usedOnlyNonUpscaler {
                return InputHandoffUpscaleDecision(
                    shouldUpscale: true,
                    engine: .realESRGAN,
                    scaleFactor: 2,
                    realESRGANModel: .x4plus,
                    realCUGANModel: nil,
                    realCUGANDenoise: nil,
                    modelStack: .none,
                    sharpnessMode: .natural,
                    enableVFXPreFilter: false,
                    vfxStrength: 0.45,
                    reason: "✅ 檢測到 Topaz 僅使用非超分模型（\(usedNames)）→ 自動允許並啟用 OmniScale 2x 超分（完成智能診斷後將再依片源素質微調）。"
                )
            }
            return InputHandoffUpscaleDecision(
                shouldUpscale: false,
                engine: .none,
                scaleFactor: 1,
                realESRGANModel: nil,
                realCUGANModel: nil,
                realCUGANDenoise: nil,
                modelStack: .none,
                sharpnessMode: .natural,
                enableVFXPreFilter: false,
                vfxStrength: 0.35,
                reason: "ℹ️ 尚未執行畫質診斷，暫設不超分；點擊「智能診斷」後將依 Topaz 模型與實際畫質素質自動決定是否啟用二次超分（亦隨時允許於下方超分引擎手動開啟）。"
            )
        }

        let height = rep.metadata.height
        let resLabel = rep.metadata.resolutionLabel
        let sharpness = rep.sharpnessScore
        let blockiness = rep.blockinessScore
        let noise = rep.noiseScore
        let overall = rep.overallScore
        let isAnime = (rep.contentType == .anime2D || rep.contentType == .illustration)

        // Rule 1: Topaz ONLY performed Denoise (Nyx) / Deinterlace (Dione) / Deblur (Themis) / Interpolation (Apollo/Chronos/Aion) / HDR (Hyperion)
        // -> No super-resolution was performed yet! Enable OmniScale upscaling based on resolution & quality.
        if usedOnlyNonUpscaler && (height < 1440 || sharpness < 58) {
            let scale = (height <= 540) ? 4 : (height < 1440 ? 2 : 1)
            if isAnime {
                if scale == 4 {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realESRGAN,
                        scaleFactor: 4,
                        realESRGANModel: .x4plusAnime,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: sharpness < 48 ? .celAnimeAdaptiveHybrid : .none,
                        sharpnessMode: .celLineRestore,
                        enableVFXPreFilter: blockiness >= 38,
                        vfxStrength: 0.50,
                        reason: "✅ Topaz 僅執行非超分處理（\(usedNames)），片源仍為 \(resLabel) 動漫（清晰度 \(Int(sharpness))/100）→ 自動啟用 OmniScale Real-ESRGAN Anime 4x 超分重建線條！"
                    )
                } else {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realCUGAN,
                        scaleFactor: scale,
                        realESRGANModel: nil,
                        realCUGANModel: .modelsPro,
                        realCUGANDenoise: blockiness >= 38 ? .denoise3x : .conservative,
                        modelStack: .none,
                        sharpnessMode: .celLineRestore,
                        enableVFXPreFilter: blockiness >= 38,
                        vfxStrength: 0.45,
                        reason: "✅ Topaz 僅執行非超分處理（\(usedNames)），片源為 \(resLabel) 動漫（清晰度 \(Int(sharpness))/100）→ 自動啟用 OmniScale Real-CUGAN Pro \(scale)x 超分！"
                    )
                }
            } else {
                if scale >= 2 {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realESRGAN,
                        scaleFactor: scale,
                        realESRGANModel: .x4plus,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: .none,
                        sharpnessMode: .natural,
                        enableVFXPreFilter: blockiness >= 40,
                        vfxStrength: 0.45,
                        reason: "✅ Topaz 僅執行非超分處理（\(usedNames)），實拍/CG 片源目前 \(resLabel)（清晰度 \(Int(sharpness))/100）→ 自動啟用 OmniScale Real-ESRGAN \(scale)x 超分！"
                    )
                } else {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .nvidiaVFX,
                        scaleFactor: 1,
                        realESRGANModel: nil,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: .none,
                        sharpnessMode: .natural,
                        enableVFXPreFilter: blockiness >= 38,
                        vfxStrength: 0.45,
                        reason: "✅ Topaz 僅執行非超分處理（\(usedNames)），片源已達 \(resLabel) 但清晰度僅 \(Int(sharpness))/100 → 自動啟用 1x NVIDIA VFX 細節銳化重建！"
                    )
                }
            }
        }

        // Rule 2A: Even though Topaz ran an upscaler/enhancer, output resolution is still below 1080p (e.g. Topaz 1x enhance or 480p->720p/960p)
        if height < 1080 {
            if isAnime {
                return InputHandoffUpscaleDecision(
                    shouldUpscale: true,
                    engine: .realESRGAN,
                    scaleFactor: 2,
                    realESRGANModel: .x4plusAnime,
                    realCUGANModel: nil,
                    realCUGANDenoise: nil,
                    modelStack: .none,
                    sharpnessMode: .celLineRestore,
                    enableVFXPreFilter: blockiness >= 40,
                    vfxStrength: 0.45,
                    reason: "✅ 雖已經過 Topaz（\(usedNames.isEmpty ? "已處理" : usedNames)），但目前解析度仍僅 \(resLabel)（<1080p，清晰度 \(Int(sharpness))/100）→ 自動啟用 OmniScale 2x 二次超分升至高清/2K！"
                )
            } else {
                return InputHandoffUpscaleDecision(
                    shouldUpscale: true,
                    engine: .realESRGAN,
                    scaleFactor: 2,
                    realESRGANModel: usedStarlight ? .netX4plus : .x4plus,
                    realCUGANModel: nil,
                    realCUGANDenoise: nil,
                    modelStack: .none,
                    sharpnessMode: .natural,
                    enableVFXPreFilter: blockiness >= 40,
                    vfxStrength: 0.40,
                    reason: "✅ 雖已經過 Topaz（\(usedNames.isEmpty ? "已處理" : usedNames)），但目前解析度仍僅 \(resLabel)（<1080p，清晰度 \(Int(sharpness))/100）→ 自動啟用 OmniScale 2x 溫和二次超分補齊解析度！"
                )
            }
        }

        // Rule 2B: Topaz output is noticeably soft / over-smoothed (e.g. Artemis LQ/MQ, Iris LQ, Gaia CG, or over-denoised Proteus)
        let softSharpnessThreshold: Double = usedSoftProne ? 54.0 : 48.0
        if sharpness < softSharpnessThreshold || overall < 58.0 {
            if usedStarlight && sharpness >= 40.0 {
                // Starlight Mini generative texture is delicate: only gentle 1x VFX crispness if < 46, avoid aggressive GAN double-upscale
                if sharpness < 46.0 {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .nvidiaVFX,
                        scaleFactor: 1,
                        realESRGANModel: nil,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: .none,
                        sharpnessMode: .natural,
                        enableVFXPreFilter: false,
                        vfxStrength: 0.30,
                        reason: "✅ 檢測到 Starlight 輸出略偏柔（清晰度 \(Int(sharpness))/100）→ 自動啟用 1x NVIDIA VFX 輕量紋理提銳（保留擴散自然質感，不破壞細節）。"
                    )
                }
            } else if height <= 1080 {
                if isAnime {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realESRGAN,
                        scaleFactor: 2,
                        realESRGANModel: .x4plusAnime,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: .none,
                        sharpnessMode: .celLineRestore,
                        enableVFXPreFilter: blockiness >= 38,
                        vfxStrength: 0.45,
                        reason: "✅ 檢測到 Topaz（\(usedNames.isEmpty ? "輸入檔" : usedNames)）輸出動漫線條偏軟發虛（清晰度 \(Int(sharpness))/100、綜合 \(Int(overall))/100）→ 自動啟用 OmniScale 2x 二次超分重建銳利黑線！"
                    )
                } else {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realESRGAN,
                        scaleFactor: 2,
                        realESRGANModel: .netX4plus,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: .none,
                        sharpnessMode: .natural,
                        enableVFXPreFilter: blockiness >= 38,
                        vfxStrength: 0.40,
                        reason: "✅ 檢測到 Topaz（\(usedNames.isEmpty ? "輸入檔" : usedNames)）輸出 1080p 仍偏糊（清晰度 \(Int(sharpness))/100、綜合 \(Int(overall))/100）→ 自動啟用 OmniScale RealESRNet 2x 溫和二次超分補回真實紋理！"
                    )
                }
            } else {
                // Already 2K/4K but soft -> 1x crisp restoration without blowing up to 8K
                return InputHandoffUpscaleDecision(
                    shouldUpscale: true,
                    engine: .nvidiaVFX,
                    scaleFactor: 1,
                    realESRGANModel: nil,
                    realCUGANModel: nil,
                    realCUGANDenoise: nil,
                    modelStack: .none,
                    sharpnessMode: isAnime ? .celLineRestore : .natural,
                    enableVFXPreFilter: blockiness >= 38,
                    vfxStrength: 0.45,
                    reason: "✅ 檢測到 Topaz 輸出已達 \(resLabel) 但細節偏軟（清晰度 \(Int(sharpness))/100）→ 自動啟用 1x NVIDIA VFX 精細超分重建（避免盲目升 8K，亦允許於下方手動改 2x）。"
                )
            }
        }

        // Rule 2C: Residual compression artifacts or heavy noise survived Topaz
        if blockiness >= 40.0 || noise >= 32.0 {
            if height < 1440 {
                if isAnime {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realCUGAN,
                        scaleFactor: 2,
                        realESRGANModel: nil,
                        realCUGANModel: .modelsPro,
                        realCUGANDenoise: .denoise3x,
                        modelStack: .none,
                        sharpnessMode: .celLineRestore,
                        enableVFXPreFilter: true,
                        vfxStrength: 0.45,
                        reason: "✅ 檢測到 Topaz 輸出仍殘留壓縮塊/噪點（塊效應 \(Int(blockiness)) · 噪點 \(Int(noise))）→ 自動啟用 Real-CUGAN Pro 2x 去噪淨化超分！"
                    )
                } else {
                    return InputHandoffUpscaleDecision(
                        shouldUpscale: true,
                        engine: .realESRGAN,
                        scaleFactor: 2,
                        realESRGANModel: .netX4plus,
                        realCUGANModel: nil,
                        realCUGANDenoise: nil,
                        modelStack: .none,
                        sharpnessMode: .natural,
                        enableVFXPreFilter: true,
                        vfxStrength: 0.40,
                        reason: "✅ 檢測到 Topaz 輸出仍殘留壓縮塊/噪點（塊效應 \(Int(blockiness)) · 噪點 \(Int(noise))）→ 自動啟用 VFX 去塊 + RealESRNet 2x 淨化二次超分！"
                    )
                }
            } else {
                return InputHandoffUpscaleDecision(
                    shouldUpscale: true,
                    engine: .nvidiaVFX,
                    scaleFactor: 1,
                    realESRGANModel: nil,
                    realCUGANModel: nil,
                    realCUGANDenoise: nil,
                    modelStack: .none,
                    sharpnessMode: .natural,
                    enableVFXPreFilter: true,
                    vfxStrength: 0.40,
                    reason: "✅ 檢測到 Topaz 輸出已達 \(resLabel) 但殘留壓縮塊/噪點（塊效應 \(Int(blockiness)) · 噪點 \(Int(noise))）→ 自動啟用 1x NVIDIA VFX 去塊淨化重建！"
                )
            }
        }

        // Rule 2D: Already high-res (>=1080p) and clean/sharp -> skip redundant upscaling by default, still allow manual override
        return InputHandoffUpscaleDecision(
            shouldUpscale: false,
            engine: .none,
            scaleFactor: 1,
            realESRGANModel: nil,
            realCUGANModel: nil,
            realCUGANDenoise: nil,
            modelStack: .none,
            sharpnessMode: .natural,
            enableVFXPreFilter: false,
            vfxStrength: 0.35,
            reason: "⏭️ 檢測到 Topaz（\(usedNames.isEmpty ? "已處理" : usedNames)）輸出素質達標（\(resLabel) · 清晰度 \(Int(sharpness))/100 · 塊效應 \(Int(blockiness))）→ 預設關閉重複超分以防過度銳化，專注後製（仍允許於下方超分引擎隨時手動開啟）。"
        )
    }

    /// Automatically adjusts OmniScale Studio's ProcessingConfig when the user switches Topaz Handoff direction.
    public func applyHandoffPreset(
        to config: ProcessingConfig,
        direction: TopazHandoffDirection,
        report: QualityAnalysisReport?,
        inputFileName: String? = nil
    ) -> ProcessingConfig {
        var next = config
        next.topazHandoff.direction = direction

        switch direction {
        case .disabled:
            return next

        case .inputHandoff:
            // Auto-populate used Topaz models from filename if manual field is currently empty
            if next.topazHandoff.usedTopazModelsInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let name = inputFileName {
                let parsed = Self.parseModels(from: name, isFilename: true)
                if !parsed.isEmpty {
                    next.topazHandoff.usedTopazModelsInput = parsed.map(\.shortCode).joined(separator: ", ")
                }
            }
            let usedModels = Self.resolveUsedModels(
                manualInput: next.topazHandoff.usedTopazModelsInput,
                fileName: inputFileName
            )

            // Intelligently decide whether Input Handoff SHOULD enable OmniScale super-resolution
            // based on BOTH the Topaz model(s) used AND the actual quality metrics (resolution, sharpness, blockiness, noise)!
            let decision = evaluateInputHandoffUpscale(usedModels: usedModels, report: report)
            next.upscaleEngine = decision.engine
            next.scaleFactor = decision.scaleFactor
            next.modelStack = decision.modelStack
            next.outputQC.allowModelStacking = (decision.modelStack != .none)
            next.outputQC.adaptiveSegmentModelRouting = (
                decision.modelStack == .celAnimeAdaptiveHybrid || decision.modelStack == .crossSeriesAutoMix
            )
            next.sharpnessMode = decision.sharpnessMode
            if let esr = decision.realESRGANModel {
                next.realESRGANModel = esr
            }
            if let cugan = decision.realCUGANModel {
                next.realCUGANModel = cugan
            }
            if let denoise = decision.realCUGANDenoise {
                next.realCUGANDenoise = denoise
            }
            next.nvidiaVFX.preFilterEnabled = decision.enableVFXPreFilter
            if decision.engine == .nvidiaVFX {
                next.nvidiaVFX.effectMode = decision.enableVFXPreFilter ? .artifactReductionAndSuperRes : .superResolutionOnly
                next.nvidiaVFX.strength = decision.vfxStrength
            }
            next.encoder.tenBitEnabled = true
            next.encoder.rateControlMode = .vbr

            // If Topaz ALREADY ran Hyperion HDR, prevent double SDR->HDR10 expansion
            if usedModels.contains(where: \.isHDRModel) {
                next.hdr.enabled = false
            }

            if let rep = report {
                if rep.metadata.isStereoAudio {
                    next.surround.enabled = true
                }
                // If Topaz ALREADY ran Apollo / Chronos / Aion interpolation, do NOT double-interpolate with RIFE!
                if usedModels.contains(where: \.isInterpolationModel) {
                    next.interpolationEngine = .none
                } else if rep.metadata.fps > 0 && rep.metadata.fps < 45 {
                    next.interpolationEngine = .rife
                    next.rifeUHDMode = rep.metadata.height >= 1080
                }
                if rep.bandingScore >= 22 {
                    next.hdr.preDeband = true
                }
            } else if usedModels.contains(where: \.isInterpolationModel) {
                next.interpolationEngine = .none
            }
            // Enable sample QC when secondary AI super-resolution is active; skip when pass-through only
            next.outputQC.mode = (decision.shouldUpscale && decision.scaleFactor >= 2) ? .preflightSample : .disabled
            return next

        case .outputHandoff:
            // OmniScale prepares a clean master intermediate for Topaz Video AI!
            next.interpolationEngine = .none
            next.hdr.enabled = false
            next.surround.enabled = false
            next.outputQC.mode = .disabled
            next.outputQC.allowModelStacking = false
            next.outputQC.adaptiveSegmentModelRouting = false
            next.nvidiaVFX.preFilterEnabled = true
            next.nvidiaVFX.artifactReductionLevel = ((report?.blockinessScore ?? 0) >= 40) ? 1 : 0
            next.nvidiaVFX.denoiseStrength = ((report?.noiseScore ?? 0) >= 25) ? 0.25 : 0.14

            if next.topazHandoff.outputPreUpscale2x {
                next.scaleFactor = 2
                next.modelStack = .none
                if EngineManager.shared.status(for: .realcugan).isInstalled {
                    next.upscaleEngine = .realCUGAN
                    next.realCUGANModel = .modelsPro
                    next.realCUGANDenoise = ((report?.blockinessScore ?? 0) >= 40) ? .denoise3x : .conservative
                    next.realCUGANCascade4x = false
                } else if EngineManager.shared.status(for: .waifu2x).isInstalled {
                    next.upscaleEngine = .waifu2x
                    next.waifu2xModel = .cunet
                    next.waifu2xNoise = 2
                } else {
                    next.upscaleEngine = .nvidiaVFX
                    next.nvidiaVFX.effectMode = .artifactReductionAndSuperRes
                }
            } else {
                // 1x pre-clean (deblock / deinterlace / light denoise) -> Topaz handles 2x/4x upscaling!
                next.upscaleEngine = .none
                next.modelStack = .none
                next.scaleFactor = 1
            }

            switch next.topazHandoff.intermediateFormat {
            case .prores422HQ:
                next.encoder.videoEncoder = .prores
                next.encoder.outputContainer = .mov
                next.encoder.tenBitEnabled = true
            case .hevc10BitHighBitrate:
                next.encoder.videoEncoder = .hevcVideoToolbox
                next.encoder.outputContainer = .mkv
                next.encoder.tenBitEnabled = true
                next.encoder.rateControlMode = .vbr
                next.encoder.quality = 88
            }
            return next
        }
    }

    private func buildCopyableSummary(
        headline: String,
        direction: TopazHandoffDirection,
        usedModels: [TopazKnownModel],
        primaryModel: String,
        secondaryModel: String?,
        parameterMode: String,
        targetScaleLabel: String,
        sliders: TopazSliderPreset,
        interpAdvice: String,
        exportAdvice: String,
        notes: [String]
    ) -> String {
        var lines: [String] = [
            "=== OmniScale Studio · Topaz Video AI 接手調校建議 ===",
            "模式：\(headline)"
        ]
        if !usedModels.isEmpty {
            lines.append("已識別 / 輸入使用過的 Topaz 模型：\(usedModels.map(\.badgeLabel).joined(separator: " + "))")
        }
        lines.append("推薦主模型 (Enhancement)：\(primaryModel)")
        if let sec = secondaryModel {
            lines.append("第二疊加模型：\(sec)")
        }
        lines += [
            "參數模式 (Parameters)：\(parameterMode)",
            "建議縮放倍率：\(targetScaleLabel)",
            "",
            "【Topaz Video AI 滑桿建議數值】",
            "  • Fix / Revert Compression (修復壓縮)：\(sliders.revertCompression)",
            "  • Improve / Recover Detail (恢復細節)：\(sliders.recoverDetails)",
            "  • Sharpen (銳化)：\(sliders.sharpen)",
            "  • Reduce Noise (降噪)：\(sliders.reduceNoise)",
            "  • Dehalo (去光暈)：\(sliders.dehalo)",
            "  • Anti-Alias / Deblur (抗鋸齒/去模糊)：\(sliders.antiAliasDeblur)",
            "  • Recover Original Detail (還原原始細節)：\(sliders.recoverOriginalDetail)%",
            "  • Add Noise / Grain (電影顆粒)：\(sliders.addGrainAmount)",
            "",
            "【補幀建議】\(interpAdvice)",
            "【匯出與交接建議】\(exportAdvice)"
        ]
        if !notes.isEmpty {
            lines.append("")
            lines.append("【診斷重點】")
            for n in notes {
                lines.append("  - \(n)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
