import AppKit

/// Leiste über dem iPhone wie bei Apples Mirroring: erscheint nur, wenn die Maus oben ist.
/// Links die Ampelknöpfe, rechts Home-Bildschirm und App-Umschalter.
final class HoverBar: NSView {
    static let height: CGFloat = 38
    var onHome: (() -> Void)?, onSwitcher: (() -> Void)?
    private(set) var shown = false
    private let background = NSVisualEffectView()
    private var lights: [NSButton] = []
    private var tools: [NSButton] = []
    private var overLights = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        alphaValue = 0
        background.material = .titlebar; background.blendingMode = .behindWindow; background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12; background.layer?.cornerCurve = .continuous; background.layer?.masksToBounds = true
        addSubview(background)
        for (kind, action) in [(NSWindow.ButtonType.closeButton, #selector(close)), (.miniaturizeButton, #selector(minimize)), (.zoomButton, #selector(noZoom))] {
            guard let b = NSWindow.standardWindowButton(kind, for: [.titled, .closable, .miniaturizable, .resizable]) else { continue }
            b.target = self; b.action = action
            if kind == .zoomButton { b.isEnabled = false }   // Vollbild gibt es auch im Original nicht
            lights.append(b); addSubview(b)
        }
        for (symbol, tip, action) in [("square.grid.3x3.fill", "Home-Bildschirm", #selector(home)), ("rectangle.on.rectangle", "App-Umschalter", #selector(switcher))] {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
            b.isBordered = false; b.toolTip = tip; b.contentTintColor = .secondaryLabelColor
            tools.append(b); addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { shown ? super.hitTest(p) : nil }

    @objc private func close() { window?.close() }
    @objc private func minimize() { window?.miniaturize(nil) }
    @objc private func noZoom() {}
    @objc private func home() { onHome?() }
    @objc private func switcher() { onSwitcher?() }

    /// AppKit fragt hier, ob die Symbole in den Ampelknöpfen zu sehen sind.
    @objc(_mouseInGroup:) func mouseInGroup(_ b: NSButton) -> Bool { overLights }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: CGRect(x: 0, y: 0, width: 80, height: bounds.height),
                                       options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { overLights = true; lights.forEach { $0.needsDisplay = true } }
    override func mouseExited(with e: NSEvent) { overLights = false; lights.forEach { $0.needsDisplay = true } }

    func set(shown new: Bool) {
        guard new != shown else { return }
        shown = new
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; animator().alphaValue = new ? 1 : 0 }
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        for (i, b) in lights.enumerated() { b.setFrameOrigin(CGPoint(x: 13 + CGFloat(i) * 20, y: (bounds.height - b.frame.height) / 2)) }
        for (i, b) in tools.enumerated() {
            b.frame = CGRect(x: bounds.width - 72 + CGFloat(i) * 32, y: (bounds.height - 26) / 2, width: 28, height: 26)
        }
    }
}
