import AppKit

/// Durchsichtiges Fenster: oben die Leiste, darunter das iPhone. Am schwarzen Rand und an der Leiste verschiebbar.
final class PhoneWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let args = CommandLine.arguments
    let meter = LatencyMeter()
    let bezel: CGFloat = 7, gap: CGFloat = 6
    var ratio: CGFloat = 1320.0 / 2868
    let bar = HoverBar()
    let body = NSView()
    var hoverTimer: Timer?
    let floatingItem = NSMenuItem(title: "Immer im Vordergrund", action: #selector(toggleFloating), keyEquivalent: "t")
    var window: PhoneWindow!
    var view: PhoneView!
    var source: VideoSource!
    var demo: DemoPhone?
    var link: PhoneLink?
    let snapshotLock = NSLock()
    var latest: CVPixelBuffer?

    func value(after flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    @objc func home() { link?.home() }
    @objc func appSwitcher() { link?.appSwitcher() }

    /// Misst am echten iPhone: die Seite kurz nach rechts anschieben und zurück (geht auch auf dem Sperrbildschirm).
    func measure() {
        let end = Date().addingTimeInterval(40)
        while !(meter.hasFrame && link?.touchReady == true) {
            if Date() > end { print("Keine Verbindung: Bild \(meter.hasFrame), Touch \(link?.touchReady == true)"); finish(1) }
            usleep(100_000)
        }
        if args.contains("--from-home") { home(); sleep(2) } else { sleep(1) }
        if args.contains("--today") {   // Gegenprobe: Seite ganz links, dort bewegt Schieben nach rechts wenig
            link!.touch(.down, at: CGPoint(x: 0.2, y: 0.5))
            for i in 1...10 { usleep(12_000); link!.touch(.move, at: CGPoint(x: 0.2 + 0.065 * Double(i), y: 0.5)) }
            link!.touch(.up, at: CGPoint(x: 0.85, y: 0.5)); sleep(2)
        }
        if let path = value(after: "--snapshot") { snapshot(to: path) }
        if args.contains("--compare") { print(meter.compare(link!, rounds: 10)); print("verworfen: \(meter.restless), Touch-Fehler: \(link!.touchErrors)"); finish(0) }
        let r = meter.run(on: link!, rounds: 15)
        print(LatencyMeter.report(r, fps: meter.fps()))
        print(meter.details())
        if args.contains("--journal") { print(meter.journal.joined(separator: "\n")) }
        print("Einzelwerte (ms): " + r.values.map { String(format: "%.0f", $0) }.joined(separator: " "))
        print("Touch-Fehler: \(link!.touchErrors), verworfen wegen unruhigem Bild: \(meter.restless)")
        if let path = value(after: "--snapshot") { snapshot(to: path + ".danach.png") }
        if args.contains("--home") { home(); sleep(2); snapshot(to: value(after: "--snapshot")! + ".home.png") }
        finish(r.values.isEmpty ? 1 : 0)
    }
    func finish(_ code: Int32) -> Never { source.stop(); exit(code) }
    func snapshot(to path: String) {
        snapshotLock.lock(); let pb = latest; snapshotLock.unlock()
        guard let pb, let png = NSBitmapImageRep(ciImage: CIImage(cvPixelBuffer: pb)).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let size = windowSize(phoneWidth: 330)
        window = PhoneWindow(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.borderless, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "Phone Mirror"; window.delegate = self
        applyFloating()
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor.black.cgColor; body.layer?.cornerCurve = .continuous
        body.layer?.borderColor = NSColor(white: 0.35, alpha: 1).cgColor; body.layer?.borderWidth = 1
        view = PhoneView(frame: .zero)
        body.addSubview(view); root.addSubview(body); root.addSubview(bar)
        window.contentView = root
        arrange()
        bar.onHome = { [weak self] in self?.home() }
        bar.onSwitcher = { [weak self] in self?.appSwitcher() }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.updateHover() }
        view.onSize = { [weak self] in self?.fit($0) }

        if args.contains("--demo") || args.contains("--selftest") {
            let d = DemoPhone(delayMs: 50); demo = d; source = d; view.sink = d
        } else {
            if args.contains("--usb") { source = USBCaptureSource() } else {
                let l = PhoneLink(device: value(after: "--device")); link = l; source = l; view.sink = l
                if args.contains("--probe") { l.onPacket = { [meter] in meter.packet(timestamp: $0, bytes: $1, last: $2) } }
            }
        }
        source.onStatus = { [weak self] s in self?.view.show(status: s) }
        source.onFrame = { [weak self] pb, crop in
            guard let self else { return }
            self.meter.frame(pb); self.view.show(pb, crop: crop)
            self.snapshotLock.lock(); self.latest = pb; self.snapshotLock.unlock()
        }
        view.show(status: "Verbinde …")
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(view)
        source.start()
        if args.contains("--selftest") { DispatchQueue.global().asyncAfter(deadline: .now() + 1) { self.selftest() } }
        if args.contains("--measure") { DispatchQueue.global().async { self.measure() } }
    }

    // Schwebt über anderen Apps, auf allen Schreibtischen und neben Vollbild-Apps; der Stage Manager räumt es nicht weg.
    var floating: Bool { UserDefaults.standard.object(forKey: "floating") as? Bool ?? true }
    func applyFloating() {
        window.level = floating ? .floating : .normal
        window.collectionBehavior = floating ? [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications] : []
        floatingItem.state = floating ? .on : .off
    }
    @objc func toggleFloating() { UserDefaults.standard.set(!floating, forKey: "floating"); applyFloating() }

    func windowSize(phoneWidth w: CGFloat) -> CGSize {
        CGSize(width: w + 2 * bezel, height: w / ratio + 2 * bezel + gap + HoverBar.height)
    }
    func arrange() {
        let b = window.contentView!.bounds
        body.frame = CGRect(x: 0, y: 0, width: b.width, height: b.height - HoverBar.height - gap)
        view.frame = body.bounds.insetBy(dx: bezel, dy: bezel)
        body.layer?.cornerRadius = view.bounds.width * 0.14 + bezel
        bar.frame = CGRect(x: 0, y: b.height - HoverBar.height, width: b.width, height: HoverBar.height)
        window.invalidateShadow()
    }
    func updateHover() {
        let m = NSEvent.mouseLocation, f = window.frame
        // Einblenden am oberen Rand des iPhones, ausblenden erst, wenn die Maus Leiste und Rand verlässt.
        let zone = CGRect(x: f.minX, y: f.maxY - HoverBar.height - gap - (bar.shown ? 34 : 14), width: f.width, height: HoverBar.height + gap + 40)
        let show = args.contains("--show-bar") || (zone.contains(m) && NSEvent.pressedMouseButtons == 0) || (bar.shown && zone.contains(m))
        if show != bar.shown { bar.set(shown: show); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.window.invalidateShadow() } }
    }
    func resize(phoneWidth w: CGFloat) {
        let limit = ((window.screen ?? NSScreen.main)!.visibleFrame.height - 2 * bezel - gap - HoverBar.height) * ratio
        let size = windowSize(phoneWidth: min(max(w, 220), limit)), f = window.frame
        window.setFrame(CGRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height), display: true, animate: false)
    }
    func windowDidResize(_ n: Notification) { arrange() }
    func windowWillResize(_ w: NSWindow, to s: NSSize) -> NSSize { windowSize(phoneWidth: max(220, s.width - 2 * bezel)) }
    @objc func actualSize() { resize(phoneWidth: 330) }
    @objc func larger() { resize(phoneWidth: view.bounds.width * 1.15) }
    @objc func smaller() { resize(phoneWidth: view.bounds.width / 1.15) }

    func fit(_ screen: CGSize) {
        guard screen.width > 0, screen.height > 0, abs(screen.width / screen.height - ratio) > 0.001 else { return }
        ratio = screen.width / screen.height
        resize(phoneWidth: view.bounds.width)
    }

    /// Schickt echte NSEvents durch das Fenster und vergleicht die Messung mit der bekannten Verzögerung.
    func selftest() {
        guard let demo else { exit(2) }
        var ok = true
        func check(_ name: String, _ pass: Bool) { print("\(pass ? "OK    " : "FEHLER") \(name)"); ok = ok && pass }
        DispatchQueue.main.sync {
            let b = view.bounds
            func send(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
                let p = view.convert(CGPoint(x: b.width * x, y: b.height * (1 - y)), to: nil)
                window.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            send(.leftMouseDown, 0.25, 0.2); send(.leftMouseUp, 0.25, 0.2)
            send(.leftMouseDown, 0.5, 0.8); send(.leftMouseDragged, 0.5, 0.4); send(.leftMouseUp, 0.5, 0.4)
        }
        let e = demo.events()
        func near(_ p: CGPoint, _ x: Double, _ y: Double) -> Bool { abs(p.x - x) < 0.005 && abs(p.y - y) < 0.005 }
        check("Klick kommt an der richtigen Stelle an", e.count == 5 && e[0].0 == .down && e[1].0 == .up && near(e[0].1, 0.25, 0.2))
        check("Ziehen wird zum Wischen", e.count == 5 && e[3].0 == .move && near(e[3].1, 0.5, 0.4) && e[4].0 == .up)
        usleep(500_000)
        let r = meter.run(on: demo, rounds: 10)
        print(LatencyMeter.report(r, fps: meter.fps()))
        let median = r.values.sorted().dropFirst(r.values.count / 2).first ?? 0
        // Die Demo zeigt schon das Aufsetzen (15 ms vor Messbeginn): 50 - 15 ms, plus höchstens etwa zwei Bilder.
        check("Messung passt zur bekannten Verzögerung (35 bis 70 ms)", r.misses == 0 && (34...70).contains(median))
        exit(ok ? 0 : 1)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { source?.stop() }
}

setbuf(stdout, nil)
signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu()
sub.addItem(withTitle: "Phone Mirror beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let delegate = AppDelegate()
for (title, action, key) in [("Home-Bildschirm", #selector(AppDelegate.home), "1"), ("App-Umschalter", #selector(AppDelegate.appSwitcher), "2"),
    ("Originalgröße", #selector(AppDelegate.actualSize), "0"), ("Größer", #selector(AppDelegate.larger), "+"), ("Kleiner", #selector(AppDelegate.smaller), "-")] {
    sub.addItem(withTitle: title, action: action, keyEquivalent: key).target = delegate
}
delegate.floatingItem.target = delegate
sub.addItem(delegate.floatingItem)
item.submenu = sub; menu.addItem(item); app.mainMenu = menu
app.delegate = delegate
app.run()
