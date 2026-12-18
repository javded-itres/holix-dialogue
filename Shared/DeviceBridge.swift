import AVFoundation
import Contacts
import LocalAuthentication
import ContactsUI
import CoreLocation
import Foundation
import UserNotifications
import WebKit
#if os(iOS)
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
#else
import AppKit
import UniformTypeIdentifiers
#endif

final class DeviceBridge: NSObject, WKScriptMessageHandler, CLLocationManagerDelegate, CNContactPickerDelegate, AVAudioPlayerDelegate {
    weak var webView: WKWebView?
    var settings: DialogueSettings?
    var scheme: HolixSchemeHandler?
    private var active = ""
    private var pickId = ""
    private var pickKind = "folder"
    private let location = CLLocationManager()
    #if os(macOS)
    private var camera: MacCamera?
    #endif

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let id = body["id"] as? String ?? ""
        let action = body["action"] as? String ?? ""
        if action == "auth" {
            let provider = body["provider"] as? String ?? "apple"
            let profile = body["profile"] as? String ?? ""
            let mode = body["mode"] as? String ?? "session"
            let apiKey = body["apiKey"] as? String ?? ""
            DispatchQueue.main.async { [weak self] in
                guard let bridge = self, let settings = bridge.settings else { return }
                #if os(iOS)
                AccountSignIn.start(
                    provider: provider,
                    gateway: settings.gateway,
                    profile: profile,
                    settings: settings,
                    webView: bridge.webView,
                    mode: mode,
                    apiKey: apiKey
                )
                #else
                MacAccountSignIn.start(
                    provider: provider,
                    gateway: settings.gateway,
                    profile: profile,
                    settings: settings,
                    webView: bridge.webView,
                    mode: mode,
                    apiKey: apiKey
                )
                #endif
            }
            return
        }
        if action == "faceid" {
            let context = LAContext()
            context.localizedCancelTitle = "Отмена"
            var error: NSError?
            let policy = LAPolicy.deviceOwnerAuthenticationWithBiometrics
            guard context.canEvaluatePolicy(policy, error: &error) else {
                finish(id: id, ok: false, text: "Face ID недоступен.")
                return
            }
            context.evaluatePolicy(policy, localizedReason: "Открыть Holix") { ok, _ in
                DispatchQueue.main.async { [weak self] in
                    self?.finish(id: id, ok: ok, text: ok ? "Открыто" : "Отменено")
                }
            }
            return
        }
        if action == "gatewaycheck" {
            #if os(macOS)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let text = LocalAgent.probe()
                let ok = text.contains("\"ok\":true")
                DispatchQueue.main.async { self?.finish(id: id, ok: ok, text: text) }
            }
            #else
            finish(id: id, ok: false, text: "Проверка шлюза доступна на Mac.")
            #endif
            return
        }
        if action == "gatewaystart" {
            #if os(macOS)
            let error = LocalAgent.prepare(force: true)
            finish(id: id, ok: error.isEmpty, text: error.isEmpty ? "Шлюз запущен" : error)
            #else
            finish(id: id, ok: false, text: "Запуск шлюза доступен на Mac.")
            #endif
            return
        }
        if action == "gatewayautostart" {
            #if os(macOS)
            let enabled = (body["enabled"] as? Bool) ?? ((body["enabled"] as? String) == "true")
            LocalAgent.setAutoStart(enabled)
            finish(id: id, ok: true, text: enabled ? "Автозапуск включён" : "Автозапуск выключен")
            #else
            finish(id: id, ok: false, text: "Настройка доступна на Mac.")
            #endif
            return
        }
        if action == "agentsave" {
            #if os(macOS)
            var config = LocalAgent.load()
            if let hub = body["hub"] as? String, !hub.isEmpty { config.hub = hub }
            if let speech = body["speechHub"] as? String, !speech.isEmpty { config.speechHub = speech }
            if let key = body["hubKey"] as? String { config.hubKey = key }
            if let model = body["model"] as? String { config.model = model }
            if let provider = body["provider"] as? String, !provider.isEmpty { config.provider = provider }
            if let keyEnv = body["keyEnv"] as? String { config.keyEnv = keyEnv }
            if let preset = body["preset"] as? String, !preset.isEmpty { config.preset = preset }
            if let tts = body["ttsModel"] as? String, !tts.isEmpty { config.ttsModel = tts }
            if let voice = body["ttsVoice"] as? String, !voice.isEmpty { config.ttsVoice = voice }
            if let stt = body["sttModel"] as? String, !stt.isEmpty { config.sttModel = stt }
            if let image = body["imageModel"] as? String { config.imageModel = image }
            if let video = body["videoModel"] as? String { config.videoModel = video }
            if let mcp = body["mcp"] as? String { config.mcp = mcp }
            let error = LocalAgent.prepare(config, force: true)
            if error.isEmpty {
                settings?.applyLink(gateway: LocalAgent.gateway, profile: LocalAgent.profile, apiKey: "")
                finish(id: id, ok: true, text: LocalAgent.gateway)
            } else {
                finish(id: id, ok: false, text: error)
            }
            #else
            finish(id: id, ok: false, text: "Локальный агент только на Mac и Windows.")
            #endif
            return
        }
        if action == "communal" {
            #if os(macOS)
            let hub = body["hub"] as? String ?? ""
            let path = body["path"] as? String ?? ""
            let email = body["email"] as? String ?? ""
            let code = body["code"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = LocalAgent.communal(base: hub, path: path, email: email, code: code)
                DispatchQueue.main.async { self?.finish(id: id, ok: result.0, text: result.1) }
            }
            #else
            finish(id: id, ok: false, text: "Регистрация в хабе доступна на Mac и Windows.")
            #endif
            return
        }
        if action == "transcribe" {
            #if os(macOS)
            let audio = body["audio"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let wav = Data(base64Encoded: audio) ?? Data()
                let result = wav.isEmpty
                    ? (false, "{\"ok\":false,\"error\":\"Пустая запись\"}")
                    : LocalAgent.transcribe(wav: wav)
                DispatchQueue.main.async { self?.finish(id: id, ok: result.0, text: result.1) }
            }
            #else
            finish(id: id, ok: false, text: "{\"ok\":false,\"error\":\"Распознавание с компьютера доступно на Mac.\"}")
            #endif
            return
        }
        if action == "models" {
            #if os(macOS)
            let hub = body["hub"] as? String ?? ""
            let key = body["key"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let text = LocalAgent.listModels(base: hub, key: key)
                let ok = text.contains("\"ok\":true") || text.contains("\"ok\": true")
                DispatchQueue.main.async { self?.finish(id: id, ok: ok, text: text) }
            }
            #else
            finish(id: id, ok: false, text: "Список моделей доступен на Mac и Windows.")
            #endif
            return
        }
        if action == "hub" {
            #if os(macOS)
            let op = body["op"] as? String ?? "search"
            let source = body["source"] as? String ?? "clawhub"
            let query = body["query"] as? String ?? ""
            let spec = body["spec"] as? String ?? ""
            let entry = body["entry"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = LocalAgent.hub(op: op, source: source, query: query, spec: spec, entry: entry)
                DispatchQueue.main.async {
                    self?.finish(id: id, ok: result.0, text: result.1)
                }
            }
            #else
            finish(id: id, ok: false, text: "Каталог доступен на Mac и Windows.")
            #endif
            return
        }
        if action == "agentinfo" {
            #if os(macOS)
            let config = LocalAgent.load()
            let payload: [String: String] = [
                "hub": config.hub,
                "speechHub": config.speechHub,
                "hubKey": config.hubKey,
                "model": config.model,
                "provider": config.provider,
                "keyEnv": config.keyEnv,
                "preset": config.preset,
                "ttsModel": config.ttsModel,
                "ttsVoice": config.ttsVoice,
                "sttModel": config.sttModel,
                "imageModel": config.imageModel,
                "videoModel": config.videoModel,
                "mcp": config.mcp,
            ]
            let data = (try? JSONSerialization.data(withJSONObject: payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            finish(id: id, ok: true, text: data)
            #else
            finish(id: id, ok: false, text: "")
            #endif
            return
        }
        if action == "theme" {
            let light = (body["mode"] as? String) == "light"
            DispatchQueue.main.async { [weak self] in
                #if os(iOS)
                let color = light
                    ? UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1)
                    : UIColor(red: 0.02, green: 0.06, blue: 0.09, alpha: 1)
                self?.webView?.backgroundColor = color
                self?.webView?.overrideUserInterfaceStyle = light ? .light : .dark
                self?.webView?.window?.overrideUserInterfaceStyle = light ? .light : .dark
                #else
                NSApp.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                #endif
            }
            return
        }
        if action == "checkkey" {
            let gateway = (body["gateway"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? settings?.gateway ?? ""
            let profile = (body["profile"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? settings?.profile ?? ""
            let apiKey = body["apiKey"] as? String ?? ""
            let base = DialogueSettings.normalizedGateway(gateway)
            let name = DialogueSettings.normalizedProfile(profile)
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
            guard let url = URL(string: base + "/v1/voice/settings?profile=" + encoded) else {
                finish(id: id, ok: false, text: "gateway")
                return
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            if !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
            }
            URLSession.shared.dataTask(with: request) { _, response, _ in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                DispatchQueue.main.async { [weak self] in
                    if code == 200 {
                        self?.finish(id: id, ok: true, text: "ok")
                    } else if code == 401 || code == 403 {
                        self?.finish(id: id, ok: false, text: "rejected")
                    } else {
                        self?.finish(id: id, ok: false, text: "gateway")
                    }
                }
            }.resume()
            return
        }
        if action == "clearcache" {
            URLCache.shared.removeAllCachedResponses()
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            if let caches, let items = try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) {
                for item in items { try? FileManager.default.removeItem(at: item) }
            }
            let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
            WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: Date(timeIntervalSince1970: 0)) {
                DispatchQueue.main.async { [weak self] in
                    self?.finish(id: id, ok: true, text: "Кэш очищен")
                }
            }
            return
        }
        if action == "logout" {
            settings?.apiKey = ""
            settings?.save()
            return
        }
        if action == "link" {
            let gateway = body["gateway"] as? String ?? ""
            let profile = body["profile"] as? String ?? ""
            let apiKey = body["apiKey"] as? String ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.settings?.applyLink(gateway: gateway, profile: profile, apiKey: apiKey)
            }
            return
        }
        #if os(macOS)
        if action == "core" {
            let visible = body["visible"] as? Bool ?? true
            DispatchQueue.main.async {
                if visible { CorePanel.shared.show() } else { CorePanel.shared.hide() }
            }
            return
        }
        if action == "voice" {
            let speaking = body["speaking"] as? Bool ?? false
            let scale = (body["scale"] as? NSNumber)?.doubleValue ?? 0.9
            let bright = (body["bright"] as? NSNumber)?.doubleValue ?? 1
            MainActor.assumeIsolated {
                CorePanel.shared.setFrame(speaking: speaking, scale: scale, bright: bright)
            }
            return
        }
        #endif
        if action == "proxy" {
            forwardProxy(body)
            return
        }
        #if os(iOS)
        if action == "speak" {
            let wav = body["wav"] as? String ?? ""
            DispatchQueue.main.async { [weak self] in
                guard let bridge = self else { return }
                VoiceDuplex.shared.bind(bridge.webView)
                VoiceDuplex.shared.speak(wav)
            }
            return
        }
        if action == "silence" {
            DispatchQueue.main.async { VoiceDuplex.shared.stopSpeaking() }
            return
        }
        if action == "mic" {
            let on = body["on"] as? Bool ?? true
            DispatchQueue.main.async { [weak self] in
                guard let bridge = self else { return }
                VoiceDuplex.shared.bind(bridge.webView)
                if on { VoiceDuplex.shared.start() } else { VoiceDuplex.shared.stop() }
            }
            return
        }
        if action == "micdata" {
            let data = VoiceDuplex.shared.takePending()
            finish(id: id, ok: true, text: data.base64EncodedString())
            return
        }
        #endif
        if action == "save" {
            saveGenerated(
                token: body["token"] as? String ?? "",
                name: body["name"] as? String ?? "",
                mime: body["mime"] as? String ?? "",
                folder: body["folder"] as? String ?? "",
                gallery: body["gallery"] as? String ?? "",
                id: id
            )
            return
        }
        if action == "pickfolder" {
            pickFolder(id: id)
            return
        }
        if action == "pickfiles" {
            pickFiles(id: id, source: body["source"] as? String ?? "files")
            return
        }
        if action == "files" {
            files(op: body["op"] as? String ?? "roots", path: body["path"] as? String ?? "", text: body["text"] as? String ?? "", id: id)
            return
        }
        if !active.isEmpty {
            finish(id: id, ok: false, text: "Подождите, устройство занято.")
            return
        }
        active = id
        switch action {
        case "call":
            openPhone("tel:", number: body["number"] as? String ?? "", id: id, empty: "Назовите номер.")
        case "sms":
            openMessage(number: body["number"] as? String ?? "", text: body["text"] as? String ?? "", id: id)
        case "camera":
            takePhoto(id: id)
        case "photo":
            pickPhoto(id: id)
        case "contacts":
            pickContact(id: id)
        case "notify":
            notify(text: body["text"] as? String ?? "", id: id)
        case "location":
            locate(id: id)
        case "share":
            share(text: body["text"] as? String ?? "", id: id)
        case "open":
            openLink(body["url"] as? String ?? "", id: id)
        default:
            finish(id: id, ok: false, text: "Неизвестное действие.")
        }
    }

    /// Page fetch() on holix:// loses PUT/POST bodies inside WKURLSchemeHandler.
    /// The page posts the body here and waits for __holixProxyDone.
    private func forwardProxy(_ body: [String: Any]) {
        let id = body["id"] as? String ?? ""
        let path = body["path"] as? String ?? ""
        let method = (body["method"] as? String ?? "POST").uppercased()
        let raw = body["body"] as? String ?? ""
        let apiKey = body["apiKey"] as? String ?? ""
        let contentType = body["contentType"] as? String ?? "application/json"
        let bytes = raw.data(using: .utf8)
        Task { [weak self] in
            guard let bridge = self, let scheme = bridge.scheme else {
                self?.finishProxy(id: id, status: 502, body: Data("{\"detail\":\"gateway\"}".utf8), type: "application/json")
                return
            }
            let (status, data, type) = await scheme.forward(
                method: method,
                path: path,
                body: bytes,
                contentType: contentType,
                apiKey: apiKey
            )
            bridge.finishProxy(id: id, status: status, body: data, type: type)
        }
    }

    private func finishProxy(id: String, status: Int, body: Data, type: String) {
        let text = String(data: body, encoding: .utf8) ?? ""
        let payload: [String: Any] = ["id": id, "status": status, "body": text, "type": type]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        let script = "window.__holixProxyDone&&window.__holixProxyDone(\(json))"
        DispatchQueue.main.async { [weak webView] in
            webView?.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    private func finish(id: String, ok: Bool, text: String, image: String? = nil) {
        if active == id { active = "" }
        var result: [String: Any] = ["ok": ok, "text": text]
        if let image { result["image"] = image }
        guard let data = try? JSONSerialization.data(withJSONObject: result),
              let json = String(data: data, encoding: .utf8),
              let idData = try? JSONEncoder().encode(id),
              let idJSON = String(data: idData, encoding: .utf8) else { return }
        let script = "window.holixDeviceResult(\(idJSON), \(json))"
        DispatchQueue.main.async { [weak webView] in
            webView?.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    private func digits(_ raw: String) -> String {
        raw.filter { "+0123456789".contains($0) }
    }

    private func openPhone(_ scheme: String, number: String, id: String, empty: String) {
        let phone = digits(number)
        guard !phone.isEmpty, let url = URL(string: scheme + phone) else {
            finish(id: id, ok: false, text: empty)
            return
        }
        open(url, id: id, done: "Открыл набор \(phone).")
    }

    private func openMessage(number: String, text: String, id: String) {
        let phone = digits(number)
        guard !phone.isEmpty else {
            finish(id: id, ok: false, text: "Назовите номер.")
            return
        }
        let body = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "sms:\(phone)&body=\(body)") else {
            finish(id: id, ok: false, text: "Сообщение не собралось.")
            return
        }
        open(url, id: id, done: "Открыл сообщение для \(phone).")
    }

    private func openLink(_ raw: String, id: String) {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            finish(id: id, ok: false, text: "Нужна ссылка http или https.")
            return
        }
        open(url, id: id, done: "Открыл ссылку.")
    }

    private func open(_ url: URL, id: String, done: String) {
        #if os(iOS)
        UIApplication.shared.open(url) { accepted in
            self.finish(id: id, ok: accepted, text: accepted ? done : "Система не открыла действие.")
        }
        #else
        let accepted = NSWorkspace.shared.open(url)
        finish(id: id, ok: accepted, text: accepted ? done : "Система не открыла действие.")
        #endif
    }

    private func notify(text: String, id: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            finish(id: id, ok: false, text: "Нет текста уведомления.")
            return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                self.finish(id: id, ok: false, text: "Уведомления не разрешены.")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Holix"
            content.body = body
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request) { error in
                self.finish(id: id, ok: error == nil, text: error == nil ? "Уведомление показано." : "Уведомление не отправилось.")
            }
        }
    }

    private func locate(id: String) {
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyHundredMeters
        #if os(iOS)
        location.requestWhenInUseAuthorization()
        #else
        location.requestAlwaysAuthorization()
        #endif
        location.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let place = locations.last else { return }
        let text = String(format: "Широта %.5f, долгота %.5f", place.coordinate.latitude, place.coordinate.longitude)
        finish(id: active, ok: true, text: text)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(id: active, ok: false, text: "Место недоступно.")
    }

    private func share(text: String, id: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            finish(id: id, ok: false, text: "Нечего отправить.")
            return
        }
        #if os(iOS)
        let controller = UIActivityViewController(activityItems: [value], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            self.finish(id: id, ok: completed, text: completed ? "Отправлено." : "Отправка отменена.")
        }
        present(controller)
        #else
        guard let view = webView else {
            finish(id: id, ok: false, text: "Окно приложения не найдено.")
            return
        }
        let picker = NSSharingServicePicker(items: [value])
        picker.show(relativeTo: .zero, of: view, preferredEdge: .minY)
        finish(id: id, ok: true, text: "Открыл меню отправки.")
        #endif
    }

    private func pickContact(id: String) {
        #if os(iOS)
        let picker = CNContactPickerViewController()
        picker.delegate = self
        present(picker)
        #else
        let picker = CNContactPicker()
        picker.delegate = self
        if let view = webView {
            picker.showRelative(to: .zero, of: view, preferredEdge: .minY)
        } else {
            finish(id: id, ok: false, text: "Окно приложения не найдено.")
        }
        #endif
    }

    #if os(iOS)
    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        describe(contact)
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        finish(id: active, ok: false, text: "Контакт не выбран.")
    }
    #else
    func contactPicker(_ picker: CNContactPicker, didSelect contact: CNContact) {
        describe(contact)
    }

    func contactPickerDidCancel(_ picker: CNContactPicker) {
        finish(id: active, ok: false, text: "Контакт не выбран.")
    }
    #endif

    private func describe(_ contact: CNContact) {
        let name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
        let phone = contact.phoneNumbers.first?.value.stringValue ?? ""
        let text = [name, phone].filter { !$0.isEmpty }.joined(separator: ", ")
        finish(id: active, ok: !text.isEmpty, text: text.isEmpty ? "В контакте нет имени и телефона." : text)
    }

    private func takePhoto(id: String) {
        #if os(iOS)
        pickKind = "shot"
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            finish(id: id, ok: false, text: "Камера недоступна.")
            return
        }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard granted else {
                    self.finish(id: id, ok: false, text: "Нет доступа к камере.")
                    return
                }
                let picker = UIImagePickerController()
                picker.sourceType = .camera
                picker.cameraCaptureMode = .photo
                picker.delegate = self
                self.present(picker)
            }
        }
        #else
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard granted else {
                    self.finish(id: id, ok: false, text: "Нет доступа к камере.")
                    return
                }
                let shot = MacCamera()
                self.camera = shot
                shot.shoot { image in
                    self.camera = nil
                    guard let image, let encoded = Self.jpeg(image) else {
                        self.finish(id: id, ok: false, text: "Кадр не получился.")
                        return
                    }
                    self.finish(id: id, ok: true, text: "Снимок сделан.", image: encoded)
                }
            }
        }
        #endif
    }

    private func pickPhoto(id: String) {
        #if os(iOS)
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker)
        #else
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url, let image = NSImage(contentsOf: url), let encoded = Self.jpeg(image) else {
                self.finish(id: id, ok: false, text: "Фото не выбрано.")
                return
            }
            self.finish(id: id, ok: true, text: "Фото выбрано.", image: encoded)
        }
        #endif
    }

    #if os(iOS)
    private func present(_ controller: UIViewController) {
        guard let host = webView?.window?.rootViewController else {
            finish(id: active, ok: false, text: "Окно приложения не найдено.")
            return
        }
        var top = host
        while let presented = top.presentedViewController { top = presented }
        top.present(controller, animated: true)
    }
    #endif
}

#if os(iOS)
extension DeviceBridge: UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let image = info[.originalImage] as? UIImage, let data = Self.jpegData(image) else {
            finish(id: pickKind == "camera" ? pickId : active, ok: false, text: "Кадр не получился.")
            return
        }
        if pickKind == "camera" {
            let id = pickId
            Task { [weak self] in
                guard let self else { return }
                if let path = await self.upload(data: data, name: "photo.jpg") {
                    self.finish(id: id, ok: true, text: Self.pickedLine(name: "photo.jpg", path: path, data: data))
                } else {
                    self.finish(id: id, ok: false, text: "Файлы не отправлены.")
                }
            }
            return
        }
        finish(id: active, ok: true, text: "Снимок сделан.", image: "data:image/jpeg;base64," + data.base64EncodedString())
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        finish(id: active, ok: false, text: "Съёмка отменена.")
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        if pickKind == "gallery" {
            let id = pickId
            Task { [weak self] in await self?.uploadGallery(results, id: id) }
            return
        }
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else {
            finish(id: active, ok: false, text: "Фото не выбрано.")
            return
        }
        let id = active
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            guard let image = object as? UIImage, let encoded = Self.jpeg(image) else {
                self.finish(id: id, ok: false, text: "Фото не прочиталось.")
                return
            }
            self.finish(id: id, ok: true, text: "Фото выбрано.", image: encoded)
        }
    }

    static func pickedLine(name: String, path: String, data: Data) -> String {
        guard let image = UIImage(data: data),
              let small = jpegData(image, maxSide: 480, quality: 0.5),
              small.count < 120_000 else { return name + "\t" + path }
        return name + "\t" + path + "\tdata:image/jpeg;base64," + small.base64EncodedString()
    }

    static func jpegData(_ image: UIImage, maxSide: CGFloat = 1280, quality: CGFloat = 0.72) -> Data? {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let scaled = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        return scaled.jpegData(compressionQuality: quality)
    }

    static func jpeg(_ image: UIImage) -> String? {
        guard let data = jpegData(image) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }

    private func uploadGallery(_ results: [PHPickerResult], id: String) async {
        if results.isEmpty {
            finish(id: id, ok: false, text: "Фото не выбрано.")
            return
        }
        var lines: [String] = []
        for (index, result) in results.enumerated() {
            let provider = result.itemProvider
            let fallback = provider.suggestedName?.isEmpty == false ? provider.suggestedName! : "photo-\(index + 1)"
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                guard let data = await loadGalleryImage(provider),
                      let path = await upload(data: data, name: "\(fallback).jpg") else { continue }
                let named = "\(fallback).jpg"
                lines.append(Self.pickedLine(name: named, path: path, data: data))
            } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                guard let file = await loadGalleryFile(provider, type: UTType.movie.identifier),
                      let data = try? Data(contentsOf: file), !data.isEmpty, data.count <= 12_000_000 else { continue }
                let name = file.lastPathComponent.isEmpty ? "\(fallback).mp4" : file.lastPathComponent
                guard let path = await upload(data: data, name: name) else { continue }
                lines.append("\(name)\t\(path)")
            }
        }
        finish(id: id, ok: !lines.isEmpty, text: lines.isEmpty ? "Файлы не отправлены." : lines.joined(separator: "\n"))
    }

    private func loadGalleryImage(_ provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let image = object as? UIImage else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.jpegData(image))
            }
        }
    }

    private func loadGalleryFile(_ provider: NSItemProvider, type: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
                try? FileManager.default.copyItem(at: url, to: copy)
                continuation.resume(returning: copy)
            }
        }
    }
}
#else
extension DeviceBridge {
    static func jpeg(_ image: NSImage) -> String? {
        let maxSide: CGFloat = 1280
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = NSSize(width: size.width * scale, height: size.height * scale)
        let scaled = NSImage(size: target)
        scaled.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target), from: NSRect(origin: .zero, size: size), operation: .copy, fraction: 1)
        scaled.unlockFocus()
        guard let tiff = scaled.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }
}

final class MacCamera: NSObject, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var done: ((NSImage?) -> Void)?

    func shoot(completion: @escaping (NSImage?) -> Void) {
        done = completion
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else {
            completion(nil)
            return
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        session.stopRunning()
        guard let data = photo.fileDataRepresentation(), let image = NSImage(data: data) else {
            done?(nil)
            return
        }
        done?(image)
        done = nil
    }
}
#endif

#if os(iOS)
extension DeviceBridge: UIDocumentPickerDelegate {}
#endif

enum FileCabinet {
    static func savedFolder() -> URL? {
        if let data = UserDefaults.standard.data(forKey: "holix.save.bookmark") {
            var stale = false
            #if os(macOS)
            let options: URL.BookmarkResolutionOptions = .withSecurityScope
            #else
            let options: URL.BookmarkResolutionOptions = []
            #endif
            if let url = try? URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        if let path = UserDefaults.standard.string(forKey: "holix.save.path"),
           FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func remember(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = .withSecurityScope
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        if let data = try? url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: "holix.save.bookmark")
        }
        UserDefaults.standard.set(url.path, forKey: "holix.save.path")
    }

    static func destination(preferred: String) -> URL {
        if let saved = savedFolder(), FileManager.default.fileExists(atPath: saved.path) { return saved }
        if !preferred.isEmpty {
            let url = URL(fileURLWithPath: (preferred as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return generations()
    }

    static func generations() -> URL {
        #if os(macOS)
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads/Holix", isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Holix", isDirectory: true)
        #endif
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func roots() -> [URL] {
        #if os(macOS)
        let home = FileManager.default.homeDirectoryForCurrentUser
        var list = [home, generations()]
        if let saved = savedFolder() { list.insert(saved, at: 0) }
        return list
        #else
        var list = [FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]]
        if let saved = savedFolder() { list.insert(saved, at: 0) }
        return list
        #endif
    }

    static func resolve(_ raw: String) -> URL? {
        let expanded = (raw as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardized
        let allowed = roots()
        let ok = allowed.contains { root in
            let base = root.standardized.path
            return url.path == base || url.path.hasPrefix(base + "/")
        }
        return ok ? url : nil
    }

    static func safeName(_ name: String, mime: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty && cleaned != "." && cleaned != ".." { return cleaned }
        if mime.hasPrefix("video/") { return "holix.mp4" }
        if mime.hasPrefix("image/") { return "holix.png" }
        return "holix.bin"
    }
}

extension DeviceBridge {
    fileprivate func pickFiles(id: String, source: String = "files") {
        pickId = id
        pickKind = source == "gallery" || source == "camera" ? source : "files"
        #if os(iOS)
        if pickKind == "gallery" {
            active = id
            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.filter = .any(of: [.images, .videos])
            config.selectionLimit = 8
            config.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            DispatchQueue.main.async { [weak self] in self?.present(picker) }
            return
        }
        if pickKind == "camera" {
            active = id
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                finish(id: id, ok: false, text: "Камера недоступна.")
                return
            }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard granted else {
                        self.finish(id: id, ok: false, text: "Нет доступа к камере.")
                        return
                    }
                    let picker = UIImagePickerController()
                    picker.sourceType = .camera
                    picker.cameraCaptureMode = .photo
                    picker.delegate = self
                    self.present(picker)
                }
            }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
            picker.allowsMultipleSelection = true
            picker.delegate = self
            self.topController()?.present(picker, animated: true)
        }
        #else
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = true
            panel.prompt = "Выбрать"
            panel.begin { [weak self] response in
                guard let self else { return }
                guard response == .OK else {
                    self.finish(id: id, ok: false, text: "Файлы не выбраны.")
                    return
                }
                Task { await self.uploadPicked(panel.urls, id: id) }
            }
        }
        #endif
    }

    fileprivate func pickFolder(id: String) {
        pickId = id
        pickKind = "folder"
        #if os(iOS)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.delegate = self
            self.topController()?.present(picker, animated: true)
        }
        #else
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Выбрать"
            panel.begin { [weak self] response in
                guard let self else { return }
                guard response == .OK, let url = panel.url else {
                    self.finish(id: id, ok: false, text: "Папка не выбрана.")
                    return
                }
                FileCabinet.remember(url)
                self.finish(id: id, ok: true, text: url.path)
            }
        }
        #endif
    }

    #if os(iOS)
    fileprivate func topController() -> UIViewController? {
        var controller = webView?.window?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        return controller
    }
    #endif

    fileprivate func uploadPicked(_ urls: [URL], id: String) async {
        var lines: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard var data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 12_000_000 else { continue }
            var name = url.lastPathComponent
            #if os(iOS)
            if let image = UIImage(data: data), let jpeg = Self.jpegData(image) {
                data = jpeg
                let stem = (name as NSString).deletingPathExtension
                name = (stem.isEmpty ? "photo" : stem) + ".jpg"
            }
            #endif
            if let path = await upload(data: data, name: name) {
                #if os(iOS)
                lines.append(Self.pickedLine(name: name, path: path, data: data))
                #else
                lines.append(name + "\t" + path)
                #endif
            }
        }
        finish(id: id, ok: !lines.isEmpty, text: lines.isEmpty ? "Файлы не отправлены." : lines.joined(separator: "\n"))
    }

    private func upload(data: Data, name: String) async -> String? {
        var gateway = settings?.gateway ?? ""
        while gateway.hasSuffix("/") { gateway.removeLast() }
        guard let settings, let url = URL(string: gateway + "/v1/voice/upload") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !settings.apiKey.isEmpty {
            request.setValue(settings.apiKey, forHTTPHeaderField: "X-API-Key")
        }
        let profile = settings.profile.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "default"
        request.url = URL(string: gateway + "/v1/voice/upload?profile=" + profile)
        let payload: [String: String] = ["name": name, "data": data.base64EncodedString()]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let (body, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let path = json["path"] as? String else { return nil }
        return path
    }

    fileprivate func saveGenerated(token: String, name: String, mime: String, folder: String, gallery: String, id: String) {
        var gateway = settings?.gateway ?? ""
        while gateway.hasSuffix("/") { gateway.removeLast() }
        guard token.range(of: "^[A-Za-z0-9_-]{8,128}$", options: .regularExpression) != nil,
              let settings,
              let url = URL(string: gateway + "/v1/voice/media/" + token) else {
            finish(id: id, ok: false, text: "Файл не сохранён.")
            return
        }
        var request = URLRequest(url: url)
        if !settings.apiKey.isEmpty {
            request.setValue(settings.apiKey, forHTTPHeaderField: "X-API-Key")
        }
        Task { [weak self] in
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status), !data.isEmpty else {
                    self?.finish(id: id, ok: false, text: "Файл не сохранён.")
                    return
                }
                let folderURL = FileCabinet.destination(preferred: folder)
                let scoped = folderURL.startAccessingSecurityScopedResource()
                defer { if scoped { folderURL.stopAccessingSecurityScopedResource() } }
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                let file = folderURL.appendingPathComponent(FileCabinet.safeName(name, mime: mime))
                try data.write(to: file, options: .atomic)
                #if os(iOS)
                if gallery == "1" || gallery == "true" {
                    Self.keepInPhotos(data: data, mime: mime, file: file)
                }
                #endif
                self?.finish(id: id, ok: true, text: "Сохранено: \(file.path)")
            } catch {
                self?.finish(id: id, ok: false, text: "Файл не сохранён.")
            }
        }
    }

    fileprivate func files(op: String, path: String, text: String, id: String) {
        switch op {
        case "roots":
            let lines = FileCabinet.roots().map(\.path)
            finish(id: id, ok: true, text: lines.joined(separator: "\n"))
        case "list":
            guard let folder = FileCabinet.resolve(path.isEmpty ? (FileCabinet.roots().first?.path ?? "") : path) else {
                finish(id: id, ok: false, text: "Папка вне доступной файловой системы.")
                return
            }
            do {
                let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])
                let lines = items.prefix(200).map { item -> String in
                    let dir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    return (dir ? "dir " : "file ") + item.lastPathComponent + (dir ? "" : " \(size)")
                }
                finish(id: id, ok: true, text: lines.joined(separator: "\n"))
            } catch {
                finish(id: id, ok: false, text: "Папку не прочитать.")
            }
        case "read":
            guard let file = FileCabinet.resolve(path) else {
                finish(id: id, ok: false, text: "Файл вне доступной файловой системы.")
                return
            }
            guard let data = try? Data(contentsOf: file), !data.isEmpty, data.count <= 2_000_000 else {
                finish(id: id, ok: false, text: "Файл не прочитать.")
                return
            }
            if let text = String(data: data.prefix(12000), encoding: .utf8) {
                finish(id: id, ok: true, text: text)
            } else {
                finish(id: id, ok: true, text: "Двоичный файл \(data.count) байт: \(file.path)")
            }
        case "write":
            guard let file = FileCabinet.resolve(path) else {
                finish(id: id, ok: false, text: "Путь вне доступной файловой системы.")
                return
            }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: file, atomically: true, encoding: .utf8)
                finish(id: id, ok: true, text: "Записано: \(file.path)")
            } catch {
                finish(id: id, ok: false, text: "Файл не записан.")
            }
        default:
            finish(id: id, ok: false, text: "Неизвестная файловая операция.")
        }
    }

    #if os(iOS)
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        controller.dismiss(animated: true)
        if pickKind == "files" {
            Task { await self.uploadPicked(urls, id: self.pickId) }
            return
        }
        guard let url = urls.first else {
            finish(id: pickId, ok: false, text: "Папка не выбрана.")
            return
        }
        FileCabinet.remember(url)
        finish(id: pickId, ok: true, text: url.path)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        controller.dismiss(animated: true)
        finish(id: pickId, ok: false, text: pickKind == "files" ? "Файлы не выбраны." : "Папка не выбрана.")
    }

    private static func keepInPhotos(data: Data, mime: String, file: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                if mime.hasPrefix("video/") {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
                } else if mime.hasPrefix("image/") {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
            }
        }
    }
    #endif
}
