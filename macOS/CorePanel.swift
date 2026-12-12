import AppKit

/// Small always-on-top core. It stays above other apps while Holix is running.
@MainActor
final class CorePanel: NSObject, NSWindowDelegate {
    static let shared = CorePanel()

    private let panel: NSPanel
    private let orb = CoreOrbView()
    private let hiddenKey = "holix.core.hidden"
    private let frameKey = "holix.core.frame"
    private let side: CGFloat = 120

    private override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: side, height: side),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.identifier = NSUserInterfaceItemIdentifier("holix.core")
        panel.contentView = orb
        panel.delegate = self
        orb.onHide = { [weak self] in self?.hide() }
        orb.onOpen = { [weak self] in self?.openMain() }
        orb.onSettings = { [weak self] in self?.openSettings() }
    }

    var isShown: Bool {
        !UserDefaults.standard.bool(forKey: hiddenKey)
    }

    func restore() {
        guard isShown else {
            tellPage(false)
            return
        }
        show()
    }

    func show() {
        UserDefaults.standard.set(false, forKey: hiddenKey)
        panel.setFrame(savedFrame(), display: true)
        panel.orderFrontRegardless()
        orb.start()
        tellPage(true)
    }

    /// `voice` is the page's `--voice` (0...100). `pulse` is 0...1.
    func setSpeech(speaking: Bool, voice: Double, pulse: Double) {
        orb.setSpeech(speaking: speaking, voice: CGFloat(voice), pulse: CGFloat(pulse))
    }

    func hide() {
        UserDefaults.standard.set(true, forKey: hiddenKey)
        orb.stop()
        panel.orderOut(nil)
        tellPage(false)
    }

    func windowDidMove(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: frameKey)
    }

    private func savedFrame() -> NSRect {
        var frame = NSRect(x: 0, y: 0, width: side, height: side)
        if let raw = UserDefaults.standard.string(forKey: frameKey) {
            let stored = NSRectFromString(raw)
            if stored.width > 20 && stored.height > 20 {
                frame.origin = stored.origin
            }
        } else if let visible = NSScreen.main?.visibleFrame {
            frame.origin = NSPoint(x: visible.maxX - side - 28, y: visible.maxY - side - 28)
        }
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? frame
        if !visible.intersects(frame) {
            frame.origin = NSPoint(x: visible.maxX - side - 28, y: visible.maxY - side - 28)
        }
        frame.size = NSSize(width: side, height: side)
        return frame
    }

    private func openMain() {
        NSApp.activate(ignoringOtherApps: true)
        let main = NSApp.windows.first { $0 !== panel && $0.canBecomeMain }
        main?.makeKeyAndOrderFront(nil)
    }

    private func openSettings() {
        openMain()
        MacChrome.showSettings()
    }

    private func tellPage(_ shown: Bool) {
        let flag = shown ? "true" : "false"
        MacChrome.webView?.evaluateJavaScript(
            "window.holixCoreVisible&&window.holixCoreVisible(\(flag))",
            completionHandler: nil
        )
    }
}

private final class CoreOrbView: NSView {
    var onHide: (() -> Void)?
    var onOpen: (() -> Void)?
    var onSettings: (() -> Void)?
    private var angleA: CGFloat = 0
    private var angleB: CGFloat = 0
    private var angleC: CGFloat = 0
    private var speakPhase: CGFloat = 0
    private var speaking = false
    private var voice: CGFloat = 0
    private var voiceTarget: CGFloat = 0
    private var pulse: CGFloat = 0
    private var pulseTarget: CGFloat = 0
    private var timer: Timer?

    func setSpeech(speaking: Bool, voice: CGFloat, pulse: CGFloat) {
        self.speaking = speaking
        voiceTarget = speaking ? min(100, max(0, voice)) : 0
        pulseTarget = speaking ? min(1, max(0, pulse)) : 0
        if !speaking { speakPhase = 0 }
    }

    override var isOpaque: Bool { false }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let step = CGFloat.pi * 2 / 30
            self.angleA += step / 36
            self.angleB -= step / 22
            self.angleC += step / 48
            self.voice += (self.voiceTarget - self.voice) * 0.45
            self.pulse += (self.pulseTarget - self.pulse) * 0.5
            if self.speaking {
                self.speakPhase += (1 / 30) / 0.85
                if self.speakPhase >= 1 { self.speakPhase -= 1 }
            }
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let open = NSMenuItem(title: "Открыть Holix", action: #selector(openMain), keyEquivalent: "")
        let settings = NSMenuItem(title: "Настройки…", action: #selector(showSettings), keyEquivalent: "")
        let hide = NSMenuItem(title: "Скрыть ядро", action: #selector(hideCore), keyEquivalent: "")
        for item in [open, settings, hide] {
            item.target = self
            menu.addItem(item)
            if item === settings { menu.addItem(.separator()) }
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func openMain() { onOpen?() }
    @objc private func showSettings() { onSettings?() }
    @objc private func hideCore() { onHide?() }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2
        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y)

        cg.setFillColor(CGColor(red: 0.012, green: 0.024, blue: 0.047, alpha: 0.82))
        cg.fillEllipse(in: CGRect(x: -radius * 0.96, y: -radius * 0.96, width: radius * 1.92, height: radius * 1.92))

        let ice = CGColor(red: 126 / 255, green: 240 / 255, blue: 1, alpha: 0.45)
        let gold = CGColor(red: 232 / 255, green: 200 / 255, blue: 114 / 255, alpha: 0.55)
        let spoken = CGColor(red: 232 / 255, green: 200 / 255, blue: 114 / 255, alpha: 0.8)
        ring(cg, radius: radius * 0.92, width: 1.3, color: speaking ? spoken : ice, dashes: [13, 8, 2, 11], turn: angleA)
        ring(cg, radius: radius * 0.78, width: 1.2, color: gold, dashes: [1.2, 4.8], turn: angleB)
        ring(cg, radius: radius * 0.64, width: 1.3, color: speaking ? spoken : ice, dashes: [28, 11, 5, 14], turn: angleC)

        // Same timing as the page: 0.85s speak pulse, or the live voice scale while audio plays.
        let eased = 0.5 - 0.5 * cos(speakPhase * .pi * 2)
        let voiceOn = speaking && (voice > 8 || pulse > 0.12)
        let scale = voiceOn ? (0.96 + voice / 340 + pulse / 22) : (speaking ? (0.96 + 0.14 * eased) : 0.9)
        let bright = voiceOn ? (1.04 + voice / 180) : (speaking ? (1 + 0.25 * eased) : 1)
        cg.saveGState()
        cg.scaleBy(x: scale, y: scale)
        if let core = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                CGColor(red: 0.96, green: 0.99, blue: 1, alpha: min(1, 0.85 + (bright - 1))),
                CGColor(red: 0.62, green: 0.96, blue: 1, alpha: min(1, 0.9 * bright)),
                CGColor(red: 56 / 255, green: 168 / 255, blue: 196 / 255, alpha: 0.2),
                CGColor(red: 56 / 255, green: 168 / 255, blue: 196 / 255, alpha: 0),
            ] as CFArray,
            locations: [0, 0.18, 0.46, 0.72]
        ) {
            cg.drawRadialGradient(
                core,
                startCenter: CGPoint(x: 0, y: radius * 0.03),
                startRadius: 0,
                endCenter: .zero,
                endRadius: radius * 0.38,
                options: []
            )
        }
        cg.restoreGState()
        cg.restoreGState()
    }

    private func ring(
        _ cg: CGContext,
        radius: CGFloat,
        width: CGFloat,
        color: CGColor,
        dashes: [CGFloat],
        turn: CGFloat
    ) {
        cg.saveGState()
        cg.rotate(by: turn)
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.setLineDash(phase: 0, lengths: dashes)
        cg.strokeEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        cg.restoreGState()
    }
}
