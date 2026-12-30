import AVFoundation
import CoreMediaIO

/// Livebild über Apples öffentliche Bildschirmaufnahme (iPhone per USB-Kabel, Kamera-Freigabe nötig).
final class USBCaptureSource: NSObject, VideoSource, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer, CGRect) -> Void)?
    var onStatus: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "phonemirror.usb")
    private var observer: NSObjectProtocol?
    private var attached = false

    func start() {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var allow: UInt32 = 1
        CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil,
                                  UInt32(MemoryLayout<UInt32>.size), &allow)
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else { self.onStatus?("Kamera-Freigabe fehlt (Systemeinstellungen > Datenschutz)"); return }
                self.observer = NotificationCenter.default.addObserver(
                    forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main
                ) { [weak self] _ in self?.attach() }
                self.onStatus?("iPhone per USB anschließen und entsperren")
                self.attach()
            }
        }
    }

    private func attach() {
        guard !attached else { return }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed, position: .unspecified).devices
        guard let phone = found.first, let input = try? AVCaptureDeviceInput(device: phone) else { return }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else { session.commitConfiguration(); return }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        attached = true
        queue.async { [session] in session.startRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        onFrame?(pb, CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb)))
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        queue.sync { session.stopRunning() }
    }
}
