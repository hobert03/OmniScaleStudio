import SwiftUI
import OmniScaleCore

struct EngineHubView: View {
    @EnvironmentObject var appState: AppState
    @State private var filterMode: EngineFilter = .all

    enum EngineFilter: String, CaseIterable, Identifiable {
        case all = "全部引擎"
        case installed = "已就緒"
        case missing = "待下載"
        case videoVisual = "超分 / 人臉 / 補幀"
        case audioHDR = "音訊 / HDR / 封裝"

        var id: String { rawValue }
    }

    private var filteredStatuses: [EngineInstallStatus] {
        appState.engineStatuses.filter { st in
            switch filterMode {
            case .all: return true
            case .installed: return st.isInstalled
            case .missing: return !st.isInstalled
            case .videoVisual:
                return [.realcugan, .snowLeopardVision, .recaVSR, .relayVSR, .ltx, .flashVSR, .seedvr2, .svfr, .codeFormer, .nvidiaVFX, .waifu2x, .realesrgan, .rife].contains(st.kind)
            case .audioHDR:
                return [.surroundUpmixer, .audioSR, .fxSound, .doviTool].contains(st.kind)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("macOS ARM 引擎與模型管理中心")
                            .font(.title2.bold())
                        Text("原生透過 MoltenVK → Apple Metal 驅動 ncnn-vulkan，並支援 RelayVSR / LTX / LoRA / SeedVR2 / ReCaVSR / FlashVSR+ / SVFR / CodeFormer (Apple MPS) 與 B站 .pth")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button(action: { appState.refreshEnvironment() }) {
                        Label("重新掃描", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)

                    Button(action: { appState.installAllEngines() }) {
                        Label("一鍵安裝全部官方引擎", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(appState.isInstallingEngines || appState.engineStatuses.filter { !$0.kind.isLocalPortedEngine }.allSatisfy(\.isInstalled))
                }

                if appState.isInstallingEngines || !appState.engineInstallMessage.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            if appState.isInstallingEngines {
                                ProgressView().controlSize(.small)
                            }
                            Text(appState.engineInstallMessage)
                                .font(.callout)
                        }
                        if appState.isInstallingEngines {
                            ProgressView(value: appState.engineInstallProgress)
                                .tint(.purple)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }

                // FFmpeg Row
                HStack(spacing: 14) {
                    Image(systemName: appState.ffmpegReady ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(appState.ffmpegReady ? .green : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FFmpeg / FFprobe (Apple VideoToolbox 硬體編解碼核心)")
                            .font(.headline)
                        Text(appState.ffmpegReady
                             ? "已偵測：\(FFprobeService.locateBinary("ffmpeg")?.path ?? "")"
                             : "未找到 FFmpeg，請在終端機執行：brew install ffmpeg")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(appState.ffmpegReady ? "就緒" : "未安裝")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background((appState.ffmpegReady ? Color.green : Color.red).opacity(0.18), in: Capsule())
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

                // Optional Visual Compare, Deep Metadata & MKVToolNix CLI Tools
                let vcPath = VisualCompareStreamEyeEngine.locateVideoCompareBinary()?.path
                let miPath = VisualCompareStreamEyeEngine.locateMediaInfoBinary()?.path
                let mkvPath = MKVToolNixMuxer.locateMKVMerge()?.path
                let allCLIsReady = (vcPath != nil && miPath != nil && mkvPath != nil)
                HStack(spacing: 14) {
                    Image(systemName: allCLIsReady ? "checkmark.circle.fill" : "wrench.and.screwdriver.fill")
                        .font(.title2)
                        .foregroundStyle(allCLIsReady ? Color.green : Color.cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("選配專業封裝與質檢 CLI（MKVToolNix / video-compare / MediaInfo）")
                            .font(.headline)
                        Text("mkvmerge：\(mkvPath ?? "未安裝（自動回退 FFmpeg）")  |  video-compare：\(vcPath ?? "未安裝")  |  mediainfo：\(miPath ?? "未安裝")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !allCLIsReady {
                        Button("複製 Homebrew 安裝指令") {
                            let cmd = "brew install mkvtoolnix video-compare media-info"
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                            appState.postNotice(
                                title: "已複製選配工具安裝指令",
                                detail: "請在終端機貼上執行：`\(cmd)`，完成後點擊「重新掃描」即可生效。"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Text("已全數就緒")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.18), in: Capsule())
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

                // AI Engines Filter Bar + List
                let readyCount = appState.engineStatuses.filter(\.isInstalled).count
                HStack {
                    Text("整合 AI 引擎與工具（已就緒 \(readyCount) / \(appState.engineStatuses.count)）")
                        .font(.headline)
                    Spacer()
                    Picker("篩選", selection: $filterMode) {
                        ForEach(EngineFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 460)
                }

                VStack(spacing: 10) {
                    ForEach(filteredStatuses) { st in
                        HStack(spacing: 14) {
                            Image(systemName: st.isInstalled ? "checkmark.seal.fill" : "arrow.down.circle")
                                .font(.title2)
                                .foregroundStyle(st.isInstalled ? .green : .orange)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(st.kind.displayName)
                                    .font(.headline)
                                if st.isInstalled {
                                    Text("可用模型：\(st.availableModels.isEmpty ? "預設內建" : st.availableModels.joined(separator: " · "))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                } else if st.kind.isLocalPortedEngine {
                                    Text("無官方 macOS 版本（由 Windows 端移植）— 請點擊右側按鈕匯入本地移植版 .zip 或資料夾")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("點擊右側按鈕自動從 GitHub Official Release 下載 macOS 版本並移除隔離屬性")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            if st.kind == .surroundUpmixer {
                                if st.isInstalled {
                                    Button("開啟進階混音台") {
                                        appState.launchSurroundWebMixer()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.teal)

                                    Button("修復簽署") {
                                        appState.repairSurroundPermissions()
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(appState.isInstallingEngines)
                                }

                                Button(st.isInstalled ? "替換本地移植包" : "匯入本地移植包") {
                                    appState.importSurroundPortPicker()
                                }
                                .buttonStyle(.bordered)
                                .disabled(appState.isInstallingEngines)
                            } else {
                                Button(st.isInstalled ? "重新安裝" : "立即下載") {
                                    appState.installSingleEngine(st.kind)
                                }
                                .buttonStyle(.bordered)
                                .disabled(appState.isInstallingEngines)
                            }
                        }
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                // Custom / Bilibili 139 Cloud Drive Model Importer
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("自訂模型與 LoRA 權重匯入 (LTX / RelayVSR / LoRA .safetensors · SeedVR2 .gguf · B站 .pth)", systemImage: "tray.and.arrow.down.fill")
                                .font(.headline)
                            Text("支援從本機匯入 LoRA / IC-LoRA (.safetensors)、RelayVSR (wan/flash)、LTX 空間超分器、SeedVR2 3B/7B 與 B站網盤 .pth")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(action: { appState.importLoRAPickerAndAttach() }) {
                            Label("匯入 LoRA (\(appState.localLoRAs.count))", systemImage: "puzzlepiece.extension.fill")
                        }
                        .buttonStyle(.bordered)
                        Button(action: { appState.importCustomModelPicker() }) {
                            Label("匯入權重 / 模型", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    }

                    if appState.customModels.isEmpty {
                        Text("尚未匯入自訂模型 · 存放目錄：\(EngineManager.shared.customModelsDirectory.path)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appState.customModels, id: \.path) { modelURL in
                            HStack {
                                Image(systemName: "doc.zipper")
                                    .foregroundStyle(.cyan)
                                Text(modelURL.lastPathComponent)
                                    .font(.callout)
                                Spacer()
                                Button("打開位置") {
                                    appState.revealInFinder(modelURL)
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(22)
        }
    }
}
