import AVFoundation
import Foundation

/// Live dialogue for the car. The phone keeps the Jarvis screen. CarPlay only gets speech.
final class CarVoiceSession: NSObject, URLSessionWebSocketDelegate {
    var onState: ((String) -> Void)?
    var onLine: ((Bool, String) -> Void)?
    var onLive: ((Bool) -> Void)?

    private let settings: DialogueSettings
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private lazy var socketSession: URLSession = {
        URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }()
    private var task: URLSessionWebSocketTask?
    private var started = false
    private let sendQueue = DispatchQueue(label: "ai.holix.dialogue.car.audio")

    init(settings: DialogueSettings) {
        self.settings = settings
    }

    func start() {
        guard !started else { return }
        guard let url = liveURL() else {
            onLine?(false, "В Настройках нужен адрес шлюза в локальной сети")
            onState?("idle")
            return
        }
        started = true
        onLive?(true)
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker])
            try audio.setActive(true)
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: playFormat)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                guard let pcm = Self.pcm16(buffer, rate: 16000) else { return }
                self?.sendQueue.async { self?.send(pcm) }
            }
            try engine.start()
            player.play()
        } catch {
            onLine?(false, "Нет микрофона")
            stop()
            return
        }
        task = socketSession.webSocketTask(with: url)
        task?.resume()
        receive()
    }

    func barge() {
        sendText("{\"type\":\"barge\"}")
    }

    func stop() {
        guard started || task != nil else { return }
        sendText("{\"type\":\"stop\"}")
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        started = false
        onLive?(false)
        onState?("idle")
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        onState?("listening")
    }

    private func liveURL() -> URL? {
        let raw = settings.gateway.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var parts = URLComponents(string: raw), let host = parts.host, !host.isEmpty else { return nil }
        if parts.scheme == "https" { parts.scheme = "wss" } else { parts.scheme = "ws" }
        parts.path = "/v1/voice/live"
        var items = [
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "profile", value: settings.profile),
        ]
        if !settings.apiKey.isEmpty {
            items.append(URLQueryItem(name: "api_key", value: settings.apiKey))
        }
        parts.queryItems = items
        return parts.url
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                self.handle(message)
                self.receive()
            case .failure:
                if self.started { self.stop() }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .data(let data):
            play(data)
        case .string(let text):
            guard let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let kind = json["type"] as? String ?? ""
            let body = json["text"] as? String ?? ""
            if kind == "state" { onState?(json["state"] as? String ?? body) }
            if kind == "transcript" { onLine?(true, body) }
            if kind == "agent" { onLine?(false, body) }
            if kind == "error" {
                onLine?(false, body.isEmpty ? "Ошибка соединения" : body)
            }
        @unknown default:
            break
        }
    }

    private func send(_ pcm: Data) {
        task?.send(.data(pcm)) { _ in }
    }

    private func sendText(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    private func play(_ data: Data) {
        let count = data.count / MemoryLayout<Int16>.size
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(count)) else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        data.withUnsafeBytes { raw in
            guard let source = raw.bindMemory(to: Int16.self).baseAddress,
                  let destination = buffer.floatChannelData?[0] else { return }
            for index in 0..<count {
                destination[index] = Float(source[index]) / 32768
            }
        }
        player.scheduleBuffer(buffer)
    }

    private static func pcm16(_ buffer: AVAudioPCMBuffer, rate: Double) -> Data? {
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        let inputRate = buffer.format.sampleRate
        let frames = Int(buffer.frameLength)
        guard frames > 0, inputRate > 0 else { return nil }
        let ratio = inputRate / rate
        let count = max(1, Int(Double(frames) / ratio))
        var samples = [Int16](repeating: 0, count: count)
        for index in 0..<count {
            let source = min(frames - 1, Int(Double(index) * ratio))
            let sample = max(-1, min(1, channel[source]))
            samples[index] = Int16(sample < 0 ? sample * 32768 : sample * 32767)
        }
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
