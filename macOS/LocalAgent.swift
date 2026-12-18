import Foundation

/// Starts a private Holix gateway on this Mac. No account service and no API key.
enum LocalAgent {
    static let port = 8765
    static let profile = "dialogue"
    private static var process: Process?

    static var gateway: String { "http://127.0.0.1:\(port)" }

    struct Config {
        var hub = "https://hub.mikrollm.ru/v1"
        var speechHub = "https://hub.mikrollm.ru/v1"
        var hubKey = ""
        var provider = "mikrollm"
        var keyEnv = "MIKROLLM_API_KEY"
        var preset = "mikrollm"
        var model = ""
        var ttsModel = "silero-ru"
        var ttsVoice = "xenia"
        var sttModel = "whisper"
        var imageModel = ""
        var videoModel = ""
        var mcp = ""
    }

    static func load() -> Config {
        let defaults = UserDefaults.standard
        var config = Config()
        if let hub = defaults.string(forKey: "holix.local.hub"), !hub.isEmpty { config.hub = hub }
        if let speech = defaults.string(forKey: "holix.local.speechHub"), !speech.isEmpty { config.speechHub = speech }
        config.hubKey = defaults.string(forKey: "holix.local.hubKey") ?? ""
        if let provider = defaults.string(forKey: "holix.local.provider"), !provider.isEmpty { config.provider = provider }
        if let keyEnv = defaults.string(forKey: "holix.local.keyEnv"), !keyEnv.isEmpty { config.keyEnv = keyEnv }
        if let preset = defaults.string(forKey: "holix.local.preset"), !preset.isEmpty { config.preset = preset }
        config.model = defaults.string(forKey: "holix.local.model") ?? ""
        if let model = defaults.string(forKey: "holix.local.ttsModel"), !model.isEmpty { config.ttsModel = model }
        if let voice = defaults.string(forKey: "holix.local.ttsVoice"), !voice.isEmpty { config.ttsVoice = voice }
        if let stt = defaults.string(forKey: "holix.local.sttModel"), !stt.isEmpty { config.sttModel = stt }
        config.imageModel = defaults.string(forKey: "holix.local.imageModel") ?? ""
        config.videoModel = defaults.string(forKey: "holix.local.videoModel") ?? ""
        config.mcp = defaults.string(forKey: "holix.local.mcp") ?? ""
        return config
    }

    static func save(_ config: Config) {
        let defaults = UserDefaults.standard
        defaults.set(config.hub, forKey: "holix.local.hub")
        defaults.set(config.speechHub, forKey: "holix.local.speechHub")
        defaults.set(config.hubKey, forKey: "holix.local.hubKey")
        defaults.set(config.provider, forKey: "holix.local.provider")
        defaults.set(config.keyEnv, forKey: "holix.local.keyEnv")
        defaults.set(config.preset, forKey: "holix.local.preset")
        defaults.set(config.model, forKey: "holix.local.model")
        defaults.set(config.ttsModel, forKey: "holix.local.ttsModel")
        defaults.set(config.ttsVoice, forKey: "holix.local.ttsVoice")
        defaults.set(config.sttModel, forKey: "holix.local.sttModel")
        defaults.set(config.imageModel, forKey: "holix.local.imageModel")
        defaults.set(config.videoModel, forKey: "holix.local.videoModel")
        defaults.set(config.mcp, forKey: "holix.local.mcp")
        defaults.set(true, forKey: "holix.local.enabled")
    }

    static func autoStart() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "holix.local.autostart") == nil { return true }
        return defaults.bool(forKey: "holix.local.autostart")
    }

    static func setAutoStart(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "holix.local.autostart")
    }

    static func probe() -> String {
        let address = "http://127.0.0.1:\(port)/health"
        guard let url = URL(string: address) else {
            return "{\"ok\":false,\"autostart\":\(autoStart()),\"text\":\"Неверный адрес\"}"
        }
        var request = URLRequest(url: url, timeoutInterval: 2)
        let done = DispatchSemaphore(value: 0)
        var code = 0
        URLSession.shared.dataTask(with: request) { _, response, _ in
            code = (response as? HTTPURLResponse)?.statusCode ?? 0
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 3)
        let running = process?.isRunning == true
        let ok = code == 200
        let text: String
        if ok {
            text = "Шлюз отвечает: 127.0.0.1:\(port)"
        } else if running {
            text = "Процесс запущен, но 127.0.0.1:\(port) не отвечает"
        } else {
            text = "Шлюз не запущен"
        }
        let payload: [String: Any] = ["ok": ok, "running": running, "status": code, "autostart": autoStart(), "text": text]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let raw = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false,\"text\":\"Не удалось проверить\"}"
        }
        return raw
    }

    @discardableResult
    static func prepare(_ config: Config = load(), force: Bool = false) -> String {
        save(config)
        if !force && !autoStart() {
            return ""
        }
        let home = supportHome()
        writeProfile(config, home: home)
        let logURL = home.appendingPathComponent("gateway.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        guard let binary = holixBinary() else {
            try? "binary not found\n".data(using: .utf8)?.write(to: logURL)
            return "Агент не найден. Положите исполняемый файл holix в приложение или установите Holix."
        }
        bootstrapOnce(binary: binary, home: home, config: config)
        stopDialogueGateways()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: binary)
        task.arguments = ["-p", profile, "gateway", "start", "-f", "--host", "127.0.0.1", "--port", String(port)]
        task.environment = environment(config, home: home)
        if let log = try? FileHandle(forWritingTo: logURL) {
            log.seekToEndOfFile()
            task.standardOutput = log
            task.standardError = log
        } else {
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
        }
        do {
            try task.run()
            process = task
            return ""
        } catch {
            return "Не удалось запустить агент."
        }
    }

    /// Old app launches leave a gateway on 8765 with a previous key. A new
    /// start does not replace it, so the desktop keeps talking to a process
    /// the hub rejects.
    private static func stopDialogueGateways() {
        if process?.isRunning == true {
            process?.terminate()
            process = nil
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-f", "gateway start -f --host 127.0.0.1 --port \(port)"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return
        }
        task.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let selfPid = Int32(ProcessInfo.processInfo.processIdentifier)
        let pids = text.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }.filter { $0 != selfPid }
        for pid in pids {
            kill(pid, SIGTERM)
        }
        if pids.isEmpty { return }
        Thread.sleep(forTimeInterval: 0.4)
        for pid in pids where kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }

    private static func supportHome() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Holix Dialogue/agent", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static func environment(_ config: Config, home: URL) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let hub = config.hub.trimmingCharacters(in: .whitespacesAndNewlines)
        let speech = config.speechHub.trimmingCharacters(in: .whitespacesAndNewlines)
        let speechBase = speech.isEmpty ? hub : speech
        env["HOLIX_HOME"] = home.path
        env["HOLIX_ENV"] = "development"
        env["HOLIX_REQUIRE_AUTH"] = "false"
        env["REQUIRE_AUTH"] = "false"
        env["HOLIX_ALLOW_PARALLEL_GATEWAY"] = "1"
        env["HOLIX_GATEWAY_HOST"] = "127.0.0.1"
        env["HOLIX_GATEWAY_PORT"] = String(port)
        env["MIKROLLM_API_BASE"] = hub
        let typedKey = config.hubKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyName = config.keyEnv.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelKey = typedKey.isEmpty && (keyName.isEmpty || keyName == "MIKROLLM_API_KEY") ? inheritedHubKey() : typedKey
        if !keyName.isEmpty { env[keyName] = modelKey }
        env["MIKROLLM_API_KEY"] = keyName == "MIKROLLM_API_KEY" || keyName.isEmpty ? modelKey : inheritedHubKey()
        env["HOLIX_TTS_BASE_URL"] = speechBase
        env["HOLIX_TTS_API_KEY"] = env["MIKROLLM_API_KEY"] ?? ""
        env["HOLIX_TTS_MODEL"] = config.ttsModel
        env["HOLIX_TTS_VOICE"] = config.ttsVoice
        env["HOLIX_TTS_SAMPLE_RATE"] = "24000"
        env["HOLIX_WHISPER_BASE_URL"] = speechBase
        env["HOLIX_WHISPER_API_KEY"] = env["MIKROLLM_API_KEY"] ?? ""
        env["HOLIX_WHISPER_MODEL"] = config.sttModel
        env["HOLIX_WHISPER_BACKEND"] = "api"
        let image = config.imageModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let video = config.videoModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !image.isEmpty || !video.isEmpty {
            env["HOLIX_MEDIA_ENABLED"] = "true"
            env["HOLIX_MEDIA_AUTO_SEND"] = "true"
        }
        if !image.isEmpty {
            env["HOLIX_MEDIA_IMAGE_TYPE"] = "openai_images"
            env["HOLIX_MEDIA_IMAGE_PROVIDER"] = "hub"
            env["HOLIX_MEDIA_IMAGE_MODEL"] = image
            env["HOLIX_MEDIA_IMAGE_BASE_URL"] = hub
            env["HOLIX_MEDIA_IMAGE_API_KEY_ENV"] = "MIKROLLM_API_KEY"
            env["HOLIX_MEDIA_IMAGE_SIZE"] = "1024x1024"
        }
        if !video.isEmpty {
            env["HOLIX_MEDIA_VIDEO_TYPE"] = "openai_videos"
            env["HOLIX_MEDIA_VIDEO_PROVIDER"] = "hub"
            env["HOLIX_MEDIA_VIDEO_MODEL"] = video
            env["HOLIX_MEDIA_VIDEO_BASE_URL"] = hub
            env["HOLIX_MEDIA_VIDEO_API_KEY_ENV"] = "MIKROLLM_API_KEY"
        }
        return env
    }

    private static func writeProfile(_ config: Config, home: URL) {
        let dir = home.appendingPathComponent("profiles/\(profile)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = config.provider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "mikrollm" : config.provider
        let keyName = config.keyEnv.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyLine = keyName.isEmpty ? "api_key: \"\"" : "api_key: ${\(keyName)}"
        var yaml = """
        default_provider: \(yamlPlain(provider))
        providers:
          \(yamlPlain(provider)):
            base_url: \(yamlQuote(config.hub))
            \(keyLine)
        """
        if !model.isEmpty {
            yaml += "\n    default_model: \(yamlQuote(model))\n"
        }
        let mcp = mcpYAML(config.mcp)
        if mcp == "{}\n" {
            yaml += "\nmcp_servers: {}\n"
        } else {
            yaml += "\nmcp_servers:\n"
            yaml += mcp
        }
        try? yaml.write(to: dir.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
    }

    private static func mcpYAML(_ text: String) -> String {
        let servers = mcpServers(from: text)
        var block = ""
        for server in servers {
            let name = string(server["name"]).replacingOccurrences(of: ":", with: "")
            guard !name.isEmpty else { continue }
            let transport = string(server["transport"])
            let kind = transport == "http" || transport == "sse" ? transport : "stdio"
            if kind == "stdio" {
                let command = string(server["command"])
                guard !command.isEmpty else { continue }
                block += "  \(yamlPlain(name)):\n    transport: stdio\n    command: \(yamlQuote(command))\n"
                let args = strings(server["args"])
                if !args.isEmpty {
                    block += "    args:\n"
                    for arg in args { block += "      - \(yamlQuote(arg))\n" }
                }
            } else {
                let url = string(server["url"])
                guard !url.isEmpty else { continue }
                block += "  \(yamlPlain(name)):\n    transport: \(kind)\n    url: \(yamlQuote(url))\n"
            }
            let env = envMap(server["env"])
            if !env.isEmpty {
                block += "    env:\n"
                for key in env.keys.sorted() {
                    block += "      \(yamlPlain(key)): \(yamlQuote(env[key] ?? ""))\n"
                }
            }
        }
        return block.isEmpty ? "{}\n" : block
    }

    private static func mcpServers(from text: String) -> [[String: Any]] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            return list
        }
        var servers: [[String: Any]] = []
        for raw in trimmed.split(whereSeparator: \.isNewline) {
            let parts = raw.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2 else { continue }
            servers.append([
                "name": parts[0].replacingOccurrences(of: ":", with: ""),
                "transport": "stdio",
                "command": parts[1],
                "args": Array(parts.dropFirst(2)),
            ])
        }
        return servers
    }

    private static func string(_ value: Any?) -> String {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func strings(_ value: Any?) -> [String] {
        if let list = value as? [String] { return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        if let list = value as? [Any] { return list.compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        return []
    }

    private static func envMap(_ value: Any?) -> [String: String] {
        if let map = value as? [String: String] { return map }
        if let map = value as? [String: Any] {
            var result: [String: String] = [:]
            for (key, item) in map { result[key] = String(describing: item) }
            return result
        }
        guard let text = value as? String else { return [:] }
        var result: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard let mark = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<mark]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            result[key] = String(line[line.index(after: mark)...])
        }
        return result
    }

    private static func yamlQuote(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func yamlPlain(_ value: String) -> String {
        value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
            ? value : yamlQuote(value)
    }

    static func communal(base: String, path: String, email: String, code: String) -> (Bool, String) {
        var root = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        guard let url = URL(string: root + path) else {
            return (false, "{\"ok\":false,\"error\":\"Неверный адрес шлюза\"}")
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: String] = ["email": email, "code": code]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        let done = DispatchSemaphore(value: 0)
        var ok = false
        var text = "{\"ok\":false,\"error\":\"Хаб не ответил\"}"
        URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { done.signal() }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, let body = String(data: data, encoding: .utf8), !body.isEmpty {
                text = body
            }
            ok = (200..<300).contains(code)
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return (ok, text)
    }

    static func transcribe(wav: Data) -> (Bool, String) {
        let config = load()
        var root = config.speechHub.trimmingCharacters(in: .whitespacesAndNewlines)
        if root.isEmpty { root = config.hub.trimmingCharacters(in: .whitespacesAndNewlines) }
        while root.hasSuffix("/") { root.removeLast() }
        let address = root.hasSuffix("/v1") ? root + "/audio/transcriptions" : root + "/v1/audio/transcriptions"
        guard let url = URL(string: address) else {
            return (false, "{\"ok\":false,\"error\":\"Неверный адрес распознавания\"}")
        }
        let boundary = "HolixWavBoundary"
        var body = Data()
        func add(_ text: String) { body.append(Data(text.utf8)) }
        add("--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\n")
        add("Content-Type: audio/wav\r\n\r\n")
        body.append(wav)
        add("\r\n--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
        add(config.sttModel + "\r\n")
        add("--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"language\"\r\n\r\n")
        add("ru\r\n")
        add("--\(boundary)--\r\n")
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let key = config.hubKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = key.isEmpty ? inheritedHubKey() : key
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        let done = DispatchSemaphore(value: 0)
        var ok = false
        var text = "{\"ok\":false,\"error\":\"Распознавание не ответило\"}"
        URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { done.signal() }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let raw = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if (200..<300).contains(code),
               let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let spoken = json["text"] as? String {
                let payload: [String: Any] = ["ok": true, "text": spoken.trimmingCharacters(in: .whitespacesAndNewlines)]
                if let encoded = try? JSONSerialization.data(withJSONObject: payload),
                   let body = String(data: encoded, encoding: .utf8) {
                    text = body
                    ok = true
                }
                return
            }
            var message = "Распознавание не приняло запись"
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let error = json["error"] as? [String: Any], let msg = error["message"] as? String, !msg.isEmpty {
                    message = msg
                } else if let msg = json["error"] as? String, !msg.isEmpty {
                    message = msg
                }
            } else if !raw.isEmpty {
                message = String(raw.prefix(180))
            }
            let payload: [String: Any] = ["ok": false, "error": message]
            if let encoded = try? JSONSerialization.data(withJSONObject: payload),
               let body = String(data: encoded, encoding: .utf8) {
                text = body
            }
        }.resume()
        _ = done.wait(timeout: .now() + 65)
        if ok { return (true, text) }
        let local = transcribeLocal(wav: wav)
        if local.0 { return local }
        return (false, text)
    }

    private static func transcribeLocal(wav: Data) -> (Bool, String) {
        guard let python = pythonBinary() else {
            return (false, "{\"ok\":false,\"error\":\"Локальное распознавание не найдено\"}")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("holix-voice-\(UUID().uuidString).wav")
        do { try wav.write(to: file) } catch {
            return (false, "{\"ok\":false,\"error\":\"Не удалось сохранить запись\"}")
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: python)
        task.arguments = ["-c", """
import os
from faster_whisper import WhisperModel
model = WhisperModel("base", device="cpu", compute_type="int8")
segments, _info = model.transcribe(os.environ["HOLIX_WAV"], language="ru")
print(" ".join(part.text.strip() for part in segments if part.text.strip()), end="")
"""]
        var env = ProcessInfo.processInfo.environment
        env["HOLIX_WAV"] = file.path
        task.environment = env
        let out = Pipe()
        task.standardOutput = out
        task.standardError = Pipe()
        do { try task.run() } catch {
            return (false, "{\"ok\":false,\"error\":\"Не удалось запустить распознавание\"}")
        }
        task.waitUntilExit()
        let spoken = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard task.terminationStatus == 0, !spoken.isEmpty else {
            return (false, "{\"ok\":false,\"error\":\"Речь не распознана\"}")
        }
        let payload: [String: Any] = ["ok": true, "text": spoken]
        let encoded = (try? JSONSerialization.data(withJSONObject: payload)).flatMap { String(data: $0, encoding: .utf8) }
            ?? "{\"ok\":false,\"error\":\"Речь не распознана\"}"
        return (true, encoded)
    }

    static func listModels(base: String, key: String) -> String {
        var root = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        let address = root.hasSuffix("/v1") ? root + "/models" : root + "/v1/models"
        guard let url = URL(string: address) else {
            return "{\"ok\":false,\"error\":\"Неверный адрес шлюза\"}"
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let done = DispatchSemaphore(value: 0)
        var payload = "{\"ok\":false,\"error\":\"Список моделей недоступен\"}"
        URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { done.signal() }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data, code == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["data"] as? [[String: Any]] else {
                payload = "{\"ok\":false,\"error\":\"Шлюз не отдал модели\"}"
                return
            }
            let models: [[String: String]] = rows.compactMap { row in
                guard let id = row["id"] as? String, !id.isEmpty else { return nil }
                let mode = row["mode"] as? String ?? ""
                return ["id": id, "mode": mode]
            }
            if let encoded = try? JSONSerialization.data(withJSONObject: ["ok": true, "models": models]),
               let text = String(data: encoded, encoding: .utf8) {
                payload = text
            }
        }.resume()
        _ = done.wait(timeout: .now() + 15)
        return payload
    }

    static func hub(op: String, source: String, query: String, spec: String, entry: String) -> (Bool, String) {
        guard let python = pythonBinary() else {
            return (false, "Агент не найден. Установите Holix, чтобы открыть каталог.")
        }
        guard let script = Bundle.main.path(forResource: "hub_catalog", ofType: "py") else {
            return (false, "Файл каталога не найден в приложении.")
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: python)
        task.arguments = [script, op, "--source", source, "--query", query, "--spec", spec, "--id", entry, "--limit", "12"]
        task.environment = environment(load(), home: supportHome())
        let output = Pipe()
        let errors = Pipe()
        task.standardOutput = output
        task.standardError = errors
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        do {
            try task.run()
        } catch {
            return (false, "Не удалось открыть каталог.")
        }
        if done.wait(timeout: .now() + 180) == .timedOut {
            task.terminate()
            return (false, "Каталог не ответил за 3 минуты.")
        }
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let err = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, err.isEmpty ? "Каталог вернул непонятный ответ." : String(err.prefix(400)))
        }
        if json["ok"] as? Bool != true {
            let message = json["error"] as? String ?? err
            return (false, message.isEmpty ? "Каталог не ответил." : message)
        }
        if op == "install" || op == "remove" {
            mergeCatalogServers(json["servers"] as? [[String: Any]] ?? [])
        }
        return (true, text)
    }

    private static func mergeCatalogServers(_ servers: [[String: Any]]) {
        var config = load()
        var list = mcpServers(from: config.mcp)
        var names = Set(list.compactMap { ($0["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) })
        for server in servers {
            let name = (server["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !names.contains(name) else { continue }
            list.append(server)
            names.insert(name)
        }
        if let data = try? JSONSerialization.data(withJSONObject: list),
           let raw = String(data: data, encoding: .utf8) {
            config.mcp = raw
        }
        _ = prepare(config)
    }

    private static func inheritedHubKey() -> String {
        let current = ProcessInfo.processInfo.environment["MIKROLLM_API_KEY"] ?? ""
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return current }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let files = [
            home.appendingPathComponent(".holix/profiles/default/.env"),
            home.appendingPathComponent(".holix/.env"),
        ]
        for url in files {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = String(raw).trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("MIKROLLM_API_KEY="), !line.hasPrefix("#") else { continue }
                var value = String(line.dropFirst("MIKROLLM_API_KEY=".count))
                    .trimmingCharacters(in: .whitespaces)
                if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                    value = String(value.dropFirst().dropLast())
                }
                if !value.isEmpty, !value.contains("${") { return value }
            }
        }
        return ""
    }

    private static func pythonBinary() -> String? {
        guard let holix = holixBinary() else { return nil }
        if let handle = FileHandle(forReadingAtPath: holix) {
            let data = handle.readData(ofLength: 180)
            try? handle.close()
            if let text = String(data: data, encoding: .utf8), text.hasPrefix("#!"),
               let line = text.split(separator: "\n", maxSplits: 1).first {
                let path = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        let folder = URL(fileURLWithPath: holix).deletingLastPathComponent()
        for name in ["python3", "python"] {
            let path = folder.appendingPathComponent(name).path
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    private static func bootstrapOnce(binary: String, home: URL, config: Config) {
        let marker = home.appendingPathComponent(".bootstrapped")
        if FileManager.default.fileExists(atPath: marker.path) { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: binary)
        task.arguments = [
            "bootstrap", "-y", "--skip-telegram", "--skip-mikrollm",
            "--skip-search", "--skip-lsp", "--profile", profile, "--lang", "ru",
        ]
        var env = environment(config, home: home)
        env["HOLIX_HOME"] = home.path
        task.environment = env
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run(); task.waitUntilExit() } catch {}
        try? Data("ok\n".utf8).write(to: marker)
    }

    static func holixBinary() -> String? {
        let env = ProcessInfo.processInfo.environment["HOLIX_BIN"] ?? ""
        let resources = Bundle.main.resourcePath ?? ""
        var paths = [
            env,
            resources + "/holix/holix",
            resources + "/holix",
        ]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        paths.append(contentsOf: [
            home + "/.local/share/holix/current/holix",
            home + "/Develop/ITRES/Holix/.venv/bin/holix",
            "/opt/holix/.venv/bin/holix",
            "/usr/local/bin/holix",
        ])
        return paths.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }
}
