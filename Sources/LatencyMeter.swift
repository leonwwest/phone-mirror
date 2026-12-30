import CoreVideo
import Foundation

/// Misst die Zeit von einer gesendeten Berührung bis zum ersten sichtbar veränderten, dekodierten Bild.
/// Nicht enthalten: die Zeit bis das Bild auf dem Mac-Display leuchtet (etwa ein bis zwei Bildwechsel).
final class LatencyMeter {
    private let lock = NSLock()
    private var last: [UInt8] = []
    private var baseline: [UInt8]?
    private var sentAt = 0.0
    private var result: Double?
    private var arrivals: [Double] = []
    private var changedAt = 0.0
    private(set) var restless = 0
    private var framesInWindow = 0, biggest = 0.0
    private(set) var journal: [String] = []
    // Aufteilung: Ankunft des ersten deutlich größeren Bildes im Netz (nur mit --probe).
    private var frameBytes = 0, frameStamp: UInt32 = 0
    private var stillSizes: [Int] = []
    private var packetArrival: Double?
    private var limit = Int.max
    private var frameStart = 0.0, fastest = Double.infinity, frameExtra = 0.0
    private var stamps: [(Double, UInt32)] = []
    private var rows: [String] = []
    private var phoneSide: [Double] = [], macSide: [Double] = []

    func packet(timestamp: UInt32, bytes: Int, last: Bool) {
        lock.lock(); defer { lock.unlock() }
        if timestamp != frameStamp {
            frameStamp = timestamp; frameBytes = 0; frameStart = nowMs()
            // RTP-Uhr 24 kHz (gemessen): Abweichung vom schnellsten Bild = zusätzliche Wartezeit im iPhone oder Netz.
            let offset = frameStart - Double(timestamp) / 24
            fastest = min(fastest, offset); frameExtra = offset - fastest
            stamps.append((frameStart, timestamp)); if stamps.count > 400 { stamps.removeFirst(200) }
        }
        frameBytes += bytes
        guard last else { return }
        if baseline != nil {
            if packetArrival == nil, frameBytes > limit {
                packetArrival = nowMs()
                rows.append(String(format: "erstes Paket %.0f ms, Senden dauert %.0f ms, %d KB, Rückstand %.0f ms", frameStart - sentAt, nowMs() - frameStart, frameBytes / 1000, frameExtra))
            }
        } else {
            stillSizes.append(frameBytes)
            if stillSizes.count > 12 { stillSizes.removeFirst() }
        }
    }

    func details() -> String {
        lock.lock(); defer { lock.unlock() }
        let light = last.isEmpty ? 0 : last.reduce(0) { $0 + Int($1) } / last.count
        func median(_ v: [Double]) -> String { v.isEmpty ? "-" : String(format: "%.0f ms", v.sorted()[v.count / 2]) }
        var out = rows.joined(separator: "\n")
        if let a = stamps.first, let b = stamps.last, b.0 > a.0 {
            let steps = zip(stamps, stamps.dropFirst()).map { Double($1.1 &- $0.1) / 24 }.sorted()
            out += String(format: "\nRTP-Uhr %.1f kHz, Bildabstand Median %.0f ms, p90 %.0f ms\n", Double(b.1 &- a.1) / (b.0 - a.0), steps[steps.count / 2], steps[steps.count * 9 / 10])
        }
        return out + "Helligkeit \(light)/255. Bis Ankunft im Netz: \(median(phoneSide)), danach Puffer und Dekodieren: \(median(macSide)) (\(macSide.count) Werte)"
    }
    let threshold = 1.5   // mittlere Helligkeitsänderung (0...255)

    func frame(_ pb: CVPixelBuffer) {
        let arrived = nowMs()
        let sample = Self.sample(pb)
        lock.lock(); defer { lock.unlock() }
        arrivals.append(arrived)
        if arrivals.count > 600 { arrivals.removeFirst(300) }
        if Self.difference(last, sample) > 0.3 { changedAt = arrived }
        last = sample
        if let baseline { framesInWindow += 1; biggest = max(biggest, Self.difference(baseline, sample)) }
        if let baseline, result == nil, Self.difference(baseline, sample) > threshold { result = arrived - sentAt }
    }

    var hasFrame: Bool { lock.lock(); defer { lock.unlock() }; return !last.isEmpty }
    func arm() { lock.lock(); baseline = last; result = nil; framesInWindow = 0; biggest = 0; packetArrival = nil; limit = (stillSizes.max() ?? 0) * 2 + 1500; sentAt = nowMs(); lock.unlock() }
    func take() -> Double? {
        lock.lock(); defer { baseline = nil; stillSizes = []; lock.unlock() }
        journal.append(String(format: "%@ (%d Bilder, größte Änderung %.2f)", result.map { String(format: "%.0f ms", $0) } ?? "KEINE", framesInWindow, biggest))
        if let result, let packetArrival, packetArrival - sentAt <= result {
            phoneSide.append(packetArrival - sentAt); macSide.append(result - (packetArrival - sentAt))
        }
        return result
    }
    func fps() -> Double {
        lock.lock(); defer { lock.unlock() }
        guard let newest = arrivals.last else { return 0 }
        return Double(arrivals.filter { newest - $0 < 1000 }.count)
    }

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
    }

    private static func sample(_ pb: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let planar = CVPixelBufferIsPlanar(pb)
        guard let raw = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb) else { return [] }
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb)
        let format = CVPixelBufferGetPixelFormatType(pb)
        let step = planar ? 1 : (format == kCVPixelFormatType_422YpCbCr8 ? 2 : 4)
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let p = raw.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](); out.reserveCapacity(48 * 96)
        for y in 0..<96 { for x in 0..<48 {
            out.append(p[(y * h / 96) * stride + (x * w / 48) * step + (planar ? 0 : 1)])
        } }
        return out
    }

    /// Schiebt den Inhalt mehrfach kurz an und wieder zurück; löst keine Taps aus.
    /// Wartet, bis das Bild 250 ms stillsteht; sonst würde fremde Bewegung als Reaktion zählen.
    private func waitUntilStill() -> Bool {
        let end = nowMs() + 2500
        while nowMs() < end {
            lock.lock(); let quiet = nowMs() - changedAt > 250; lock.unlock()
            if quiet { return true }
            usleep(10_000)
        }
        return false
    }

    func run(on sink: TouchSink, rounds: Int) -> (values: [Double], misses: Int) {
        var values: [Double] = [], misses = 0
        for _ in 0..<rounds {
            guard waitUntilStill() else { restless += 1; continue }
            sink.touch(.down, at: CGPoint(x: 0.4, y: 0.5))
            usleep(15_000)
            // Ab hier zählt die Zeit: die erste Bewegung verschiebt das Bild.
            arm()
            // Der erste Schritt ist groß, weil iOS Bewegungen unter etwa 10 Punkten ignoriert.
            for i in 1...10 { sink.touch(.move, at: CGPoint(x: 0.47 + 0.011 * Double(i), y: 0.5)); usleep(16_000) }
            usleep(200_000)
            if let v = take() { values.append(v) } else { misses += 1 }
            for i in 1...12 { sink.touch(.move, at: CGPoint(x: 0.58 - 0.015 * Double(i), y: 0.5)); usleep(16_000) }
            usleep(250_000)   // ohne Schwung loslassen, sonst blättert das iPhone um
            sink.touch(.up, at: CGPoint(x: 0.4, y: 0.5))
            usleep(150_000)
        }
        return (values, misses)
    }

    /// Vergleicht beide Touch-Wege abwechselnd: aus dem Stand und bei schon laufender Geste.
    func compare(_ link: PhoneLink, rounds: Int) -> String {
        var all: [String: [Double]] = [:], missed: [String: Int] = [:]
        func step(_ name: String, to x: Double) {
            arm()
            link.touch(.move, at: CGPoint(x: x, y: 0.5))
            usleep(330_000)
            if let v = take() { all[name, default: []].append(v) } else { missed[name, default: 0] += 1 }
        }
        for i in 0..<rounds * 2 {
            link.useDigitizer = i % 2 == 1
            let path = link.useDigitizer ? "Digitizer   " : "UniversalHID"
            guard waitUntilStill() else { restless += 1; continue }
            link.touch(.down, at: CGPoint(x: 0.4, y: 0.5)); usleep(15_000)
            step(path + " Stand", to: 0.52)
            step(path + " Geste", to: 0.62)
            step(path + " Geste", to: 0.52)
            link.touch(.move, at: CGPoint(x: 0.4, y: 0.5)); usleep(120_000)
            link.touch(.up, at: CGPoint(x: 0.4, y: 0.5)); usleep(150_000)
        }
        link.useDigitizer = false
        return Set(all.keys).union(missed.keys).sorted().map { k in
            let v = (all[k] ?? []).sorted()
            return "\(k): Median \(v.isEmpty ? "-" : String(format: "%.0f", v[v.count / 2])) ms, ohne Reaktion \(missed[k] ?? 0) | " + v.map { String(format: "%.0f", $0) }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    static func report(_ r: (values: [Double], misses: Int), fps: Double) -> String {
        let s = r.values.sorted()
        guard !s.isEmpty else { return "Keine Reaktion im Bild gemessen (\(r.misses) Versuche)" }
        return String(format: "Berührung bis Bild: Median %.0f ms, p95 %.0f ms, min %.0f, max %.0f (%d Messungen, %d ohne Reaktion), %.0f Bilder/s",
                      s[s.count / 2], s[min(s.count - 1, Int(Double(s.count) * 0.95))], s[0], s[s.count - 1], s.count, r.misses, fps)
    }
}
