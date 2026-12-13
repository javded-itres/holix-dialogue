import SwiftUI
import WebKit
#if os(iOS)
import AVFoundation
import UIKit
#else
import AppKit
#endif

/// WebKit's custom-scheme handler receives fetch() PUT and POST with an empty body.
/// Non-GET calls to the page proxy paths go through the holix message handler instead.
enum HolixFetchProxy {
    static let source = """
    (function(){
      if(!window.webkit||!window.webkit.messageHandlers||!window.webkit.messageHandlers.holix)return;
      var orig=window.fetch.bind(window);
      window.__holixProxyWait={};
      window.__holixProxyDone=function(payload){
        var wait=window.__holixProxyWait[payload.id];
        if(!wait)return;
        delete window.__holixProxyWait[payload.id];
        wait(payload);
      };
      function header(headers,name){
        if(!headers)return "";
        if(typeof headers.get==="function")return headers.get(name)||"";
        return headers[name]||headers[name.toLowerCase()]||"";
      }
      window.fetch=function(input,init){
        var url=typeof input==="string"?input:(input&&input.url)||"";
        var path=url;
        try{path=new URL(url,location.href).pathname;}catch(e){}
        var method=((init&&init.method)||(typeof input!=="string"&&input&&input.method)||"GET").toUpperCase();
        var proxied=method!=="GET"&&(path==="/settings"||path==="/print"||path.indexOf("/media/")===0);
        if(!proxied)return orig(input,init);
        var headers=(init&&init.headers)||{};
        var body=init&&init.body!=null?String(init.body):"";
        return new Promise(function(resolve,reject){
          var id="p"+Math.random().toString(36).slice(2);
          var timer=setTimeout(function(){
            if(!window.__holixProxyWait[id])return;
            delete window.__holixProxyWait[id];
            reject(new Error("proxy"));
          },30000);
          window.__holixProxyWait[id]=function(payload){
            clearTimeout(timer);
            resolve(new Response(payload.body||"",{status:payload.status||502,headers:{"Content-Type":payload.type||"application/json"}}));
          };
          window.webkit.messageHandlers.holix.postMessage({
            action:"proxy",id:id,path:path,method:method,body:body,
            apiKey:String(header(headers,"X-API-Key")),
            contentType:String(header(headers,"Content-Type")||"application/json")
          });
        });
      };
    })();
    """
}

#if os(iOS)
struct DialogueWebView: UIViewRepresentable {
    @ObservedObject var settings: DialogueSettings

    func makeUIView(context: Context) -> WKWebView {
        let webView = makeWebView(context: context)
        prepareAudio()
        load(webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.revision != settings.revision {
            context.coordinator.revision = settings.revision
            load(webView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(settings: settings) }
}
#else
struct DialogueWebView: NSViewRepresentable {
    @ObservedObject var settings: DialogueSettings

    func makeNSView(context: Context) -> WKWebView {
        let webView = makeWebView(context: context)
        load(webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.revision != settings.revision {
            context.coordinator.revision = settings.revision
            load(webView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(settings: settings) }
}
#endif

extension DialogueWebView {
    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate {
        let settings: DialogueSettings
        let bridge = DeviceBridge()
        let scheme: HolixSchemeHandler
        var revision: Int

        init(settings: DialogueSettings) {
            self.settings = settings
            scheme = HolixSchemeHandler(settings: settings)
            revision = settings.revision
        }

        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.grant)
            #if os(iOS)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                DialogueWebView.routeToSpeaker()
            }
            #endif
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            #if os(macOS)
            MacChrome.syncCore()
            #endif
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let url = navigationAction.request.url
            if let url, url.scheme == "http" || url.scheme == "https" {
                #if os(iOS)
                UIApplication.shared.open(url)
                #else
                NSWorkspace.shared.open(url)
                #endif
                decisionHandler(.cancel)
                return
            }
            if url?.path == "/register", let page = URL(string: DialogueWebView.registerPage) {
                #if os(iOS)
                UIApplication.shared.open(page)
                #else
                NSWorkspace.shared.open(page)
                #endif
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }

    /// Public registration page. The private sidecar is not inside the app.
    static let registerPage = "https://messengers.holix-agent.ru/register"

    func makeWebView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(context.coordinator.scheme, forURLScheme: "holix")
        let content = configuration.userContentController
        context.coordinator.bridge.settings = settings
        context.coordinator.bridge.scheme = context.coordinator.scheme
        content.add(context.coordinator.bridge, name: "holix")
        let key = (try? JSONEncoder().encode(settings.apiKey)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        var source = HolixFetchProxy.source + "try{sessionStorage.setItem('holix_voice_key',\(key));}catch(e){}document.documentElement.dataset.app='native';"
        #if os(iOS)
        source += "document.documentElement.dataset.platform='ios';document.documentElement.dataset.phone='1';"
        #else
        source += "document.documentElement.dataset.platform='mac';document.documentElement.dataset.mac='1';"
        #endif
        let script = WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        content.addUserScript(script)
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        #endif
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        #if os(iOS)
        webView.isOpaque = false
        webView.scrollView.bounces = false
        webView.backgroundColor = UIColor(red: 0.02, green: 0.06, blue: 0.09, alpha: 1)
        #else
        webView.setValue(false, forKey: "drawsBackground")
        MacChrome.webView = webView
        #endif
        context.coordinator.bridge.webView = webView
        return webView
    }

    func load(_ webView: WKWebView) {
        guard let page = Bundle.main.url(forResource: "page", withExtension: "html"),
              var html = try? String(contentsOf: page, encoding: .utf8) else { return }
        html = html.replacingOccurrences(of: "__HOLIX_GATEWAY__", with: settings.gateway)
        html = html.replacingOccurrences(of: "__HOLIX_PROFILE__", with: settings.profile)
        html = html.replacingOccurrences(of: "__HOLIX_REGISTER__", with: DialogueWebView.registerPage)
        #if os(iOS)
        GatewayReachability.prepare(settings.gateway)
        #endif
        webView.loadHTMLString(html, baseURL: URL(string: "holix://app/"))
    }

    #if os(iOS)
    func prepareAudio() {
        DialogueWebView.useLoudSpeaker()
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { _ in
            DialogueWebView.routeToSpeaker()
        }
    }

    /// Record from the microphone and play through the loud speaker, not the earpiece.
    static func useLoudSpeaker() {
        let session = AVAudioSession.sharedInstance()
        UIDevice.current.isProximityMonitoringEnabled = false
        try? session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay]
        )
        try? session.setActive(true)
        routeToSpeaker()
    }

    static func routeToSpeaker() {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let external = outputs.contains { port in
            switch port.portType {
            case .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .airPlay, .carAudio, .usbAudio, .HDMI, .lineOut:
                return true
            default:
                return false
            }
        }
        if external || outputs.contains(where: { $0.portType == .builtInSpeaker }) { return }
        try? session.overrideOutputAudioPort(.speaker)
    }
    #endif
}

#if os(iOS)
/// One audio session for the microphone and the loud speaker. WebKit cannot keep both.
final class VoiceDuplex {
    static let shared = VoiceDuplex()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let lock = NSLock()
    private var running = false
    private var tapped = false
    private var attached = false
    private var pending = Data()
    private weak var webView: WKWebView?
    private var timer: Timer?

    func bind(_ webView: WKWebView?) {
        self.webView = webView
    }

    func start() {
        DialogueWebView.useLoudSpeaker()
        if !attached {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            attached = true
        }
        if !tapped {
            let input = engine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { return }
            input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
                self?.capture(buffer)
            }
            tapped = true
        }
        if !running {
            do {
                try engine.start()
            } catch {
                return
            }
            player.play()
            running = true
            DialogueWebView.routeToSpeaker()
        }
        if timer == nil {
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.flush() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if tapped {
            engine.inputNode.removeTap(onBus: 0)
            tapped = false
        }
        player.stop()
        engine.stop()
        running = false
        lock.lock()
        pending.removeAll()
        lock.unlock()
    }

    func stopSpeaking() {
        player.stop()
        if running { player.play() }
    }

    func speak(_ base64: String) {
        guard let data = Data(base64Encoded: base64), data.count > 44 else { return }
        start()
        guard let buffer = Self.buffer(fromWav: data) else { return }
        player.scheduleBuffer(buffer)
        if !player.isPlaying { player.play() }
        DialogueWebView.routeToSpeaker()
    }

    private func capture(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let frames = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        if frames == 0 || rate <= 0 { return }
        let ratio = rate / 24000
        let count = Int(Double(frames) / ratio)
        if count <= 0 { return }
        var bytes = [UInt8](repeating: 0, count: count * 2)
        for index in 0..<count {
            let source = min(frames - 1, Int(Double(index) * ratio))
            let sample = max(-1, min(1, channel[source]))
            let value = Int16(sample < 0 ? sample * 32768 : sample * 32767)
            bytes[index * 2] = UInt8(UInt16(bitPattern: value) & 0xff)
            bytes[index * 2 + 1] = UInt8((UInt16(bitPattern: value) >> 8) & 0xff)
        }
        lock.lock()
        pending.append(contentsOf: bytes)
        lock.unlock()
    }

    private func flush() {
        lock.lock()
        let data = pending
        pending.removeAll(keepingCapacity: true)
        lock.unlock()
        guard data.count >= 2, let webView else { return }
        let script = "window.holixPushMic&&window.holixPushMic(\"\(data.base64EncodedString())\")"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private static func buffer(fromWav data: Data) -> AVAudioPCMBuffer? {
        let pcm = data.subdata(in: 44..<data.count)
        let frames = pcm.count / 2
        guard frames > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: Int16.self)
            let dest = buffer.floatChannelData![0]
            for index in 0..<frames {
                dest[index] = Float(source[index]) / 32768
            }
        }
        return buffer
    }
}
#endif
