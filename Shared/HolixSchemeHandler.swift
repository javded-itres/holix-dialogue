import Foundation
import WebKit

/// The page asks for `/settings`, `/print`, and `/media` on its own origin.
/// The app answers those from the gateway.
final class HolixSchemeHandler: NSObject, WKURLSchemeHandler {
    let settings: DialogueSettings
    private var stopped = Set<ObjectIdentifier>()
    private let lock = NSLock()

    init(settings: DialogueSettings) {
        self.settings = settings
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let request = urlSchemeTask.request
        // WebKit drops the body after this callback returns, so copy it now.
        let payload = body(of: request)
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? "/"
        let type = request.value(forHTTPHeaderField: "Content-Type")
        let key = request.value(forHTTPHeaderField: "X-API-Key")
        let pageURL = request.url ?? URL(string: "holix://app/")!
        Task {
            let (status, data, contentType) = await self.forward(
                method: method,
                path: path,
                body: payload,
                contentType: type,
                apiKey: key
            )
            let headers = ["Content-Type": contentType, "Access-Control-Allow-Origin": "*"]
            let response = HTTPURLResponse(url: pageURL, statusCode: status, httpVersion: nil, headerFields: headers)!
            DispatchQueue.main.async {
                self.lock.lock()
                let dead = self.stopped.contains(ObjectIdentifier(urlSchemeTask))
                self.lock.unlock()
                if dead { return }
                urlSchemeTask.didReceive(response)
                if !data.isEmpty { urlSchemeTask.didReceive(data) }
                urlSchemeTask.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        lock.lock()
        stopped.insert(ObjectIdentifier(urlSchemeTask))
        lock.unlock()
    }

    /// Forwards a page path to the gateway. The caller supplies the body because
    /// WKWebView often delivers fetch() PUT/POST with an empty body stream.
    func forward(method: String, path: String, body: Data?, contentType: String?, apiKey: String?) async -> (Int, Data, String) {
        let fallbackType = "application/json"
        guard let upstreamPath = mapped(path), let target = gatewayURL(path: upstreamPath) else {
            return (404, Data("{\"detail\":\"unknown\"}".utf8), fallbackType)
        }
        var outgoing = URLRequest(url: target)
        outgoing.httpMethod = method.isEmpty ? "GET" : method
        outgoing.timeoutInterval = 30
        if let body, !body.isEmpty {
            outgoing.httpBody = body
            outgoing.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        let headerKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = headerKey.isEmpty ? settings.apiKey : headerKey
        if !key.isEmpty {
            outgoing.setValue(key, forHTTPHeaderField: "X-API-Key")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: outgoing)
            let http = response as? HTTPURLResponse
            let type = http?.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
            return (http?.statusCode ?? 502, data, type)
        } catch {
            return (502, Data("{\"detail\":\"gateway\"}".utf8), fallbackType)
        }
    }

    private func mapped(_ path: String) -> String? {
        if path == "/settings" { return "/v1/voice/settings" }
        if path == "/print" { return "/v1/voice/print" }
        if path == "/upload" { return "/v1/voice/upload" }
        if path == "/messengers" { return "/v1/voice/messengers" }
        let prefix = "/media/"
        guard path.hasPrefix(prefix) else { return nil }
        let token = String(path.dropFirst(prefix.count))
        guard token.range(of: #"^[A-Za-z0-9_-]{8,128}$"#, options: .regularExpression) != nil else { return nil }
        return "/v1/voice/media/" + token
    }

    private func gatewayURL(path: String) -> URL? {
        let base = DialogueSettings.normalizedGateway(settings.gateway)
        let profile = settings.profile.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "default"
        return URL(string: base + path + "?profile=" + profile)
    }

    private func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 65536)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 65536)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
