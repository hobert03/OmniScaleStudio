import SwiftUI
import AppKit
import AVFoundation
import OmniScaleCore

private enum CompareInspectorMode: String, CaseIterable, Identifiable {
    case abSplit = "A/B 滑桿 (ICAT)"
    case quadSync = "四格 (ICAT)"
    case diffHeatmap = "差異熱力圖"
    case streamEye = "StreamEye"
    case vmafMediaInfo = "VMAF / MediaInfo"
    case mpsInspection = "MPS 異常質檢"

    var id: String { rawValue }
}

struct CompareAndLogsView: View {
    @EnvironmentObject var appState: AppState
    @State private var mode: CompareInspectorMode = .abSplit
    @State private var splitPosition: Double = 0.5
    @State private var verticalSplit: Bool = false
    @State private var flickerShowB: Bool? = nil          // nil = normal split, false = full A, true = full B
    @State private var zoomScale: Double = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var scrubSeconds: Double = 1.0
    @State private var slotBOffsetSeconds: Double = 0.0   // Per-slot alignment offset for Slot B
    @State private var showStreamEyeQPBlocks: Bool = false
    @State private var extraSlotURLs: [URL] = []          // Slot C & Slot D (ICAT up to 4-way compare!)
    @State private var syncedFrameImages: [NSImage?] = []
    @State private var diffImage: NSImage? = nil
    @State private var motionVectorImage: NSImage? = nil
    @State private var streamEyeReport: StreamEyeAnalysisReport? = nil
    @State private var streamEyeSourceReport: StreamEyeAnalysisReport? = nil
    @State private var vmafReport: VisualCompareStreamEyeEngine.VMAFComparisonReport? = nil
    @State private var mediaInfoReport: VisualCompareStreamEyeEngine.MediaInfoReport? = nil
    @State private var mpsReport: VisualCompareStreamEyeEngine.MPSQualityInspectionReport? = nil
    @State private var isAnalyzingCompare: Bool = false
    @State private var isPlayingSync: Bool = false
    @State private var playbackSpeed: Double = 0.5
    @State private var syncPlayTask: Task<Void, Never>? = nil
    @State private var eyedropperReadout: String = ""
    @State private var statusHint: String = ""

    private let compareEngine = VisualCompareStreamEyeEngine()

    private var activeMediaURLs: [URL] {
        var list: [URL] = []
        if let task = appState.selectedTask {
            list.append(task.inputURL)
            if let out = task.outputURL, FileManager.default.fileExists(atPath: out.path) {
                list.append(out)
            }
        }
        for u in extraSlotURLs where !list.contains(u) && list.count < 4 {
            list.append(u)
        }
        return Array(list.prefix(4))
    }

    private var maxScrubDuration: Double {
        max(1.0, appState.selectedTask?.analysis?.metadata.durationSeconds ?? 10.0)
    }

    var body: some View {
        VSplitView {
            // Top: ICAT / video-compare / StreamEye Multi-Mode Visual Inspector
            VStack(alignment: .leading, spacing: 10) {
                topToolbar

                if activeMediaURLs.count >= 1 {
                    timelineAndZoomBar
                }

                Group {
                    switch mode {
                    case .abSplit:
                        abSplitContent
                    case .quadSync:
                        quadSyncContent
                    case .diffHeatmap:
                        diffHeatmapContent
                    case .streamEye:
                        streamEyeContent
                    case .vmafMediaInfo:
                        vmafAndMediaInfoContent
                    case .mpsInspection:
                        mpsInspectionContent
                    }
                }
                .frame(minHeight: 270)
            }
            .padding(16)

            // Bottom: Live Pipeline Console Log
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("實時管線日誌 (\(appState.logs.count))", systemImage: "terminal")
                        .font(.headline)
                    Spacer()
                    Button("複製日誌") {
                        let text = appState.logs.map { "[\(formatTime($0.timestamp))] \($0.message)" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("清空") {
                        appState.logs.removeAll()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(appState.logs) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(formatTime(entry.timestamp))
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text(entry.message)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(logColor(entry.level))
                                        .textSelection(.enabled)
                                }
                                .id(entry.id)
                            }
                        }
                        .padding(10)
                    }
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    .onChange(of: appState.logs.count) { _, _ in
                        if let last = appState.logs.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
            .padding(16)
        }
        .onDisappear {
            stopSyncedPlayback()
        }
    }

    // MARK: - Top Toolbar & Timeline Controls

    private var topToolbar: some View {
        HStack(spacing: 10) {
            Picker("檢視模式", selection: $mode) {
                ForEach(CompareInspectorMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 580)

            Spacer()

            Button(action: addComparisonSlot) {
                Label("加入對比槽 (\(activeMediaURLs.count)/4)", systemImage: "plus.rectangle.on.rectangle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(activeMediaURLs.count >= 4)

            if !extraSlotURLs.isEmpty {
                Button("清除額外槽") {
                    extraSlotURLs.removeAll()
                    syncedFrameImages.removeAll()
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }

            if activeMediaURLs.count >= 2 {
                Button(action: launchExternalVideoCompare) {
                    Label("video-compare", systemImage: "play.rectangle.on.rectangle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("若已透過 brew install video-compare 安裝，將直接以 SDL2 60fps 視窗開啟逐幀對比")
            }

            if let task = appState.selectedTask, let out = task.outputURL {
                Button(action: { appState.revealInFinder(out) }) {
                    Label("Finder", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var frameStepSeconds: Double {
        let fps = appState.selectedTask?.analysis?.metadata.fps ?? 24.0
        return 1.0 / max(1.0, fps)
    }

    private var timelineAndZoomBar: some View {
        HStack(spacing: 8) {
            Text(String(format: "%.2fs", scrubSeconds))
                .font(.caption.monospacedDigit())
                .frame(width: 52, alignment: .leading)

            Button("-1幀") {
                scrubSeconds = max(0, scrubSeconds - frameStepSeconds)
                Task { await refreshSyncedAnalysis() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .keyboardShortcut(.leftArrow, modifiers: [])

            Button("-0.5s") {
                scrubSeconds = max(0, scrubSeconds - 0.5)
                Task { await refreshSyncedAnalysis() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Slider(value: $scrubSeconds, in: 0...maxScrubDuration)

            Button("+0.5s") {
                scrubSeconds = min(maxScrubDuration, scrubSeconds + 0.5)
                Task { await refreshSyncedAnalysis() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button("+1幀") {
                scrubSeconds = min(maxScrubDuration, scrubSeconds + frameStepSeconds)
                Task { await refreshSyncedAnalysis() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .keyboardShortcut(.rightArrow, modifiers: [])

            Button(action: toggleSyncedPlayback) {
                Label(isPlayingSync ? "暫停" : "同步播放", systemImage: isPlayingSync ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.bordered)
            .tint(isPlayingSync ? .orange : .cyan)
            .controlSize(.mini)

            Picker("倍速", selection: $playbackSpeed) {
                Text("0.25x").tag(0.25)
                Text("0.5x").tag(0.5)
                Text("1x").tag(1.0)
            }
            .labelsHidden()
            .frame(width: 64)

            Button(action: { Task { await refreshSyncedAnalysis() } }) {
                if isAnalyzingCompare {
                    ProgressView().controlSize(.small)
                } else {
                    Label("同步擷取分析", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            .controlSize(.small)
            .disabled(isAnalyzingCompare)

            Picker("縮放", selection: $zoomScale) {
                Text("1x").tag(1.0)
                Text("2x").tag(2.0)
                Text("4x").tag(4.0)
                Text("8x").tag(8.0)
            }
            .labelsHidden()
            .frame(width: 68)
            .onChange(of: zoomScale) { _, newVal in
                if newVal <= 1.01 { panOffset = .zero }
            }

            if zoomScale > 1.01 || panOffset != .zero {
                Button("重置視角") {
                    zoomScale = 1.0
                    panOffset = .zero
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
            }
        }
    }

    // MARK: - Mode 1: A/B Split Slider (ICAT / video-compare)

    @ViewBuilder
    private var abSplitContent: some View {
        let imgA: NSImage? = syncedFrameImages.first.flatMap { $0 }
            ?? (appState.beforePreviewURL ?? appState.selectedTask?.previewImagePath).flatMap { NSImage(contentsOf: $0) }
        let imgB: NSImage? = (syncedFrameImages.count >= 2 ? syncedFrameImages[1] : nil)
            ?? appState.afterPreviewURL.flatMap { NSImage(contentsOf: $0) }

        if let beforeImg = imgA {
            if let afterImg = imgB {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Toggle("垂直分割", isOn: $verticalSplit)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Button(flickerShowB == nil ? "閃爍對比：開(看B)" : (flickerShowB == true ? "閃爍：目前 B（點切 A）" : "閃爍：目前 A（點切 B）")) {
                            if flickerShowB == nil { flickerShowB = true }
                            else { flickerShowB = !(flickerShowB ?? false) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        if flickerShowB != nil {
                            Button("回復滑桿") { flickerShowB = nil }
                                .buttonStyle(.borderless)
                                .controlSize(.mini)
                        }
                        Spacer()
                        if !eyedropperReadout.isEmpty {
                            Text(eyedropperReadout)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.cyan.opacity(0.12), in: Capsule())
                        }
                        Text(String(format: "Slot B 偏移：%+.2fs", slotBOffsetSeconds))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Stepper("", value: $slotBOffsetSeconds, in: -10.0...10.0, step: 0.1)
                            .labelsHidden()
                            .controlSize(.mini)
                    }

                    BeforeAfterSliderView(
                        beforeImage: beforeImg,
                        afterImage: afterImg,
                        split: $splitPosition,
                        panOffset: $panOffset,
                        zoomScale: zoomScale,
                        verticalSplit: verticalSplit,
                        flickerShowB: flickerShowB,
                        onSamplePixel: { pt in
                            eyedropperReadout = Self.sampleRGBDelta(atNormalized: pt, imgA: beforeImg, imgB: afterImg)
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            } else {
                ZStack(alignment: .bottomLeading) {
                    Image(nsImage: beforeImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(zoomScale)
                        .frame(maxWidth: .infinity, minHeight: 260)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Text("原始片源預覽（完成處理或點擊「加入對比槽」即可啟用 ICAT 左右分割對比）")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                }
            }
        } else {
            emptyPlaceholder
        }
    }

    // MARK: - Mode 2: 4-Way Synchronized Quad View (NVIDIA ICAT 2x2)

    @ViewBuilder
    private var quadSyncContent: some View {
        let urls = activeMediaURLs
        if urls.isEmpty {
            emptyPlaceholder
        } else {
            let slotNames = ["A", "B", "C", "D"]
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Array(urls.enumerated()), id: \.offset) { idx, url in
                    ZStack(alignment: .topLeading) {
                        if idx < syncedFrameImages.count, let img = syncedFrameImages[idx] {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .scaleEffect(zoomScale)
                                .offset(panOffset)
                                .frame(maxWidth: .infinity, minHeight: 130, maxHeight: 180)
                                .clipped()
                                .gesture(
                                    DragGesture()
                                        .onChanged { v in
                                            if zoomScale > 1.01 {
                                                panOffset = v.translation
                                            }
                                        }
                                )
                        } else {
                            Color.black.opacity(0.45)
                                .frame(minHeight: 130, maxHeight: 180)
                                .overlay(
                                    Text("點擊「同步擷取分析」載入槽位 \(slotNames[idx])")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                )
                        }
                        Text("[\(slotNames[idx])] \(url.lastPathComponent)")
                            .font(.caption2.bold())
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.70), in: Capsule())
                            .padding(6)
                    }
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - Mode 3: Amplified Difference Heatmap (video-compare diff)

    @ViewBuilder
    private var diffHeatmapContent: some View {
        if let dImg = diffImage {
            ZStack(alignment: .topLeading) {
                Image(nsImage: dImg)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(zoomScale)
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Text("像素差異 4x 放大熱力圖（純黑=一致 · 亮色=超分重建邊緣或壓縮偽影差異）")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.70), in: Capsule())
                    .padding(10)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "square.stack.3d.down.right")
                    .font(.title)
                    .foregroundStyle(.cyan)
                Text(activeMediaURLs.count >= 2
                     ? "點擊上方「同步擷取分析」即可生成 A/B 兩支影片在該時間點的像素差異熱力圖"
                     : "需至少載入 2 支影片（原片＋成品，或透過「加入對比槽」匯入）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Mode 4: Elecard StreamEye-style I/P/B Bit Allocation + Motion Vectors

    @ViewBuilder
    private var streamEyeContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let rep = streamEyeReport {
                HStack {
                    Label("StreamEye 幀位元分配圖 (I=紅 / P=藍 / B=綠 · 點擊任一幀可跳轉檢視)", systemImage: "chart.bar.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                    Spacer()
                    Toggle("QP/宏塊", isOn: $showStreamEyeQPBlocks)
                        .toggleStyle(.checkbox)
                        .font(.caption2)
                    Text(rep.summary)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let srcRep = streamEyeSourceReport {
                    Text(String(
                        format: "A/B 雙片源碼流對比 — Slot A 原片：平均 %.1f KB/幀 (GOP %.1f)  vs  Slot B 成品：平均 %.1f KB/幀 (GOP %.1f)",
                        Double(srcRep.averageFrameBytes) / 1024.0, srcRep.averageGOPSize,
                        Double(rep.averageFrameBytes) / 1024.0, rep.averageGOPSize
                    ))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.purple)
                }

                // Interactive I/P/B Bar Chart (click any bar to jump to that exact frame + MV!)
                GeometryReader { geo in
                    let maxB = max(1, rep.maxFrameBytes)
                    let count = max(1, rep.frames.count)
                    let barW = max(2.0, (geo.size.width - CGFloat(count)) / CGFloat(count))
                    HStack(alignment: .bottom, spacing: 1) {
                        ForEach(rep.frames) { f in
                            let ratio = CGFloat(f.packetBytes) / CGFloat(maxB)
                            let color: Color = f.pictType == "I" ? .red : (f.pictType == "P" ? .cyan : .green)
                            Rectangle()
                                .fill(color.opacity(0.85))
                                .frame(width: barW, height: max(3, geo.size.height * ratio))
                                .help("幀 #\(f.index) [\(f.pictType)] · \(String(format: "%.1f KB", Double(f.packetBytes) / 1024.0)) @ \(String(format: "%.2fs", f.timestampSeconds))（點擊跳轉）")
                                .onTapGesture {
                                    scrubSeconds = f.timestampSeconds
                                    Task { await refreshSyncedAnalysis() }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                .frame(height: 95)
                .padding(8)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            }

            if let mvImg = motionVectorImage {
                ZStack(alignment: .topLeading) {
                    Image(nsImage: mvImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(zoomScale)
                        .frame(maxWidth: .infinity, minHeight: 145, maxHeight: 220)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("FFmpeg Motion Vector 運動向量覆蓋 (codecview=mv=pf+bf+bb)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.70), in: Capsule())
                        .padding(8)
                }
            } else if streamEyeReport == nil {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                        .font(.title)
                        .foregroundStyle(.purple)
                    Text("點擊上方「同步擷取分析」立即解析 I/P/B 幀位元分配、GOP 結構與運動向量覆蓋圖")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !statusHint.isEmpty {
                        Text(statusHint)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 230)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    // MARK: - Mode 5: FFmpeg libvmaf / SSIM / PSNR + MediaInfo Deep Metadata

    @ViewBuilder
    private var vmafAndMediaInfoContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("FFmpeg libvmaf / SSIM / PSNR 客觀參考評分", systemImage: "gauge.with.dots.needle.67percent")
                        .font(.subheadline.bold())
                        .foregroundStyle(.cyan)
                    Spacer()
                    Button(action: { Task { await runVMAFAndMediaInfo() } }) {
                        Label(isAnalyzingCompare ? "評測中..." : "立即跑 VMAF + MediaInfo", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                    .controlSize(.small)
                    .disabled(isAnalyzingCompare || activeMediaURLs.isEmpty)
                }

                if let v = vmafReport {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(v.summary)
                            .font(.callout.bold())
                            .foregroundStyle(.green)
                        HStack(spacing: 10) {
                            if let score = v.vmafScore {
                                Text(String(format: "VMAF %.2f", score))
                                    .font(.caption.bold().monospacedDigit())
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color.green.opacity(0.20), in: Capsule())
                            }
                            if let s = v.ssimScore {
                                Text(String(format: "SSIM %.4f", s))
                                    .font(.caption.bold().monospacedDigit())
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color.cyan.opacity(0.20), in: Capsule())
                            }
                            if let p = v.psnrDB {
                                Text(String(format: "PSNR %.2f dB", p))
                                    .font(.caption.bold().monospacedDigit())
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color.purple.opacity(0.20), in: Capsule())
                            }
                            Text("評級：\(v.detailedGrade.rawValue)")
                                .font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.orange.opacity(0.22), in: Capsule())
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    Text(activeMediaURLs.count >= 2
                         ? "點擊右上「立即跑 VMAF + MediaInfo」，使用本機 FFmpeg libvmaf 計算 A/B 客觀畫質分數（4K 自動切換 vmaf_4k_v0.6.1）。"
                         : "載入 2 支影片（原片＋成品）可跑 VMAF/SSIM/PSNR；單支影片仍可直接讀取 MediaInfo 深度編碼參數。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let mi = mediaInfoReport {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label(mi.usedMediaInfoCLI ? "MediaInfo 深度中繼資料" : "MediaInfo / FFprobe 深度中繼資料", systemImage: "doc.text.magnifyingglass")
                                .font(.subheadline.bold())
                            Spacer()
                            Text(mi.containerFormat)
                                .font(.caption2.bold())
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                        Text("視訊：\(mi.videoSummary)")
                            .font(.caption)
                            .textSelection(.enabled)
                        Text("HDR / 色彩：\(mi.hdrFormat)  |  字幕軌：\(mi.subtitleCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !mi.writingApp.isEmpty {
                            Text("封裝工具：\(mi.writingApp)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if !mi.encodingSettings.isEmpty {
                            Text("編碼參數：\(mi.encodingSettings)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .textSelection(.enabled)
                        }
                        ForEach(mi.audioSummaries, id: \.self) { aLine in
                            Text("🎵 \(aLine)")
                                .font(.caption2)
                                .foregroundStyle(.cyan)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(4)
        }
    }

    // MARK: - Mode 6: Offline Tencent Cloud MPS-Style Multi-Anomaly Timeline Inspection

    @ViewBuilder
    private var mpsInspectionContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("騰訊雲 MPS 風格離線質檢（黑屏 / 靜幀 / 黑邊 / 無聲時間軸）", systemImage: "checklist.checked")
                        .font(.subheadline.bold())
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(action: { Task { await runOfflineMPSCheck() } }) {
                        Label(isAnalyzingCompare ? "掃描中..." : "執行離線 MPS 掃描", systemImage: "waveform.badge.magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    .disabled(isAnalyzingCompare || activeMediaURLs.isEmpty)
                }

                if let mps = mpsReport {
                    HStack {
                        Text(mps.summary)
                            .font(.callout.bold())
                            .foregroundStyle(mps.events.isEmpty ? .green : .orange)
                        Spacer()
                        if mps.suggestedCropTopBottomPx >= 16, let idx = appState.selectedTaskIndex {
                            Button("套用黑邊 \(mps.suggestedCropTopBottomPx)px 至杜比視界 L5") {
                                appState.tasks[idx].config.hdr.hdrToDolbyVision.cropTopBottomPx = mps.suggestedCropTopBottomPx
                                appState.postNotice(
                                    title: "已自動套用 Dolby Vision Level 5 黑邊裁切",
                                    detail: "已將 MPS 偵測的上下黑邊 \(mps.suggestedCropTopBottomPx) px 填入當前任務的杜比視界 Level 5 參數。"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.purple)
                            .controlSize(.small)
                        }
                    }

                    if !mps.events.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(mps.events) { ev in
                                HStack(spacing: 8) {
                                    Text(ev.timestampLabel)
                                        .font(.caption.bold().monospacedDigit())
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Color.orange.opacity(0.22), in: Capsule())
                                    Text(ev.kind.rawValue)
                                        .font(.caption.bold())
                                    Text(ev.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("跳轉檢視") {
                                        scrubSeconds = ev.startSeconds
                                        mode = .abSplit
                                        Task { await refreshSyncedAnalysis() }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                } else {
                    Text("100% 本機離線掃描（免上傳雲端）：自動偵測黑屏 (`blackdetect`)、靜幀卡頓 (`freezedetect`)、上下黑邊 (`cropdetect`，可用於 Dolby Vision Level 5) 與無聲片段 (`silencedetect`)，點擊異常時間點即可跳轉對比。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(4)
        }
    }

    private func runVMAFAndMediaInfo() async {
        let urls = activeMediaURLs
        guard !urls.isEmpty else { return }
        isAnalyzingCompare = true
        defer { isAnalyzingCompare = false }

        let targetURL = urls.count >= 2 ? urls[1] : urls[0]
        async let miTask = compareEngine.inspectMediaInfo(url: targetURL)
        if urls.count >= 2 {
            vmafReport = await compareEngine.measureVMAFAndSSIM(
                distortedURL: urls[1],
                referenceURL: urls[0],
                startSeconds: scrubSeconds,
                maxSeconds: 20.0
            )
        }
        mediaInfoReport = await miTask
    }

    private func runOfflineMPSCheck() async {
        let urls = activeMediaURLs
        guard let targetURL = urls.count >= 2 ? urls[1] : urls.first else { return }
        isAnalyzingCompare = true
        defer { isAnalyzingCompare = false }
        mpsReport = await compareEngine.runOfflineMPSInspection(url: targetURL, maxScanSeconds: 120.0)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("選擇任務或點擊「加入對比槽」匯入最多 4 支影片／截圖，即可進行 ICAT / Diff / StreamEye 分析")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Actions

    private func addComparisonSlot() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.title = "加入 ICAT / video-compare 對比槽（最多 4 支影片或圖片）"
        if panel.runModal() == .OK {
            for url in panel.urls where extraSlotURLs.count + activeMediaURLs.count < 4 {
                if !extraSlotURLs.contains(url) {
                    extraSlotURLs.append(url)
                }
            }
            Task { await refreshSyncedAnalysis() }
        }
    }

    private func launchExternalVideoCompare() {
        let urls = activeMediaURLs
        guard urls.count >= 2 else { return }
        do {
            try VisualCompareStreamEyeEngine.launchExternalVideoCompare(leftURL: urls[0], rightURL: urls[1])
            appState.appendLog(.success, "🚀 已啟動外部 pixop/video-compare (SDL2) 進行 60fps 逐幀對比")
        } catch {
            appState.postNotice(
                title: "尚未安裝外部 video-compare CLI",
                detail: "可於終端機執行 `brew install video-compare` 安裝；或直接使用內建 ICAT 分割滑桿與差異熱力圖！"
            )
        }
    }

    private func refreshSyncedAnalysis() async {
        let urls = activeMediaURLs
        guard !urls.isEmpty else { return }
        isAnalyzingCompare = true
        statusHint = ""
        defer { isAnalyzingCompare = false }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_icat_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workDir) }
        let frameURLs = await compareEngine.extractSyncedFrames(
            urls: urls,
            atSeconds: scrubSeconds,
            perSlotOffsets: [0.0, slotBOffsetSeconds, 0.0, 0.0],
            outputDir: workDir
        )
        syncedFrameImages = frameURLs.map { $0.flatMap { NSImage(contentsOf: $0) } }

        if frameURLs.count >= 2, let a = frameURLs[0], let b = frameURLs[1] {
            let diffOut = workDir.appendingPathComponent("diff_heatmap.png")
            if let rendered = await compareEngine.renderDifferenceHeatmap(frameA: a, frameB: b, destination: diffOut) {
                diffImage = NSImage(contentsOf: rendered)
            }
        }

        if mode == .streamEye || streamEyeReport == nil {
            let targetForSE = urls.count >= 2 ? urls[1] : urls[0]
            if MediaType.detect(from: targetForSE) == .video {
                async let seTask = compareEngine.analyzeStreamEye(url: targetForSE, startSeconds: scrubSeconds)
                async let seSrcTask: StreamEyeAnalysisReport? = (urls.count >= 2 && MediaType.detect(from: urls[0]) == .video)
                    ? compareEngine.analyzeStreamEye(url: urls[0], startSeconds: scrubSeconds)
                    : nil
                let mvOut = workDir.appendingPathComponent("mv_overlay.png")
                async let mvTask = compareEngine.renderMotionVectorFrame(
                    url: targetForSE,
                    atSeconds: scrubSeconds,
                    destination: mvOut,
                    showQPBlocks: showStreamEyeQPBlocks
                )
                streamEyeReport = await seTask
                streamEyeSourceReport = await seSrcTask
                if let mvURL = await mvTask {
                    motionVectorImage = NSImage(contentsOf: mvURL)
                }
            }
        }
    }

    /// Fast hardware-accelerated frame fetcher for smooth ICAT 0.25x/0.5x/1x playback:
    /// uses Apple VideoToolbox via `AVAssetImageGenerator` (zero disk PNGs!) on MP4/MOV/M4V,
    /// seamlessly falling back to FFmpeg frame-only extraction for MKV or non-AVFoundation formats.
    private func extractFastPlaybackFrames(
        urls: [URL],
        atSeconds: Double,
        perSlotOffsets: [Double]
    ) async -> [NSImage?] {
        let avSupportedExts: Set<String> = ["mp4", "mov", "m4v"]
        let canUseAVForAll = urls.allSatisfy { u in
            let mt = MediaType.detect(from: u)
            return mt == .image || avSupportedExts.contains(u.pathExtension.lowercased())
        }
        if canUseAVForAll {
            return await withTaskGroup(of: (Int, NSImage?).self) { group in
                for (idx, url) in urls.enumerated() {
                    let offset = idx < perSlotOffsets.count ? perSlotOffsets[idx] : 0.0
                    let ts = max(0.0, atSeconds + offset)
                    group.addTask {
                        if MediaType.detect(from: url) == .image {
                            return (idx, NSImage(contentsOf: url))
                        }
                        let asset = AVURLAsset(url: url)
                        let gen = AVAssetImageGenerator(asset: asset)
                        gen.appliesPreferredTrackTransform = true
                        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
                        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
                        let cmTime = CMTime(seconds: ts, preferredTimescale: 600)
                        if let cg = try? await gen.image(at: cmTime).image {
                            return (idx, NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                        }
                        return (idx, nil)
                    }
                }
                var out = [NSImage?](repeating: nil, count: urls.count)
                for await (idx, img) in group {
                    if idx < out.count { out[idx] = img }
                }
                return out
            }
        }

        // Fast FFmpeg frame-only fallback (skips DiffHeatmap/StreamEye subprocesses during playback & cleans temp dir!)
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniscale_icat_play_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workDir) }
        let frameURLs = await compareEngine.extractSyncedFrames(
            urls: urls,
            atSeconds: atSeconds,
            perSlotOffsets: perSlotOffsets,
            outputDir: workDir
        )
        return frameURLs.map { $0.flatMap { NSImage(contentsOf: $0) } }
    }

    private func toggleSyncedPlayback() {
        if isPlayingSync {
            stopSyncedPlayback()
            return
        }
        guard !activeMediaURLs.isEmpty else { return }
        isPlayingSync = true
        syncPlayTask = Task {
            let avFastExts: Set<String> = ["mp4", "mov", "m4v"]
            while !Task.isCancelled && isPlayingSync {
                let urls = await MainActor.run { activeMediaURLs }
                let isHardwareAV = urls.allSatisfy { MediaType.detect(from: $0) == .image || avFastExts.contains($0.pathExtension.lowercased()) }
                let tickSec = isHardwareAV ? 0.08 : 0.25
                let step = max(frameStepSeconds, tickSec * playbackSpeed)
                let (nextSec, offsetB) = await MainActor.run { () -> (Double, Double) in
                    scrubSeconds += step
                    if scrubSeconds >= maxScrubDuration {
                        scrubSeconds = 0.0
                    }
                    return (scrubSeconds, slotBOffsetSeconds)
                }
                let imgs = await extractFastPlaybackFrames(
                    urls: urls,
                    atSeconds: nextSec,
                    perSlotOffsets: [0.0, offsetB, 0.0, 0.0]
                )
                await MainActor.run {
                    syncedFrameImages = imgs
                }
                let sleepNs: UInt64 = isHardwareAV ? 55_000_000 : 140_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    private func stopSyncedPlayback() {
        isPlayingSync = false
        syncPlayTask?.cancel()
        syncPlayTask = nil
    }

    private static func sampleRGBDelta(atNormalized pt: CGPoint, imgA: NSImage, imgB: NSImage) -> String {
        guard let rgbA = sampleRGB(in: imgA, normalizedPoint: pt),
              let rgbB = sampleRGB(in: imgB, normalizedPoint: pt) else {
            return ""
        }
        let dr = abs(rgbA.0 - rgbB.0)
        let dg = abs(rgbA.1 - rgbB.1)
        let db = abs(rgbA.2 - rgbB.2)
        return "吸管 A(\(rgbA.0),\(rgbA.1),\(rgbA.2)) B(\(rgbB.0),\(rgbB.1),\(rgbB.2)) Δ(\(dr),\(dg),\(db))"
    }

    private static func sampleRGB(in image: NSImage, normalizedPoint pt: CGPoint) -> (Int, Int, Int)? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        let x = min(max(0, Int(pt.x * CGFloat(rep.pixelsWide))), max(0, rep.pixelsWide - 1))
        let y = min(max(0, Int(pt.y * CGFloat(rep.pixelsHigh))), max(0, rep.pixelsHigh - 1))
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
        return (
            Int((c.redComponent * 255.0).rounded()),
            Int((c.greenComponent * 255.0).rounded()),
            Int((c.blueComponent * 255.0).rounded())
        )
    }

    private func logColor(_ level: LogEntry.LogLevel) -> Color {
        switch level {
        case .info: return .primary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func formatTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}

struct BeforeAfterSliderView: View {
    let beforeImage: NSImage
    let afterImage: NSImage
    @Binding var split: Double
    @Binding var panOffset: CGSize
    var zoomScale: Double = 1.0
    var verticalSplit: Bool = false
    var flickerShowB: Bool? = nil
    var onSamplePixel: ((CGPoint) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let dividerX = geo.size.width * split
            let dividerY = geo.size.height * split
            ZStack {
                Color.black

                if let showB = flickerShowB {
                    Image(nsImage: showB ? afterImage : beforeImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    Image(nsImage: afterImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()

                    Image(nsImage: beforeImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .mask(
                            Group {
                                if verticalSplit {
                                    VStack(spacing: 0) {
                                        Rectangle().frame(height: max(0, dividerY))
                                        Spacer(minLength: 0)
                                    }
                                } else {
                                    HStack(spacing: 0) {
                                        Rectangle().frame(width: max(0, dividerX))
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        )

                    if verticalSplit {
                        Rectangle()
                            .fill(Color.white)
                            .frame(height: 2)
                            .position(x: geo.size.width / 2, y: dividerY)
                    } else {
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 2)
                            .position(x: dividerX, y: geo.size.height / 2)
                    }

                    Circle()
                        .fill(Color.purple)
                        .frame(width: 30, height: 30)
                        .overlay(
                            Image(systemName: verticalSplit ? "arrow.up.and.down" : "arrow.left.and.right")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                        )
                        .shadow(radius: 4)
                        .position(
                            x: verticalSplit ? geo.size.width / 2 : dividerX,
                            y: verticalSplit ? dividerY : geo.size.height / 2
                        )
                }

                HStack {
                    Text(flickerShowB == true ? "Slot B · AI 強化後 (\(Int(zoomScale))x)" : "Slot A · 原始片源 (\(Int(zoomScale))x)")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.65), in: Capsule())
                    Spacer()
                    if flickerShowB == nil {
                        Text("Slot B · AI 強化後 (\(Int(zoomScale))x)")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.purple.opacity(0.8), in: Capsule())
                    }
                }
                .padding(12)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let loc) = phase {
                    let nx = min(1.0, max(0.0, loc.x / max(1, geo.size.width)))
                    let ny = min(1.0, max(0.0, loc.y / max(1, geo.size.height)))
                    onSamplePixel?(CGPoint(x: nx, y: ny))
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let nx = min(1.0, max(0.0, value.location.x / max(1, geo.size.width)))
                        let ny = min(1.0, max(0.0, value.location.y / max(1, geo.size.height)))
                        onSamplePixel?(CGPoint(x: nx, y: ny))
                        if flickerShowB != nil && zoomScale > 1.01 {
                            panOffset = value.translation
                        } else if verticalSplit {
                            let ratio = value.location.y / max(1, geo.size.height)
                            split = min(0.98, max(0.02, ratio))
                        } else {
                            let ratio = value.location.x / max(1, geo.size.width)
                            split = min(0.98, max(0.02, ratio))
                        }
                    }
            )
        }
    }
}
