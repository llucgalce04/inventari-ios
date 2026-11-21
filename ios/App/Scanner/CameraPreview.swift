import AVFoundation
import SwiftUI
import UIKit

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onLayout: ((PreviewView) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(self)
    }
}

/// Vista previa de la cámara. `roi` = tamaño del recuadro de lectura en fracción del ancho/alto.
struct CameraPreview: UIViewRepresentable {
    let scanner: ScannerController
    let roi: CGSize

    func makeCoordinator() -> Coordinator { Coordinator(scanner: scanner, roi: roi) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = scanner.session
        view.previewLayer.videoGravity = .resizeAspectFill
        let coordinator = context.coordinator
        view.onLayout = { coordinator.updateROI($0, force: false) }
        coordinator.attach(view)
        view.addGestureRecognizer(UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:))))
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class Coordinator: NSObject {
        let scanner: ScannerController
        let roi: CGSize
        private weak var view: PreviewView?
        private var observer: NSObjectProtocol?
        private var lastBounds = CGRect.zero

        init(scanner: ScannerController, roi: CGSize) {
            self.scanner = scanner
            self.roi = roi
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func attach(_ view: PreviewView) {
            self.view = view
            // La conversión de coordenadas solo es fiable con la sesión en marcha.
            observer = NotificationCenter.default.addObserver(forName: .AVCaptureSessionDidStartRunning,
                                                              object: scanner.session, queue: .main) { [weak self] _ in
                guard let self, let view = self.view else { return }
                self.updateROI(view, force: true)
            }
        }

        /// Solo cuando cambia el tamaño de la vista (o al arrancar la cámara), no en cada redibujado.
        func updateROI(_ view: PreviewView, force: Bool = false) {
            let b = view.bounds
            guard b.width > 0, b.height > 0, force || b != lastBounds else { return }
            lastBounds = b
            let rect = CGRect(x: b.width * (1 - roi.width) / 2, y: b.height * (1 - roi.height) / 2,
                              width: b.width * roi.width, height: b.height * roi.height)
            scanner.updateRegionOfInterest(layer: view.previewLayer, rect: rect)
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let point = view.previewLayer.captureDevicePointConverted(fromLayerPoint: gesture.location(in: view))
            scanner.focus(at: point)
        }
    }
}
