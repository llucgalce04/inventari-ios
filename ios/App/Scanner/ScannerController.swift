import AVFoundation
import Combine
import UIKit
import Vision

/// Cámara + dos motores de lectura en paralelo:
///  1. AVCaptureMetadataOutput (el lector nativo de iOS, muy rápido con EAN/UPC)
///  2. Vision VNDetectBarcodesRequest (modelo de Apple, mejor con códigos curvados, dañados o con reflejos)
/// Una lectura solo se acepta cuando ScanConsensus la ha visto igual varias veces y, si es EAN/UPC,
/// con el dígito de control correcto.
final class ScannerController: NSObject, ObservableObject {
    enum State { case idle, running, denied, unavailable }

    @Published private(set) var state: State = .idle
    @Published private(set) var torchOn = false
    @Published private(set) var hasTorch = false

    let session = AVCaptureSession()
    /// Se llama en el hilo principal con el código aceptado.
    var onScan: ((String) -> Void)?

    private let sessionQueue = DispatchQueue(label: "inventari.camera.session")
    private let detectQueue = DispatchQueue(label: "inventari.camera.detect", qos: .userInitiated)
    private let metadataOutput = AVCaptureMetadataOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var configured = false
    private var wantRunning = false

    // Solo se tocan en detectQueue
    private var consensus = ScanConsensus()
    private var paused = false
    private var pauseOnAccept = true
    private var frameCounter = 0
    private var visionROI = CGRect(x: 0, y: 0, width: 1, height: 1)
    private lazy var barcodeRequest: VNDetectBarcodesRequest = {
        let r = VNDetectBarcodesRequest()
        r.symbologies = [.ean13, .ean8, .upce, .code128, .code39, .code93]
        return r
    }()

    // MARK: - Ciclo de vida

    func start() {
        wantRunning = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted { self.startSession() } else { self.state = .denied }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        wantRunning = false
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async {
                self.torchOn = false
                if self.state == .running { self.state = .idle }
            }
        }
    }

    private func startSession() {
        sessionQueue.async {
            if !self.configured { self.configure() }
            guard self.configured else {
                DispatchQueue.main.async { self.state = .unavailable }
                return
            }
            guard self.wantRunning else { return }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.state = .running }
        }
    }

    private func configure() {
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: dev) else { return }
        session.beginConfiguration()
        guard session.canAddInput(input) else { session.commitConfiguration(); return }
        session.addInput(input)
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high

        guard session.canAddOutput(metadataOutput) else { session.commitConfiguration(); return }
        session.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: detectQueue)
        let wanted: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce, .code128, .code39, .code93]
        metadataOutput.metadataObjectTypes = wanted.filter { metadataOutput.availableMetadataObjectTypes.contains($0) }

        if session.canAddOutput(videoOutput) {
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            videoOutput.setSampleBufferDelegate(self, queue: detectQueue)
            session.addOutput(videoOutput)
        }
        session.commitConfiguration()

        device = dev
        tune(dev)
        let torch = dev.hasTorch
        DispatchQueue.main.async { self.hasTorch = torch }
        configured = true
    }

    /// Enfoque continuo de cerca y zoom calculado con la distancia mínima de enfoque del iPhone
    /// (método de Apple: así el código sale nítido aunque el teléfono no se acerque demasiado).
    private func tune(_ dev: AVCaptureDevice) {
        do {
            try dev.lockForConfiguration()
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isAutoFocusRangeRestrictionSupported { dev.autoFocusRangeRestriction = .near }
            if dev.isSmoothAutoFocusSupported { dev.isSmoothAutoFocusEnabled = false }
            if dev.isFocusPointOfInterestSupported { dev.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5) }
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            if dev.isExposurePointOfInterestSupported { dev.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5) }
            dev.videoZoomFactor = Self.idealZoom(for: dev)
            dev.unlockForConfiguration()
        } catch {}
    }

    static func idealZoom(for dev: AVCaptureDevice) -> CGFloat {
        let minFocus = Float(dev.minimumFocusDistance)           // mm, -1 si no se sabe
        guard minFocus > 0 else { return 1 }
        let dims = CMVideoFormatDescriptionGetDimensions(dev.activeFormat.formatDescription)
        guard dims.width > 0, dims.height > 0 else { return 1 }
        let hFov = dev.activeFormat.videoFieldOfView * .pi / 180
        // en vertical, el ancho del código va a lo largo del lado corto del sensor
        let shortFov = 2 * atan(tan(hFov / 2) * Float(dims.height) / Float(dims.width))
        let framedWidth: Float = 60                              // código de ~30 mm ocupando ~la mitad del encuadre
        let distance = framedWidth / (2 * tan(shortFov / 2))
        guard distance < minFocus else { return 1 }
        let zoom = CGFloat(minFocus / distance)
        return min(max(zoom, 1), min(dev.activeFormat.videoMaxZoomFactor, 3))
    }

    // MARK: - Controles

    func setTorch(_ on: Bool) {
        sessionQueue.async {
            guard let d = self.device, d.hasTorch, d.isTorchAvailable else { return }
            do {
                try d.lockForConfiguration()
                d.torchMode = on ? .on : .off
                d.unlockForConfiguration()
                DispatchQueue.main.async { self.torchOn = on }
            } catch {}
        }
    }

    /// Tocar la imagen enfoca en ese punto; a los 2 s vuelve al enfoque continuo en el centro.
    func focus(at point: CGPoint) {
        sessionQueue.async {
            guard let d = self.device else { return }
            do {
                try d.lockForConfiguration()
                if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point }
                if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }
                if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point }
                if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                d.unlockForConfiguration()
            } catch {}
            self.sessionQueue.asyncAfter(deadline: .now() + 2) {
                guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
                if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5) }
                if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                d.unlockForConfiguration()
            }
        }
    }

    /// Mientras se pide la cantidad no se lee nada.
    func pause() { detectQueue.async { self.paused = true } }

    /// Reanuda. El último código aceptado no se vuelve a contar hasta que salga del encuadre.
    func resume() {
        detectQueue.async {
            self.paused = false
            self.consensus.holdLast(now: CACurrentMediaTime())
        }
    }

    /// En modo «sumar 1» la lectura sigue sin pausa tras cada código.
    func setPauseOnAccept(_ value: Bool) { detectQueue.async { self.pauseOnAccept = value } }

    /// Zona de lectura: el recuadro dibujado en pantalla, en coordenadas de la capa de vista previa.
    func updateRegionOfInterest(layer: AVCaptureVideoPreviewLayer, rect: CGRect) {
        let meta = layer.metadataOutputRectConverted(fromLayerRect: rect)
        guard meta.width.isFinite, meta.height.isFinite, meta.width > 0, meta.height > 0 else { return }
        let roi = meta.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !roi.isNull, roi.width > 0, roi.height > 0 else { return }
        sessionQueue.async { self.metadataOutput.rectOfInterest = roi }
        // Vision trabaja con la imagen girada a vertical (.right) y origen abajo-izquierda.
        let v = CGRect(x: 1 - roi.maxY, y: 1 - roi.maxX, width: roi.height, height: roi.width)
            .insetBy(dx: -0.06, dy: -0.06)                       // margen para la zona blanca del código
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        detectQueue.async { self.visionROI = v }
    }

    // MARK: - Lecturas (detectQueue)

    fileprivate func handle(_ raw: String, symbology: String, now: CFTimeInterval) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Barcode.plausible(value, symbology: symbology),
              let accepted = consensus.add(value, now: now) else { return }
        if pauseOnAccept { paused = true }
        DispatchQueue.main.async { self.onScan?(accepted) }
    }
}

extension ScannerController: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !paused else { return }
        let now = CACurrentMediaTime()
        for case let code as AVMetadataMachineReadableCodeObject in metadataObjects {
            guard !paused, let value = code.stringValue, !value.isEmpty else { continue }
            handle(value, symbology: code.type.rawValue, now: now)
        }
    }
}

extension ScannerController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard !paused else { return }
        frameCounter += 1
        guard frameCounter % 2 == 0, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = barcodeRequest
        request.regionOfInterest = visionROI
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        do { try handler.perform([request]) } catch { return }
        let now = CACurrentMediaTime()
        for observation in request.results ?? [] {
            guard !paused, observation.confidence >= 0.5, let value = observation.payloadStringValue, !value.isEmpty else { continue }
            handle(value, symbology: observation.symbology.rawValue, now: now)
        }
    }
}

/// Filtro anti-errores: un código se acepta cuando se ha leído igual al menos 2 veces en medio segundo
/// (ya sea por los dos motores a la vez o en fotogramas seguidos) y ninguna otra lectura le hace sombra.
/// Tras aceptarlo, ese mismo código no se repite mientras siga a la vista.
struct ScanConsensus {
    private var hits: [(key: String, raw: String, time: CFTimeInterval)] = []
    private var lastKey: String?
    private var lastSeen: CFTimeInterval = 0

    var window: CFTimeInterval = 0.5
    var required = 2
    var rearm: CFTimeInterval = 0.7

    mutating func add(_ raw: String, now: CFTimeInterval) -> String? {
        let key = Self.key(raw)
        if key == lastKey {
            if now - lastSeen < rearm { lastSeen = now; return nil }
            lastKey = nil
        }
        hits.append((key, raw, now))
        hits.removeAll { now - $0.time > window }
        let same = hits.filter { $0.key == key }.count
        guard same >= required, same > hits.count - same else { return nil }
        hits.removeAll()
        lastKey = key
        lastSeen = now
        return raw
    }

    mutating func holdLast(now: CFTimeInterval) {
        hits.removeAll()
        if lastKey != nil { lastSeen = now }
    }

    static func key(_ s: String) -> String {
        s.allSatisfy({ $0.isASCII && $0.isNumber }) ? String(s.drop { $0 == "0" }) : s
    }
}
