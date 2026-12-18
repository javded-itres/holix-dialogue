import AppKit
import QuartzCore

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
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.isFloatingPanel = true
        // Above a fullscreen window, otherwise the menu opens behind it.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.identifier = NSUserInterfaceItemIdentifier("holix.core")
        panel.contentView = orb
        panel.delegate = self
        orb.onHide = { [weak self] in self?.hide() }
        orb.onOpen = { [weak self] in self?.openMain() }
        orb.onSettings = { [weak self] in self?.openSettings() }
        orb.onTextOnly = {
            MacChrome.webView?.evaluateJavaScript("window.holixSetTextOnly&&window.holixSetTextOnly()")
        }
        orb.onToggle = { [weak self] in self?.toggleAgent() }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keepAboveFullscreen),
            name: NSWindow.didEnterFullScreenNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keepAboveFullscreen),
            name: NSWindow.didExitFullScreenNotification,
            object: nil
        )
    }

    @objc private func keepAboveFullscreen() {
        guard isShown else { return }
        panel.orderFrontRegardless()
    }

    private func toggleAgent() {
        MacChrome.webView?.evaluateJavaScript(
            "window.holixCoreToggle&&window.holixCoreToggle()",
            completionHandler: nil
        )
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

    func setFrame(speaking: Bool, scale: Double, bright: Double) {
        orb.setFrame(speaking: speaking, scale: CGFloat(scale), bright: CGFloat(bright))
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
    var onTextOnly: (() -> Void)?
    var onToggle: (() -> Void)?
    private var downScreen = NSPoint.zero
    private var downOrigin = NSPoint.zero
    private var dragged = false
    private var angleA: CGFloat = 0
    private var angleB: CGFloat = 0
    private var angleC: CGFloat = 0
    private var speaking = false
    private var scale: CGFloat = 0.9
    private var bright: CGFloat = 1
    private var timer: Timer?

    func setFrame(speaking: Bool, scale: CGFloat, bright: CGFloat) {
        self.speaking = speaking
        if scale > 0.4 && scale < 1.8 { self.scale = scale }
        if bright > 0.4 && bright < 2.5 { self.bright = bright }
        needsDisplay = true
    }

    override var isOpaque: Bool { false }

    func start() {
        guard timer == nil else { return }
        let started = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let t = CACurrentMediaTime() - started
            self.angleA = CGFloat(t * 2 * .pi / 36)
            self.angleB = CGFloat(-t * 2 * .pi / 22)
            self.angleC = CGFloat(t * 2 * .pi / 48)
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    override func mouseDown(with event: NSEvent) {
        downScreen = NSEvent.mouseLocation
        downOrigin = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - downScreen.x
        let dy = now.y - downScreen.y
        if hypot(dx, dy) > 4 { dragged = true }
        guard dragged else { return }
        window?.setFrameOrigin(NSPoint(x: downOrigin.x + dx, y: downOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged { onToggle?() }
        dragged = false
    }

    override func rightMouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        let menu = NSMenu()
        let open = NSMenuItem(title: "Открыть Holix", action: #selector(openMain), keyEquivalent: "")
        let settings = NSMenuItem(title: "Настройки…", action: #selector(showSettings), keyEquivalent: "")
        let textOnly = NSMenuItem(title: "Только текст, без голоса", action: #selector(toggleTextOnly), keyEquivalent: "")
        let hide = NSMenuItem(title: "Скрыть агента", action: #selector(hideCore), keyEquivalent: "")
        for item in [open, settings, textOnly, hide] {
            item.target = self
            menu.addItem(item)
            if item === settings { menu.addItem(.separator()) }
        }
        let point = convert(event.locationInWindow, from: nil)
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func openMain() { onOpen?() }
    @objc private func showSettings() { onSettings?() }
    @objc private func toggleTextOnly() { onTextOnly?() }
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
