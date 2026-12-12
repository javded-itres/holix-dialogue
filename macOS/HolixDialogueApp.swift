import SwiftUI
import WebKit

@MainActor
enum MacChrome {
    static weak var webView: WKWebView?

    static func showSettings() {
        webView?.evaluateJavaScript("document.getElementById('settings')?.click()")
    }

    static func syncCore() {
        let flag = CorePanel.shared.isShown ? "true" : "false"
        webView?.evaluateJavaScript(
            "window.holixCoreVisible&&window.holixCoreVisible(\(flag))",
            completionHandler: nil
        )
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        CorePanel.shared.restore()
    }
}

@main
struct HolixDialogueMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(minWidth: 880, minHeight: 640)
        }
        .defaultSize(width: 1100, height: 740)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Настройки…") { MacChrome.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
                Button("Показать ядро") { CorePanel.shared.show() }
                Button("Боковое меню") {
                    MacChrome.webView?.evaluateJavaScript("window.holixSidebarToggle&&window.holixSidebarToggle()")
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
        }
    }
}
