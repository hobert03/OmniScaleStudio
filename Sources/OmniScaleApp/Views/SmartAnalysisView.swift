import SwiftUI
import AppKit
import OmniScaleCore

struct SmartAnalysisView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        if let idx = appState.selectedTaskIndex {
            let task = appState.tasks[idx]
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerCard(task: task)

                    if task.status == .analyzing {
                        HStack(spacing: 12) {
                            ProgressView()
                            VStack(alignment: .leading) {
                                Text("正在進行多幀空間頻域與時序幀律分析...")
                                    .font(.headline)
                                Text(task.stageDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    } else if let report = task.analysis, let rec = task.recommendation {
                        recommendationHeroCard(task: task, report: report, rec: rec)
                        if task.mediaType == .video {
                            topazHandoffQuickCard(task: task)
                        }
                        if let qc = task.qcReport {
                            outputQCReportCard(qc: qc)
                        }
                        if let outAudioQC = task.audioOutputQC {
                            let matchedInput = report.audioInputTracks.first(where: { $0.trackIndex == task.config.surround.selectedAudioTrackIndex })
                                ?? report.audioInputQuality
                            audioQualityReportCard(
                                report: outAudioQC,
                                inputBaseline: matchedInput,
                                taskID: task.id
                            )
                        }
                        if report.audioInputTracks.count > 1 {
                            multiTrackInputAudioCard(
                                tracks: report.audioInputTracks,
                                selectedTrackIndex: task.config.surround.selectedAudioTrackIndex,
                                taskID: task.id
                            )
                        } else if task.audioOutputQC == nil, let inAudioQC = report.audioInputQuality {
                            audioQualityReportCard(
                                report: inAudioQC,
                                inputBaseline: nil,
                                taskID: task.id
                            )
                        }
                        metricsGrid(report: report)
                        contentConfidenceCard(report: report)
                        diagnosticNotesCard(report: report, rec: rec)
                    } else {
                        VStack(spacing: 12) {
                            Text("尚未分析此檔案")
                                .font(.headline)
                            Button(action: {
                                Task { await appState.analyzeTask(id: task.id) }
                            }) {
                                Label("立即智能識別片源質量", systemImage: "wand.and.stars")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(32)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }

                    if let err = task.errorMessage {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(err)
                                .font(.callout)
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(22)
            }
        } else {
            emptyWelcomeView
        }
    }

    private var emptyWelcomeView: some View {
        VStack(spacing: 20) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 64))
                .foregroundStyle(
                    LinearGradient(colors: [.purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            Text("OmniScale Studio · macOS ARM 原生工作站")
                .font(.largeTitle.bold())
            Text("融合 Real-CUGAN · SLV 雪豹視覺 · ReCaVSR · RelayVSR · LTX · FlashVSR+ · SeedVR2 · SVFR / CodeFormer · OmniDSP · SVFI-RIFE · AudioSR · FxSound · 2TO5.1/7.1\n全自動畫質與音訊 DSP 診斷，支援多模型疊加、免授權迭代調參與 5.1/7.1 環繞聲同步升混")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 620)

            HStack(spacing: 14) {
                Button(action: { appState.openFilePicker() }) {
                    Label("選擇影片 / 圖片 / GIF", systemImage: "plus.circle.fill")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .controlSize(.large)

                Button(action: { appState.selectedTab = .engines }) {
                    Label("引擎與模型管理", systemImage: "cpu")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.orange)
                Text("溫馨提示：本軟件於 GitHub 永久免費開源，若閣下付費購得請即刻退貨並舉報賣家")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.10), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.orange.opacity(0.32), lineWidth: 1)
            )
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private func headerCard(task: MediaTaskItem) -> some View {
        HStack(spacing: 16) {
            Group {
                if let path = task.previewImagePath, let nsImg = NSImage(contentsOf: path) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.white.opacity(0.06)
                        Image(systemName: task.mediaType.iconName)
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 176, height: 100)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(task.fileName)
                        .font(.title3.bold())
                        .lineLimit(1)
                    Spacer()
                    if let out = task.outputURL {
                        if task.mediaType == .video && task.status == .completed && !out.lastPathComponent.contains("_DV81") {
                            Button(action: { appState.continueHDRToDolbyVision(from: task.id) }) {
                                Label("繼續轉 Dolby Vision 8.1", systemImage: "sparkles.tv.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                            .controlSize(.small)
                            .help("直接承接此 HDR10 成品，執行零視訊重編碼的 HDR10 → Dolby Vision Profile 8.1 動態 L1 RPU 注入")
                        }
                        Button(action: { appState.revealInFinder(out) }) {
                            Label("打開輸出檔案", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if let meta = task.analysis?.metadata {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if task.mediaType != .audio {
                                metaPill(meta.resolutionLabel, icon: "aspectratio")
                            }
                            if task.mediaType == .video || task.mediaType == .animatedImage {
                                metaPill(String(format: "%.2f fps", meta.fps), icon: "speedometer")
                            }
                            if task.mediaType != .image {
                                metaPill(meta.durationFormatted, icon: "clock")
                            }
                            metaPill(meta.codecName.uppercased(), icon: "film")
                            if meta.bitrateBps > 0 {
                                metaPill(meta.bitrateMbpsString, icon: "waveform")
                            }
                            if meta.audioStreamCount > 1 {
                                let langs = meta.audioTracks
                                    .map { $0.language.isEmpty || $0.language.lowercased() == "und" ? "#\($0.audioIndex + 1)" : $0.language.uppercased() }
                                    .prefix(4)
                                    .joined(separator: "/")
                                metaPill("\(meta.audioStreamCount) 音軌 (\(langs))", icon: "music.note.list")
                            } else if meta.audioStreamCount > 0 {
                                metaPill(meta.audioLayoutLabel, icon: "hifispeaker.2")
                            }
                            if meta.subtitleStreamCount > 0 {
                                metaPill("\(meta.subtitleStreamCount) 字幕", icon: "captions.bubble")
                            }
                        }
                        .padding(.vertical, 1)
                    }
                } else {
                    Text(task.inputURL.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if task.status == .processing {
                    VStack(alignment: .leading, spacing: 5) {
                        ProgressView(value: task.progress)
                            .tint(.purple)
                        HStack(spacing: 10) {
                            Text(String(format: "%.0f%% · %@", task.progress * 100, task.stageDescription))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            if task.currentFPS > 0.05 {
                                Text(String(format: "%.1f fps", task.currentFPS))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(formatETA(task.etaSeconds))
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(.cyan)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func recommendationHeroCard(task: MediaTaskItem, report: QualityAnalysisReport, rec: AutoRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Label("全自動智能推薦方案", systemImage: "sparkles")
                            .font(.caption.bold())
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.purple.opacity(0.18), in: Capsule())

                        Text("片源評級 \(report.detailedGrade.rawValue) (\(Int(report.overallScore))/100)")
                            .font(.caption.bold())
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.cyan.opacity(0.15), in: Capsule())
                    }

                    Text(rec.profileTitle)
                        .font(.title2.bold())
                    Text(rec.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if task.mediaType != .audio {
                        HStack(spacing: 6) {
                            Text("片源類型校正：")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach([ContentType.liveAction, ContentType.anime2D, ContentType.cg3D], id: \.self) { ct in
                                Button(ct == .liveAction ? "實拍 / 電視劇" : (ct == .anime2D ? "2D 動漫" : "3D CG")) {
                                    appState.overrideContentType(for: task.id, to: ct)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                                .tint(report.contentType == ct ? .purple : .gray.opacity(0.35))
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("預期輸出")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(rec.estimatedOutputResolution)
                        .font(.headline.monospacedDigit())
                    Text(rec.estimatedOutputFPS)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.cyan)
                }
            }

            // Action Buttons
            HStack(spacing: 12) {
                Button(action: {
                    appState.applyRecommendation(for: task.id)
                    appState.startSingleTask(id: task.id)
                }) {
                    Label("一鍵全自動超分補幀", systemImage: "bolt.fill")
                        .frame(minWidth: 165)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .controlSize(.large)
                .disabled(appState.isProcessingQueue)

                if task.mediaType == .video {
                    Button(action: {
                        appState.applyRecommendation(for: task.id)
                        appState.runSampleQCOnly(id: task.id)
                    }) {
                        Label("先試跑 \(task.config.outputQC.sampleDurationSeconds)s 質檢", systemImage: "checkmark.shield")
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                    .controlSize(.large)
                    .disabled(appState.isProcessingQueue)
                }

                Button(action: {
                    appState.applyRecommendation(for: task.id)
                }) {
                    Label("套用推薦參數", systemImage: "checkmark.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button(action: {
                    appState.selectedTab = .settings
                }) {
                    Label("進入專家微調", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Spacer()

                Button(action: {
                    Task { await appState.analyzeTask(id: task.id) }
                }) {
                    Label("重新分析", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [Color.purple.opacity(0.22), Color.blue.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.purple.opacity(0.45), lineWidth: 1)
        )
    }

    private func metricsGrid(report: QualityAnalysisReport) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            metricTile(
                title: "邊緣清晰度",
                value: report.sharpnessScore,
                subtitle: report.sharpnessScore >= 60 ? "銳利清晰" : (report.sharpnessScore >= 35 ? "中等銳度" : "偏模糊"),
                tint: report.sharpnessScore >= 55 ? .green : .orange
            )
            metricTile(
                title: "畫面噪點 / 顆粒",
                value: report.noiseScore,
                subtitle: report.noiseScore < 20 ? "極為乾淨" : (report.noiseScore < 45 ? "輕微噪點" : "噪點偏重"),
                tint: report.noiseScore < 25 ? .green : (report.noiseScore < 50 ? .yellow : .red)
            )
            metricTile(
                title: "DCT 壓縮塊效應",
                value: report.blockinessScore,
                subtitle: report.blockinessScore < 20 ? "高碼率無塊" : (report.blockinessScore < 45 ? "串流輕微壓縮" : "明顯壓縮塊"),
                tint: report.blockinessScore < 25 ? .green : (report.blockinessScore < 50 ? .orange : .red)
            )
            metricTile(
                title: "色彩斷層 (Banding)",
                value: report.bandingScore,
                subtitle: report.bandingScore < 25 ? "漸層平順" : "建議 10-bit 輸出",
                tint: report.bandingScore < 25 ? .green : .orange
            )
            metricTile(
                title: "動漫重複幀比例",
                value: report.duplicateFrameRatio * 100.0,
                subtitle: report.cadence.rawValue,
                tint: report.cadence.needsDedup ? .purple : .cyan
            )
            metricTile(
                title: "畫面動態強度",
                value: report.averageMotionScore,
                subtitle: "偵測 \(report.detectedSceneCuts) 處轉場",
                tint: .blue
            )
        }
    }

    private func metricTile(title: String, value: Double, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.0f", value))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(tint)
            }
            ProgressView(value: min(100, max(0, value)), total: 100)
                .tint(tint)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func contentConfidenceCard(report: QualityAnalysisReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("片源類型 AI 識別置信度")
                    .font(.headline)
                Spacer()
                Text("判定：\(report.contentType.displayName)")
                    .font(.subheadline.bold())
                    .foregroundStyle(.purple)
            }
            HStack(spacing: 16) {
                confidenceBar(label: "2D 動漫 / 插畫", pct: report.animeConfidence, color: .purple)
                confidenceBar(label: "實拍影像", pct: report.liveActionConfidence, color: .blue)
                confidenceBar(label: "3D CG / 遊戲", pct: report.cg3DConfidence, color: .cyan)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func confidenceBar(label: String, pct: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text("\(Int((pct * 100).rounded()))%").font(.caption.monospacedDigit().bold())
            }
            ProgressView(value: pct, total: 1.0).tint(color)
        }
    }

    private func diagnosticNotesCard(report: QualityAnalysisReport, rec: AutoRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("推薦決策依據與 Apple Silicon 最佳化說明")
                .font(.headline)

            ForEach(rec.reasons, id: \.self) { reason in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                        .padding(.top, 2)
                    Text(reason)
                        .font(.callout)
                }
            }

            ForEach(rec.warnings, id: \.self) { warn in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "cpu.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                        .padding(.top, 2)
                    Text(warn)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func outputQCReportCard(qc: OutputQCReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    qc.passed ? "輸出質量檢測：達標通過" : "輸出質量檢測：觸發自動修復優化",
                    systemImage: qc.passed ? "checkmark.shield.fill" : "wrench.and.screwdriver.fill"
                )
                .font(.headline)
                .foregroundStyle(qc.passed ? .green : .orange)

                Spacer()

                Text("第 \(qc.attemptIndex) 輪 · \(Int(qc.score.rounded()))/100 (\(qc.detailedGrade.rawValue))")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background((qc.passed ? Color.green : Color.orange).opacity(0.2), in: Capsule())
            }

            Text(qc.summary)
                .font(.callout)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    metaPill(String(format: "樣本區間 %.0fs 起 (%.0fs)", qc.sampleStartSeconds, qc.sampleDurationSeconds), icon: "scissors")
                    metaPill(String(format: "清晰度 %.0f→%.0f", qc.sourceSharpness, qc.outputSharpness), icon: "sparkles")
                    metaPill(String(format: "塊效應 %.0f", qc.outputBlockiness), icon: "square.grid.3x3")
                    metaPill(String(format: "噪點 %.0f", qc.outputNoise), icon: "aqi.medium")
                    metaPill(String(format: "偏色 %.1f", qc.colorShiftDelta), icon: "paintpalette")
                    metaPill(String(format: "順滑度 %.0f", qc.temporalSmoothnessScore), icon: "waveform.path")
                }
                .padding(.vertical, 1)
            }

            if !qc.remediationApplied.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已自動執行的畫質修復調參：")
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                    ForEach(qc.remediationApplied, id: \.self) { step in
                        Text("• \(step)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((qc.passed ? Color.green : Color.orange).opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke((qc.passed ? Color.green : Color.orange).opacity(0.35), lineWidth: 1)
        )
    }

    private func audioQualityReportCard(
        report: AudioQualityReport,
        inputBaseline: AudioQualityReport?,
        taskID: UUID
    ) -> some View {
        let tint: Color = report.passed ? .green : .orange
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    report.isOutputCheck
                        ? (report.passed ? "輸出音訊質量檢測：達標通過" : "輸出音訊質量評分不佳（建議重新處理）")
                        : "輸入音訊質量診斷 (EBU R128 DSP)",
                    systemImage: report.passed ? "waveform.badge.checkmark" : "waveform.badge.exclamationmark"
                )
                .font(.headline)
                .foregroundStyle(tint)

                Spacer()

                if let baseline = inputBaseline, report.isOutputCheck {
                    Text("輸入 \(Int(baseline.score.rounded())) (\(baseline.audioGrade.rawValue)) → 輸出 \(Int(report.score.rounded()))/100 (\(report.audioGrade.rawValue))")
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.2), in: Capsule())
                } else {
                    Text("\(Int(report.score.rounded()))/100 (\(report.audioGrade.rawValue) 級)")
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.2), in: Capsule())
                }
            }

            Text(report.summary)
                .font(.callout)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    metaPill(report.channelLayout, icon: "hifispeaker.2")
                    if report.sampleRate > 0 {
                        metaPill("\(report.sampleRate / 1000) kHz", icon: "waveform")
                    }
                    metaPill(String(format: "%.1f LUFS", report.integratedLUFS), icon: "speaker.wave.3")
                    metaPill(String(format: "峰值 %.1f dBTP", report.truePeakDBTP), icon: "chart.bar.xaxis")
                    metaPill(String(format: "動態 %.1f dB", report.dynamicRangeDB), icon: "dial.high")
                    if report.channels >= 6 {
                        metaPill("活躍聲道 \(report.activeChannelCount)/\(report.channels)", icon: "dot.radiowaves.left.and.right")
                    }
                }
                .padding(.vertical, 1)
            }

            if report.isOutputCheck && !report.passed {
                HStack(spacing: 12) {
                    Button(action: { appState.reprocessTaskWithAudioFix(id: taskID) }) {
                        Label("套用音訊修復方案並重新處理", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(appState.isProcessingQueue)

                    if !report.suggestedFixes.isEmpty {
                        Text(report.suggestedFixes.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(tint.opacity(0.35), lineWidth: 1)
        )
    }

    private func formatETA(_ seconds: Double?) -> String {
        guard let s = seconds, s.isFinite, s >= 0 else { return "預計剩餘：計算中..." }
        let total = Int(s.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let sec = total % 60
        if h > 0 {
            return String(format: "預計剩餘：%d:%02d:%02d", h, m, sec)
        }
        return String(format: "預計剩餘：%02d:%02d", m, sec)
    }

    private func topazHandoffQuickCard(task: MediaTaskItem) -> some View {
        let dir = task.config.topazHandoff.direction
        let advice = (dir == .disabled) ? nil : appState.topazAdvice(for: task, overrideDirection: dir)
        let baseName = task.inputURL.deletingPathExtension().lastPathComponent
        let fileDetected = TopazAdvisorEngine.parseModels(from: baseName, isFilename: true)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Topaz Video AI 接手模式 (預設關閉 · 可手動切換 Input / Output 接手)", systemImage: "arrow.left.arrow.right.circle.fill")
                    .font(.headline)
                    .foregroundStyle(dir == .disabled ? Color.secondary : Color.cyan)
                Spacer()
                Text(dir == .disabled ? "預設關閉" : dir.shortLabel)
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((dir == .disabled ? Color.gray : Color.cyan).opacity(0.20), in: Capsule())
                    .foregroundStyle(dir == .disabled ? Color.secondary : Color.cyan)
            }

            HStack(spacing: 10) {
                Button(action: { appState.applyTopazHandoffMode(for: task.id, direction: .inputHandoff) }) {
                    Label("Input 接手 (Topaz→OmniScale)", systemImage: "tray.and.arrow.down.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(dir == .inputHandoff ? .cyan : .gray.opacity(0.4))

                Button(action: { appState.applyTopazHandoffMode(for: task.id, direction: .outputHandoff) }) {
                    Label("Output 接手 (OmniScale→Topaz)", systemImage: "tray.and.arrow.up.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(dir == .outputHandoff ? .purple : .gray.opacity(0.4))

                if dir != .disabled {
                    Button("關閉接手") {
                        appState.applyTopazHandoffMode(for: task.id, direction: .disabled)
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()
                if advice != nil {
                    Button(action: { appState.copyTopazAdviceToClipboard(for: task) }) {
                        Label("複製 Topaz 參數", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
            }

            if dir == .disabled {
                if !fileDetected.isEmpty {
                    Text("💡 偵測到檔名含 Topaz 模型標籤（\(fileDetected.map(\.badgeLabel).joined(separator: " + "))），目前預設保持關閉接手模式；如需依該模型與畫質接手二次超分或後製，可點擊「Input 接手」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("目前使用 OmniScale 獨立全流程。若影片已經過 Topaz 處理（支援依已用模型與畫質自動決定是否二次超分），或想輸出母帶給 Topaz 精修，可點擊上方按鈕啟用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if dir == .inputHandoff {
                let manualRaw = task.config.topazHandoff.usedTopazModelsInput
                let manualParsed = TopazAdvisorEngine.parseModels(from: manualRaw, isFilename: false)
                let resolved = !manualParsed.isEmpty ? manualParsed : fileDetected

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField(
                            "已使用的 Topaz 模型（自動從檔名識別，或手動輸入簡稱/全稱，如 prob4, nyx3, apo8 / Proteus v4 + Gaia CG）",
                            text: Binding(
                                get: { task.config.topazHandoff.usedTopazModelsInput },
                                set: { appState.updateUsedTopazModels(for: task.id, rawInput: $0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)

                        Button(action: { appState.redetectTopazModelsFromFilename(for: task.id) }) {
                            Label("從檔名識別", systemImage: "text.magnifyingglass")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        if !resolved.isEmpty {
                            Text(!manualParsed.isEmpty ? "已手動指定：" : "檔名自動識別：")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(resolved) { m in
                                Text(m.badgeLabel)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        (m.isInterpolationModel ? Color.purple : (m.isHDRModel ? Color.orange : Color.cyan)).opacity(0.20),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(m.isInterpolationModel ? .purple : (m.isHDRModel ? .orange : .cyan))
                            }
                        }
                        Spacer()
                        Text(
                            task.config.upscaleEngine == .none
                                ? "二次超分：關閉（可於模型設定手動開啟）"
                                : "二次超分：\(task.config.upscaleEngine.rawValue) \(task.config.scaleFactor)x"
                        )
                        .font(.caption2.bold())
                        .foregroundStyle(task.config.upscaleEngine == .none ? Color.secondary : Color.green)
                    }
                }
            }

            if let adv = advice {
                VStack(alignment: .leading, spacing: 6) {
                    if !adv.detectedUsedModels.isEmpty {
                        Text("已識別 Topaz 模型：\(adv.detectedUsedModels.map(\.badgeLabel).joined(separator: " + "))")
                            .font(.caption.bold())
                            .foregroundStyle(.cyan)
                    }
                    Text("推薦 Topaz 模型：\(adv.primaryModel)  ·  \(adv.parameterMode)")
                        .font(.callout.bold())
                    if let sec = adv.secondaryModel {
                        Text(sec)
                            .font(.caption)
                            .foregroundStyle(.purple)
                    }
                    Text(
                        "滑桿建議：Compression \(adv.sliders.revertCompression) · Detail \(adv.sliders.recoverDetails) · Sharpen \(adv.sliders.sharpen) · Noise \(adv.sliders.reduceNoise) · Dehalo \(adv.sliders.dehalo) · Deblur \(adv.sliders.antiAliasDeblur) · OrigDetail \(adv.sliders.recoverOriginalDetail)% · Grain \(adv.sliders.addGrainAmount)"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.cyan)
                    .textSelection(.enabled)

                    if let firstNote = adv.diagnosticNotes.first {
                        Text(firstNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cyan.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.cyan.opacity(0.30), lineWidth: 1)
        )
    }

    private func multiTrackInputAudioCard(
        tracks: [AudioQualityReport],
        selectedTrackIndex: Int,
        taskID: UUID
    ) -> some View {
        let allPassed = tracks.allSatisfy(\.passed)
        let headerTint: Color = allPassed ? .green : .orange

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("輸入音訊質量診斷 (EBU R128 DSP · 共 \(tracks.count) 條多聲軌)", systemImage: "music.note.list")
                    .font(.headline)
                    .foregroundStyle(headerTint)
                Spacer()
                Text(allPassed ? "全軌達標" : "部分音軌偏弱")
                    .font(.caption.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(headerTint.opacity(0.20), in: Capsule())
                    .foregroundStyle(headerTint)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(tracks) { tr in
                    multiTrackAudioRow(
                        tr: tr,
                        isSelected: tr.trackIndex == selectedTrackIndex,
                        taskID: taskID
                    )
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(headerTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(headerTint.opacity(0.32), lineWidth: 1)
        )
    }

    private func multiTrackAudioRow(
        tr: AudioQualityReport,
        isSelected: Bool,
        taskID: UUID
    ) -> some View {
        let rowTint: Color = tr.passed ? .green : .orange
        let bgColor: Color = isSelected ? Color.cyan.opacity(0.10) : Color.white.opacity(0.04)
        let strokeColor: Color = isSelected ? Color.cyan.opacity(0.45) : Color.white.opacity(0.08)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.cyan : Color.secondary)

                Text(tr.trackDisplayName)
                    .font(.subheadline.bold())
                    .lineLimit(1)

                if !tr.codecName.isEmpty {
                    Text(tr.codecName.uppercased())
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }

                Spacer(minLength: 8)

                Text("\(Int(tr.score.rounded()))/100 (\(tr.audioGrade.rawValue) 級)")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(rowTint.opacity(0.20), in: Capsule())
                    .foregroundStyle(rowTint)

                Button(isSelected ? "升混目標軌" : "設為主軌") {
                    appState.selectAudioTrack(for: taskID, trackIndex: tr.trackIndex)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isSelected)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    metaPill(tr.channelLayout, icon: "hifispeaker.2")
                    if tr.sampleRate > 0 {
                        metaPill("\(tr.sampleRate / 1000) kHz", icon: "waveform")
                    }
                    metaPill(String(format: "%.1f LUFS", tr.integratedLUFS), icon: "speaker.wave.3")
                    metaPill(String(format: "峰值 %.1f dBTP", tr.truePeakDBTP), icon: "chart.bar.xaxis")
                    metaPill(String(format: "動態 %.1f dB", tr.dynamicRangeDB), icon: "dial.high")
                    if tr.channels >= 6 {
                        metaPill("活躍聲道 \(tr.activeChannelCount)/\(tr.channels)", icon: "dot.radiowaves.left.and.right")
                    }
                }
                .padding(.vertical, 1)
            }

            if !tr.passed && !tr.detectedDefects.isEmpty {
                Text("⚠️ \(tr.detectedDefects.map(\.rawValue).joined(separator: "、"))")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(strokeColor, lineWidth: 1)
        )
    }

    private func metaPill(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.08), in: Capsule())
    }
}
