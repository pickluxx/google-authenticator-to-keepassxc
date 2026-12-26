import AVFoundation
import SwiftUI
import Vision

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var isRunning = false
    @Published var problem: String?
    @Published var devices: [AVCaptureDevice] = []
    @Published var selectedID = ""

    let session = AVCaptureSession()
    var onCode: ((String) -> Void)?
    private let queue = DispatchQueue(label: "camera")

    func start() {
        problem = nil
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard granted else {
                    self.problem = String(localized: "Kein Kamerazugriff. Erlaube ihn unter Systemeinstellungen → Datenschutz & Sicherheit → Kamera.")
                    return
                }
                self.devices = AVCaptureDevice.DiscoverySession(
                    deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
                guard let device = self.devices.first(where: { $0.uniqueID == self.selectedID })
                        ?? AVCaptureDevice.default(for: .video) ?? self.devices.first else {
                    self.problem = String(localized: "Keine Kamera gefunden. Nutze stattdessen Bilder der QR-Codes.")
                    return
                }
                self.selectedID = device.uniqueID
                self.use(device)
            }
        }
    }

    func select(_ id: String) {
        guard id != selectedID, let device = devices.first(where: { $0.uniqueID == id }) else { return }
        selectedID = id
        use(device)
    }

    func stop() {
        isRunning = false
        queue.async { self.session.stopRunning() }
    }

    private func use(_ device: AVCaptureDevice) {
        isRunning = true
        queue.async {
            self.session.beginConfiguration()
            self.session.inputs.forEach(self.session.removeInput)
            var ok = false
            if let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                self.session.addInput(input)
                ok = true
            }
            if self.session.outputs.isEmpty {
                let output = AVCaptureVideoDataOutput()
                output.setSampleBufferDelegate(self, queue: self.queue)
                if self.session.canAddOutput(output) { self.session.addOutput(output) }
            }
            if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
            self.session.commitConfiguration()
            if ok {
                self.session.startRunning()
            } else {
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.problem = String(localized: "Die Kamera lässt sich nicht öffnen.")
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        for code in QRReader.read(VNImageRequestHandler(cvPixelBuffer: pixels)) {
            DispatchQueue.main.async { if self.isRunning { self.onCode?(code) } }
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: NSView {
        let preview: AVCaptureVideoPreviewLayer
        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            super.init(frame: .zero)
            layer = preview
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }
    func updateNSView(_ view: PreviewView, context: Context) {}
}
