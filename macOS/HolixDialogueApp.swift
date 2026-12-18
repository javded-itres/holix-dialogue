import AppKit
import AuthenticationServices
import CryptoKit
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
        _ = LocalAgent.prepare()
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
                Button("Только текст, без голоса") {
                    MacChrome.webView?.evaluateJavaScript("window.holixSetTextOnly&&window.holixSetTextOnly()")
                }
                Button("Показать агента") { CorePanel.shared.show() }
                Button("Боковое меню") {
                    MacChrome.webView?.evaluateJavaScript("window.holixSidebarToggle&&window.holixSidebarToggle()")
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
        }
    }
}

enum MacAccountSignIn {
    static func start(provider: String, gateway: String, profile: String, settings: DialogueSettings, webView: WKWebView?, mode: String = "session", apiKey: String = "") {
        let base = DialogueSettings.normalizedGateway(gateway)
        if provider == "google" {
            google(base: base, profile: profile, settings: settings, webView: webView, mode: mode, apiKey: apiKey)
        } else {
            apple(base: base, profile: profile, settings: settings, webView: webView, mode: mode, apiKey: apiKey)
        }
    }

    private static func apple(base: String, profile: String, settings: DialogueSettings, webView: WKWebView?, mode: String, apiKey: String) {
        let nonce = UUID().uuidString
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = sha256(nonce)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        let delegate = MacAppleDelegate(nonce: nonce, base: base, profile: profile, settings: settings, webView: webView, mode: mode, apiKey: apiKey)
        MacAppleDelegate.keep = delegate
        controller.delegate = delegate
        controller.presentationContextProvider = delegate
        controller.performRequests()
    }

    private static func google(base: String, profile: String, settings: DialogueSettings, webView: WKWebView?, mode: String, apiKey: String) {
        guard let url = URL(string: base + "/v1/auth/providers") else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let client = (try? JSONSerialization.jsonObject(with: data ?? Data()) as? [String: Any])?["google_client_id"] as? String ?? ""
            DispatchQueue.main.async {
                guard !client.isEmpty else {
                    status("Вход через Google не настроен на шлюзе", webView)
                    return
                }
                let nonce = UUID().uuidString
                var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
                parts.queryItems = [
                    URLQueryItem(name: "client_id", value: client),
                    URLQueryItem(name: "redirect_uri", value: "holixdialogue:/oauth"),
                    URLQueryItem(name: "response_type", value: "id_token"),
                    URLQueryItem(name: "scope", value: "openid email profile"),
                    URLQueryItem(name: "nonce", value: sha256(nonce)),
                ]
                guard let authURL = parts.url else { return }
                let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "holixdialogue") { callback, _ in
                    guard let callback, let token = tokenFrom(callback) else {
                        status("Вход через Google отменён", webView)
                        return
                    }
                    exchange(base: base, provider: "google", token: token, nonce: nonce, profile: profile, settings: settings, webView: webView, mode: mode, apiKey: apiKey)
                }
                MacGoogleBox.session = session
                session.presentationContextProvider = MacGoogleBox.shared
                session.prefersEphemeralWebBrowserSession = true
                session.start()
            }
        }.resume()
    }

    fileprivate static func exchange(base: String, provider: String, token: String, nonce: String, profile: String, settings: DialogueSettings, webView: WKWebView?, mode: String = "session", apiKey: String = "") {
        let linking = mode == "link"
        guard let url = URL(string: base + (linking ? "/v1/auth/link" : "/v1/auth/session")) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if linking { request.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }
        let body: [String: String] = ["provider": provider, "id_token": token, "nonce": nonce, "profile": profile]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let payload = (try? JSONSerialization.jsonObject(with: data ?? Data()) as? [String: Any]) ?? [:]
            DispatchQueue.main.async {
                if linking {
                    guard statusCode == 200 else {
                        status((payload["detail"] as? String) ?? "Не удалось привязать", webView)
                        return
                    }
                    status(provider == "google" ? "Google привязан к профилю" : "Apple привязан к профилю", webView)
                    return
                }
                guard statusCode == 200, let key = payload["api_key"] as? String, !key.isEmpty else {
                    status((payload["detail"] as? String) ?? "Не удалось создать ключ", webView)
                    return
                }
                let name = (payload["profile"] as? String) ?? profile
                settings.applyLink(gateway: base, profile: name, apiKey: key)
                let encoded = (try? JSONSerialization.data(withJSONObject: ["api_key": key, "profile": name]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                webView?.evaluateJavaScript("window.holixAccount&&window.holixAccount(\(encoded))", completionHandler: nil)
            }
        }.resume()
    }

    fileprivate static func fail(_ text: String, _ webView: WKWebView?) {
        status(text, webView)
    }

    private static func status(_ text: String, _ webView: WKWebView?) {
        let json = (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        webView?.evaluateJavaScript("window.setStatus&&window.setStatus(\(json))", completionHandler: nil)
    }

    private static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func tokenFrom(_ url: URL) -> String? {
        if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "id_token" })?.value {
            return query
        }
        guard let fragment = url.fragment else { return nil }
        return URLComponents(string: "https://local/?" + fragment)?.queryItems?.first(where: { $0.name == "id_token" })?.value
    }
}

private final class MacAppleDelegate: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    static var keep: MacAppleDelegate?
    let nonce: String
    let base: String
    let profile: String
    let settings: DialogueSettings
    let mode: String
    let apiKey: String
    weak var webView: WKWebView?

    init(nonce: String, base: String, profile: String, settings: DialogueSettings, webView: WKWebView?, mode: String = "session", apiKey: String = "") {
        self.nonce = nonce
        self.base = base
        self.profile = profile
        self.settings = settings
        self.webView = webView
        self.mode = mode
        self.apiKey = apiKey
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        webView?.window ?? NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        MacAppleDelegate.keep = nil
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8) else { return }
        MacAccountSignIn.exchange(base: base, provider: "apple", token: token, nonce: nonce, profile: profile, settings: settings, webView: webView, mode: mode, apiKey: apiKey)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        MacAppleDelegate.keep = nil
        let code = (error as NSError).code
        let text = code == ASAuthorizationError.canceled.rawValue
            ? "Вход через Apple отменён"
            : "Вход через Apple на этой установке недоступен. Личная команда разработчика не включает этот вход. Сохранённый ключ профиля можно использовать сразу: нажмите «Открыть диалог»."
        MacAccountSignIn.fail(text, webView)
    }
}

private final class MacGoogleBox: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = MacGoogleBox()
    static var session: ASWebAuthenticationSession?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }
}
