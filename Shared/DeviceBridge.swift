import AVFoundation
import Contacts
import ContactsUI
import CoreLocation
import Foundation
import UserNotifications
import WebKit
#if os(iOS)
import PhotosUI
import UIKit
#else
import AppKit
import UniformTypeIdentifiers
#endif

final class DeviceBridge: NSObject, WKScriptMessageHandler, CLLocationManagerDelegate, CNContactPickerDelegate, AVAudioPlayerDelegate {
    weak var webView: WKWebView?
    var settings: DialogueSettings?
    var scheme: HolixSchemeHandler?
    private var active = ""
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
            DispatchQueue.main.async { [weak self] in
                guard let bridge = self, let settings = bridge.settings else { return }
                #if os(iOS)
                AccountSignIn.start(
                    provider: provider,
                    gateway: settings.gateway,
                    profile: profile,
                    settings: settings,
                    webView: bridge.webView
                )
                #else
                MacAccountSignIn.start(
                    provider: provider,
                    gateway: settings.gateway,
                    profile: profile,
                    settings: settings,
                    webView: bridge.webView
                )
                #endif
            }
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
        #endif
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
        guard let image = info[.originalImage] as? UIImage, let encoded = Self.jpeg(image) else {
            finish(id: active, ok: false, text: "Кадр не получился.")
            return
        }
        finish(id: active, ok: true, text: "Снимок сделан.", image: encoded)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        finish(id: active, ok: false, text: "Съёмка отменена.")
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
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

    static func jpeg(_ image: UIImage) -> String? {
        let maxSide: CGFloat = 1280
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let scaled = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        guard let data = scaled.jpegData(compressionQuality: 0.72) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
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
