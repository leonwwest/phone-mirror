import AppKit
import AVFoundation

/// Zeigt das Livebild und macht aus Maus und Trackpad Berührungen.
final class PhoneView: NSView {
    weak var sink: TouchSink?
    var onSize: ((CGSize) -> Void)?
    private let video = AVSampleBufferDisplayLayer()
    private let label = NSTextField(labelWithString: "")
    private var buffer = CGSize.zero, crop = CGRect.zero
    private var touching = false
    private var scrollPoint: CGPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        video.videoGravity = .resize
        layer?.addSublayer(video)
        label.textColor = .white; label.alignment = .center
        label.maximumNumberOfLines = 4; label.lineBreakMode = .byWordWrapping
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func show(status: String) { label.stringValue = status; label.isHidden = status.isEmpty; needsLayout = true }

    /// Von jedem Thread aufrufbar; das Bild wird sofort angezeigt, nichts wird gepuffert.
    func show(_ pb: CVPixelBuffer, crop: CGRect) {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sb)
        guard let sb else { return }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let renderer = video.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sb)
        let size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        DispatchQueue.main.async {
            guard size != self.buffer || crop != self.crop else { return }
            self.buffer = size; self.crop = crop
            self.show(status: "")
            self.onSize?(crop.size)
            self.needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.cornerRadius = min(bounds.width, bounds.height) * 0.14
        if crop.width > 0 {
            let sx = bounds.width / crop.width, sy = bounds.height / crop.height
            video.frame = CGRect(x: -crop.minX * sx, y: -(buffer.height - crop.maxY) * sy,
                                 width: buffer.width * sx, height: buffer.height * sy)
        }
        CATransaction.commit()
        label.frame = CGRect(x: 24, y: bounds.midY - 40, width: bounds.width - 48, height: 80)
    }

    func normalized(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x / bounds.width, 0), 1), y: min(max(1 - p.y / bounds.height, 0), 1))
    }
    private func point(_ e: NSEvent) -> CGPoint { normalized(convert(e.locationInWindow, from: nil)) }

    override func mouseDown(with e: NSEvent) { touching = true; sink?.touch(.down, at: point(e)) }
    override func mouseDragged(with e: NSEvent) { if touching { sink?.touch(.move, at: point(e)) } }
    override func mouseUp(with e: NSEvent) { if touching { touching = false; sink?.touch(.up, at: point(e)) } }

    // Zwei-Finger-Scrollen wird zu einem ziehenden Finger. Den Nachlauf rechnet das iPhone selbst.
    override func scrollWheel(with e: NSEvent) {
        guard e.momentumPhase == [], !touching else { return }
        if e.phase == .began { let p = point(e); scrollPoint = p; sink?.touch(.down, at: p) }
        if e.phase == .changed, var p = scrollPoint {
            p.x = min(max(p.x + e.scrollingDeltaX / bounds.width, 0.01), 0.99)
            p.y = min(max(p.y + e.scrollingDeltaY / bounds.height, 0.03), 0.97)
            scrollPoint = p; sink?.touch(.move, at: p)
        }
        if e.phase == .ended || e.phase == .cancelled, let p = scrollPoint { scrollPoint = nil; sink?.touch(.up, at: p) }
    }
}
