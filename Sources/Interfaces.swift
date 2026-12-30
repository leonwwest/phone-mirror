import CoreGraphics
import CoreVideo
import Foundation

/// Liefert Bilder. `crop` ist der Bereich mit dem eigentlichen Bildschirm (Pixel, Ursprung oben links).
protocol VideoSource: AnyObject {
    var onFrame: ((CVPixelBuffer, CGRect) -> Void)? { get set }
    var onStatus: ((String) -> Void)? { get set }
    func start()
    func stop()
}

enum TouchPhase { case down, move, up }

/// Nimmt Berührungen an, Koordinaten 0...1, Ursprung oben links.
protocol TouchSink: AnyObject {
    func touch(_ phase: TouchPhase, at point: CGPoint)
}

func nowMs() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
