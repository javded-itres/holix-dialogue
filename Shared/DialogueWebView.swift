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
        let session = AVAudioSession.sharedInstance()
        // voiceChat narrows the voice and mutes the start of each phrase.
        try? session.setCategory(.playAndRecord, mode: .videoChat, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
    }
    #endif
}
