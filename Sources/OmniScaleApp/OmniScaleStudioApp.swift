import SwiftUI
import AppKit

@main
struct OmniScaleStudioApp: App {
    @StateObject private var appState = AppState()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("OmniScale Studio — Apple Silicon AI 影音超分與補幀工作站") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 1080, minHeight: 700)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("關於 OmniScale Studio") {
                    showAboutPanel()
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("加入媒體檔案...") {
                    appState.openFilePicker()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button("匯入本地模型 / .pth 權重...") {
                    appState.importCustomModelPicker()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }
    }

    private func showAboutPanel() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 4

        let notice = NSMutableAttributedString(
            string: "OmniScale Studio · macOS ARM 原生 AI 影音超分與補幀工作站\n\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]
        )
        notice.append(NSAttributedString(
            string: "溫馨提示：本軟件於 GitHub 永久免費開源，若閣下付費購得請即刻退貨並舉報賣家",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor.systemOrange,
                .paragraphStyle: paragraph
            ]
        ))

        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .credits: notice
        ])
    }
}
