import CoreGraphics
import CoreVideo
import Foundation

/// Simuliertes iPhone: 60 Bilder/s, reagiert nach genau `delayMs` auf Berührungen.
/// Damit lassen sich Klicks und Messung ohne Gerät prüfen.
final class DemoPhone: VideoSource, TouchSink {
    var onFrame: ((CVPixelBuffer, CGRect) -> Void)?
    var onStatus: ((String) -> Void)?
    let delayMs: Double
    private(set) var log: [(TouchPhase, CGPoint)] = []
    private let queue = DispatchQueue(label: "phonemirror.demo")
    private var timer: DispatchSourceTimer?
    private var finger: CGPoint?
    private let size = CGSize(width: 660, height: 1434)

    init(delayMs: Double) { self.delayMs = delayMs }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 60)
        t.setEventHandler { [weak self] in self?.render() }
        timer = t
        t.resume()
    }
    func stop() { timer?.cancel() }

    func touch(_ phase: TouchPhase, at p: CGPoint) {
        queue.async { self.log.append((phase, p)) }
        queue.asyncAfter(deadline: .now() + delayMs / 1000) { self.finger = phase == .up ? nil : p }
    }
    func events() -> [(TouchPhase, CGPoint)] { queue.sync { log } }

    private func render() {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let pb = made else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height),
                             bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                             space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            c.setFillColor(CGColor(red: 0.12, green: 0.2, blue: 0.42, alpha: 1))
            c.fill(CGRect(origin: .zero, size: size))
            for row in 0..<6 { for col in 0..<4 {
                c.setFillColor(CGColor(red: 0.3 + 0.1 * Double(row), green: 0.4 + 0.12 * Double(col), blue: 0.75, alpha: 1))
                c.addPath(CGPath(roundedRect: CGRect(x: 50 + col * 148, y: 280 + row * 170, width: 112, height: 112),
                                 cornerWidth: 26, cornerHeight: 26, transform: nil))
                c.fillPath()
            } }
            if let f = finger {
                c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
                c.fillEllipse(in: CGRect(x: f.x * size.width - 90, y: (1 - f.y) * size.height - 90, width: 180, height: 180))
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        onFrame?(pb, CGRect(origin: .zero, size: size))
    }
}
