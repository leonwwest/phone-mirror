import CoreVideo
import Foundation

struct LinkError: Error { let text: String }

/// Verbindet sich über Apples Entwickler-Dienste (CoreDevice) mit dem gekoppelten iPhone, per WLAN oder USB.
/// Bild: AQNativeMirrorSession. Berührungen: das Hilfsprogramm fastinput-helper.
final class PhoneLink: VideoSource, TouchSink {
    var onFrame: ((CVPixelBuffer, CGRect) -> Void)?
    var onStatus: ((String) -> Void)?
    var onPacket: ((UInt32, Int, Bool) -> Void)?
    private let wanted: String?
    private let queue = DispatchQueue(label: "phonemirror.link")
    private let touchQueue = DispatchQueue(label: "phonemirror.touch")
    private var session: AQNativeMirrorSession?
    private var lease: Process?
    private var helper: Process?
    private var toHelper: FileHandle?
    private var edge = false
    /// Zweiter Touch-Weg (CoreDevice-Digitizer statt UniversalHID).
    var useDigitizer = false
    private var stopped = false
    private let lock = NSLock()
    private var ready = false
    private(set) var touchErrors = 0

    init(device: String?) { wanted = device }

    var touchReady: Bool { lock.lock(); defer { lock.unlock() }; return ready }

    func start() { queue.async { self.connect() } }

    func stop() {
        queue.sync {
            stopped = true
            session?.stopAndWait(2)
            closeHelper()
            lease?.terminate()
        }
    }

    // MARK: Verbindung

    private func status(_ s: String) { DispatchQueue.main.async { self.onStatus?(s) } }

    private func connect() {
        guard !stopped else { return }
        do {
            let id = try findPhone()
            startLease(id)
            var attempt = 0
            while true {
                attempt += 1
                do { try openStream(id); break } catch {
                    guard attempt < 6, !stopped else { throw error }
                    Thread.sleep(forTimeInterval: 1.5)
                }
            }
            startHelper(id)
        } catch {
            let text = (error as? LinkError)?.text ?? error.localizedDescription
            print("Verbindung: \(text)")
            retry(text)
        }
    }

    private func retry(_ reason: String) {
        guard !stopped else { return }
        status("\(reason)\nNeuer Versuch …")
        session?.stop(); session = nil
        closeHelper()
        queue.asyncAfter(deadline: .now() + 3) { self.connect() }
    }

    private func devicectl(_ args: [String]) throws -> [String: Any] {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("phonemirror-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: out) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["devicectl"] + args + ["--timeout", "15", "--quiet", "--json-output", out.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard let data = try? Data(contentsOf: out),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any] else { throw LinkError(text: "iPhone nicht erreichbar") }
        return result
    }

    private func findPhone() throws -> String {
        let devices = try devicectl(["list", "devices"])["devices"] as? [[String: Any]] ?? []
        let phones = devices.filter {
            let h = $0["hardwareProperties"] as? [String: Any], c = $0["connectionProperties"] as? [String: Any]
            if let wanted { return wanted == $0["identifier"] as? String || wanted == h?["udid"] as? String }
            return (h?["productType"] as? String)?.hasPrefix("iPhone") == true && h?["reality"] as? String == "physical"
                && c?["pairingState"] as? String == "paired" && c?["tunnelState"] as? String != "unavailable"
        }
        guard let id = phones.first?["identifier"] as? String else { throw LinkError(text: "Kein gekoppeltes iPhone gefunden") }
        return id
    }

    /// Ein ruhender devicectl-Prozess hält den Tunnel offen; er ändert nichts am iPhone und endet spätestens nach 5 Minuten selbst.
    private func startLease(_ id: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["devicectl", "device", "notification", "observe", "--device", id, "--name", "phonemirror-\(UUID().uuidString)",
                       "--session-timeout", "300", "--timeout", "305", "--quiet"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        lease?.terminate()
        lease = p
        queue.asyncAfter(deadline: .now() + 270) { [weak self] in
            guard let self, !self.stopped, self.lease === p else { return }
            self.startLease(id)
        }
    }

    private func openStream(_ id: String) throws {
        let d = try devicectl(["device", "info", "details", "--device", id])
        let c = d["connectionProperties"] as? [String: Any], h = d["hardwareProperties"] as? [String: Any]
        guard let phone = c?["tunnelIPAddress"] as? String, let host = Self.hostEnd(of: phone) else {
            throw LinkError(text: "Tunnel zum iPhone steht noch nicht")
        }
        let s = AQNativeMirrorSession(coreDeviceUUID: id, utun: host.name, hostIP: host.address, deviceIP: phone,
                                      productType: h?["productType"] as? String ?? "")
        s.frameHandler = { [weak self] pb, rect in self?.onFrame?(pb, rect) }
        if let onPacket { s.packetHandler = { onPacket($0, $1, $2) } }
        s.errorHandler = { [weak self, weak s] error in
            guard let self else { return }
            self.queue.async {
                guard let s, self.session === s else { return }
                print("Stream beendet: \(error.localizedDescription)")
                self.retry("Verbindung unterbrochen")
            }
        }
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        s.start { failure = $0; done.signal() }
        done.wait()
        if let failure { throw LinkError(text: failure.localizedDescription) }
        session = s
    }

    /// Das utun-Interface im selben /64-Netz wie das iPhone.
    private static func hostEnd(of phone: String) -> (name: String, address: String)? {
        func bytes(_ s: String) -> [UInt8]? {
            var a = in6_addr()
            return inet_pton(AF_INET6, s, &a) == 1 ? withUnsafeBytes(of: &a) { Array($0) } : nil
        }
        guard let target = bytes(phone) else { return nil }
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }
        for i in sequence(first: head, next: { $0?.pointee.ifa_next }) {
            guard let i, let sa = i.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET6) else { continue }
            let name = String(cString: i.pointee.ifa_name)
            var a = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard name.hasPrefix("utun"), inet_ntop(AF_INET6, &a, &text, socklen_t(text.count)) != nil else { continue }
            let address = String(cString: text)
            if let b = bytes(address), b != target, b[0..<8] == target[0..<8] { return (name, address) }
        }
        return nil
    }

    // MARK: Berührungen

    private func startHelper(_ id: String) {
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/fastinput-helper")
        p.arguments = [id]
        p.standardInput = input; p.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line != "ok" {
                guard let self else { return }
                self.lock.lock()
                if line.hasPrefix("ready") { self.ready = true } else { self.touchErrors += 1 }
                self.lock.unlock()
                if !line.hasPrefix("ready") { print("Touch-Hilfe: \(line)") }
            }
        }
        do { try p.run() } catch { print("Touch-Hilfe startet nicht: \(error.localizedDescription)"); return }
        helper = p
        touchQueue.sync { toHelper = input.fileHandleForWriting }
    }

    private func closeHelper() {
        lock.lock(); ready = false; lock.unlock()
        touchQueue.sync { try? toHelper?.close(); toHelper = nil }
        helper?.terminate(); helper = nil
    }

    private func send(_ line: String) {
        guard touchReady else { return }
        try? toHelper?.write(contentsOf: Data((line + "\n").utf8))
    }

    func touch(_ phase: TouchPhase, at p: CGPoint) {
        touchQueue.async {
            // Wischen vom unteren Rand (Home, App-Umschalter) braucht einen eigenen Befehl.
            if phase == .down { self.edge = p.y >= 0.98 }
            let verb = phase == .down ? "down" : phase == .move ? "move" : "up"
            self.send(String(format: "%@%@ %.5f %.5f", locale: Locale(identifier: "en_US_POSIX"), self.edge ? "edge " : self.useDigitizer ? "digi " : "", verb, p.x, p.y))
        }
    }

    /// Home und App-Umschalter als Wischgeste vom unteren Rand. Die Tasten-Schnittstelle, die fastinput-helper dafür
    /// kennt, gibt es in CoreDevice von Xcode 27.3 nicht mehr (der Helfer stürzt ab): `button` und `hid` nie senden.
    func home() { swipeUp(to: 0.45, steps: 8, holdMs: 0) }
    func appSwitcher() { swipeUp(to: 0.62, steps: 18, holdMs: 450) }

    private func swipeUp(to end: Double, steps: Int, holdMs: UInt32) {
        touchQueue.async {
            func edge(_ verb: String, _ y: Double) { self.send(String(format: "edge %@ 0.5 %.4f", locale: Locale(identifier: "en_US_POSIX"), verb, y)) }
            edge("down", 0.995)
            for i in 1...steps { usleep(12_000); edge("move", 0.995 - (0.995 - end) * Double(i) / Double(steps)) }
            usleep(holdMs * 1000)
            edge("up", end)
        }
    }
}
