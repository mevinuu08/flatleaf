import SwiftUI
import VisionKit
import AVFoundation

/// The system's document scanner: it finds the page live, takes the photo and flattens it.
private struct Finder: UIViewControllerRepresentable {
    let done: (VNDocumentCameraScan?) -> Void, failed: () -> Void
    final class Helper: NSObject, VNDocumentCameraViewControllerDelegate {
        let p: Finder
        init(_ p: Finder) { self.p = p }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith s: VNDocumentCameraScan) { p.done(s) }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { p.done(nil) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError e: Error) { log.error("camera: \(e)"); p.failed() }
    }
    func makeCoordinator() -> Helper { Helper(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController { let c = VNDocumentCameraViewController(); c.delegate = context.coordinator; return c }
    func updateUIViewController(_ c: VNDocumentCameraViewController, context: Context) {}
}

struct CameraScreen: View {
    let into: String?
    @State private var broken = false
    @State private var may = AVCaptureDevice.authorizationStatus(for: .video)
    private let nav = Nav.shared

    var body: some View {
        ZStack {
            Color(hex: 0x15160F).ignoresSafeArea()
            if !VNDocumentCameraViewController.isSupported { notice("This device can't scan with its camera. You can still import photos.") }
            else if broken { notice("The camera could not be started. Another app may be using it. You can still import photos.") }
            else if may == .denied || may == .restricted {
                notice("To scan a page, Flatleaf needs to use the camera. Without it you can still import photos.", "Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            } else if may == .authorized { Finder(done: finish) { broken = true }.ignoresSafeArea() }
        }
        .foregroundStyle(.white).font(.text)
        .task { if VNDocumentCameraViewController.isSupported, may == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video); may = AVCaptureDevice.authorizationStatus(for: .video) } }
    }

    private func finish(_ s: VNDocumentCameraScan?) {
        nav.camera = nil
        guard let s, s.pageCount > 0 else { return }
        let id = Store.shared.scanned(s.pageCount, into: into) { s.imageOfPage(at: $0) }
        if into == nil { nav.go(.doc(id)) }
    }

    private func notice(_ t: String, _ button: String? = nil, act: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 20) {
            HStack { IconBtn(.close, "Close camera") { nav.camera = nil }; Spacer() }.padding(6)
            Spacer()
            Text(t).multilineTextAlignment(.center).padding(.horizontal, 36).frame(maxWidth: 460)
            if let button { Small(button, act: act) }
            Spacer()
        }
    }
}
