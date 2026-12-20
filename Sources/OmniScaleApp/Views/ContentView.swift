import SwiftUI
import UniformTypeIdentifiers
import OmniScaleCore

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 280, ideal: 310, max: 380)
        } detail: {
            detailWorkspace
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button(action: { appState.openFilePicker() }) {
                    Label("加入媒體", systemImage: "plus.circle.fill")
                }
                .help("加入影片、圖片或 GIF 檔案 (⌘O)")
            }

            ToolbarItem(placement: .principal) {
                Picker("工作區", selection: $appState.selectedTab) {
                    ForEach(WorkspaceTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.iconName).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 420)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if !appState.allEnginesInstalled {
                    Button(action: { appState.selectedTab = .engines }) {
                        Label("安裝引擎", systemImage: "arrow.down.circle.fill")
                            .foregroundColor(.orange)
                    }
                }

                if appState.isProcessingQueue {
                    Button(action: { appState.cancelProcessing() }) {
                        Label("停止處理", systemImage: "stop.circle.fill")
                            .foregroundColor(.red)
                    }
                } else {
                    Button(action: { appState.startQueue() }) {
                        Label("全部全自動開始", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(appState.tasks.isEmpty)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.purple, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Color.purple.opacity(0.12))
                    .overlay(
                        VStack(spacing: 10) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 48))
                                .foregroundStyle(.purple)
                            Text("放開滑鼠以加入並自動分析片源質量")
                                .font(.title2.bold())
                        }
                    )
                    .padding(12)
            }
        }
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            // Queue header
            HStack {
                Text("任務佇列 (\(appState.tasks.count))")
                    .font(.headline)
                Spacer()
                if !appState.tasks.isEmpty {
                    Button("清空") {
                        appState.tasks.removeAll()
                        appState.selectedTaskID = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if appState.tasks.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "film.stack")
                        .font(.system(size: 42))
                        .foregroundStyle(.secondary)
                    Text("拖放影片 / 音訊 / 圖片 / GIF 至此")
                        .font(.headline)
                    Text("支援 Real-CUGAN · RelayVSR · LTX · LoRA · SVFR / CodeFormer · SeedVR2 · SVFI-RIFE · AudioSR · FxSound · 2TO5.1/7.1 · HDR10/DV 8.1 · MKVToolNix\n拖入後將自動進行智能畫質與多音軌診斷")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                    Button(action: { appState.openFilePicker() }) {
                        Label("瀏覽本機檔案", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(selection: $appState.selectedTaskID) {
                    ForEach(appState.tasks) { task in
                        TaskRowView(task: task)
                            .tag(task.id)
                            .contextMenu {
                                Button("重新智能分析") {
                                    Task { await appState.analyzeTask(id: task.id) }
                                }
                                if let outURL = task.outputURL {
                                    if task.mediaType == .video && task.status == .completed && !outURL.lastPathComponent.contains("_DV81") {
                                        Button("繼續轉 Dolby Vision 8.1 (無損 RPU)") {
                                            appState.continueHDRToDolbyVision(from: task.id)
                                        }
                                    }
                                    Button("在 Finder 中顯示結果") {
                                        appState.revealInFinder(outURL)
                                    }
                                }
                                Divider()
                                Button("從佇列移除", role: .destructive) {
                                    appState.removeTask(id: task.id)
                                }
                            }
                    }
                }
                .listStyle(.sidebar)
            }

            Divider()
            hardwareFooter
        }
    }

    private var hardwareFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "applelogo")
                    .foregroundStyle(.purple)
                Text(appState.hardware.chipName)
                    .font(.caption.bold())
                    .lineLimit(1)
                Spacer()
                Text("\(appState.hardware.totalMemoryGB) GB RAM")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.1), in: Capsule())
            }

            HStack(spacing: 8) {
                let installedCount = appState.engineStatuses.filter(\.isInstalled).count
                Circle()
                    .fill(appState.allEnginesInstalled ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text("AI 引擎 \(installedCount)/\(appState.engineStatuses.count) · FFmpeg \(appState.ffmpegReady ? "✓" : "✗")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "SSD %.0fGB", appState.hardware.availableDiskGB))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private var detailWorkspace: some View {
        VStack(spacing: 0) {
            if let notice = appState.activeNotice {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bell.badge.fill")
                        .foregroundStyle(.cyan)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(notice.title)
                            .font(.subheadline.bold())
                            .foregroundStyle(.cyan)
                        Text(notice.detail)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                    }
                    Spacer()
                    Button(action: { appState.dismissNotice() }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("關閉提示")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.cyan.opacity(0.14))
                Divider()
            }

            switch appState.selectedTab {
            case .analysis:
                SmartAnalysisView()
            case .settings:
                ModelSettingsView()
            case .engines:
                EngineHubView()
            case .compare:
                CompareAndLogsView()
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var found = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            found = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    Task { @MainActor in
                        appState.addFiles([url], autoAnalyze: true)
                    }
                } else if let url = item as? URL {
                    Task { @MainActor in
                        appState.addFiles([url], autoAnalyze: true)
                    }
                }
            }
        }
        return found
    }
}

struct TaskRowView: View {
    let task: MediaTaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: task.mediaType.iconName)
                    .foregroundStyle(statusColor)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.fileName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(task.stageDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let report = task.analysis {
                    Text(report.detailedGrade.rawValue)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 26, minHeight: 22)
                        .background(gradeColor(report.qualityGrade), in: RoundedRectangle(cornerRadius: 6))
                }
            }

            // Compact active feature badges so queued pipelines are clear at a glance
            let badges = compactTaskBadges(for: task)
            if !badges.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(badges, id: \.self) { badge in
                            Text(badge)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }

            if task.status == .processing || task.status == .analyzing {
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: task.status == .analyzing ? nil : task.progress)
                        .progressViewStyle(.linear)
                        .tint(.purple)
                    if task.status == .processing {
                        HStack(spacing: 6) {
                            Text(String(format: "%.0f%%", task.progress * 100))
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(.purple)
                            if task.currentFPS > 0.05 {
                                Text(String(format: "· %.1f fps", task.currentFPS))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(formatETA(task.etaSeconds))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.cyan)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func compactTaskBadges(for task: MediaTaskItem) -> [String] {
        var tags: [String] = []
        let c = task.config
        if task.mediaType != .audio && c.upscaleEngine != .none {
            tags.append(c.upscaleEngine == .seedVR2 ? "SeedVR2 \(c.seedVR2.targetResolution)p" : "\(c.scaleFactor)x")
        }
        if c.faceRestoration.isEnabled { tags.append(c.faceRestoration.engine.shortLabel) }
        if c.lora.isActive { tags.append("LoRA×\(c.lora.activeAdapters.count)") }
        if task.mediaType == .video && c.interpolationEngine != .none { tags.append("RIFE \(c.interpolationMultiplier)x") }
        if task.mediaType == .video && c.hdr.hdrToDolbyVision.enabled { tags.append("DV 8.1") }
        else if task.mediaType == .video && c.hdr.enabled { tags.append("HDR10") }
        if c.audioSR.enabled { tags.append("AudioSR") }
        if c.surround.enabled { tags.append(c.surround.targetChannels.shortLabel) }
        if c.fxSound.enabled { tags.append("FxSound") }
        return tags
    }

    private func formatETA(_ seconds: Double?) -> String {
        guard let s = seconds, s.isFinite, s >= 0 else { return "預計時間計算中..." }
        let total = Int(s.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let sec = total % 60
        if h > 0 {
            return String(format: "預計剩餘 %d:%02d:%02d", h, m, sec)
        }
        return String(format: "預計剩餘 %02d:%02d", m, sec)
    }

    private var statusColor: Color {
        switch task.status {
        case .completed: return .green
        case .processing, .analyzing: return .purple
        case .failed: return .red
        case .cancelled: return .orange
        default: return .secondary
        }
    }

    private func gradeColor(_ grade: QualityGrade) -> Color {
        switch grade {
        case .s: return .purple
        case .a: return .green
        case .b: return .blue
        case .c: return .orange
        case .d: return .red
        }
    }
}
