@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import UIKit

@MainActor @Observable
final class CameraModel {
    enum Access { case unknown, granted, denied }
    private(set) var access = Access.unknown
    private(set) var isTorchOn = false
    private(set) var hasTorch = false

    @ObservationIgnored let previewLayer = AVCaptureVideoPreviewLayer()
    @ObservationIgnored private let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCapturePhotoOutput()
    /// Frames for live mode; its connection stays off otherwise.
    @ObservationIgnored private let video = AVCaptureVideoDataOutput()
    @ObservationIgnored private let frames = FrameReceiver()
    @ObservationIgnored private let queue = DispatchQueue(label: "yomu.camera")
    @ObservationIgnored private var device: AVCaptureDevice?
    /// The latest session start; true once the camera is running.
    @ObservationIgnored private var starting: Task<Bool, Never>?
    @ObservationIgnored private var inFlight: PhotoReceiver?
    @ObservationIgnored private var isPreparingShot = false

    /// Always false in the Simulator.
    private(set) var hasCamera = false

    /// Returns once the preview is running.
    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { access = .denied; return }
        if device == nil, let camera = await configure() {
            previewLayer.videoGravity = .resizeAspectFill
            previewLayer.session = session
            previewLayer.connection?.videoRotationAngle = 90
            device = camera
            hasCamera = true
            hasTorch = camera.hasTorch
        }
        access = .granted
        resume()
        _ = await starting?.value
    }

    /// Session setup takes a while, so it stays off the main thread.
    private func configure() async -> AVCaptureDevice? {
        await withCheckedContinuation { [session, output, video, frames, queue] continuation in
            queue.async { continuation.resume(returning: Self.configure(session, output, video, frames)) }
        }
    }

    nonisolated private static func configure(_ session: AVCaptureSession, _ output: AVCapturePhotoOutput,
                                              _ video: AVCaptureVideoDataOutput, _ frames: FrameReceiver) -> AVCaptureDevice? {
        // One lens only. The multi-lens cameras swap to the ultra-wide up close, which makes the
        // picture jump and refocus just as the page comes into view.
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera) else { return nil }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .balanced
        if session.canAddOutput(video) {
            session.addOutput(video)
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(frames, queue: frames.queue)
            if let connection = video.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                connection.isEnabled = false
            }
        }
        session.commitConfiguration()
        output.connection(with: .video)?.videoRotationAngle = 90
        output.setPreparedPhotoSettingsArray([photoSettings(for: output)])

        if (try? camera.lockForConfiguration()) != nil {
            camera.videoZoomFactor = min(readingZoom(for: camera), camera.activeFormat.videoMaxZoomFactor)
            if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            camera.unlockForConfiguration()
        }
        return camera
    }

    /// Zoom at which a paperback page fills the screen from a distance the lens can focus at.
    /// Without it people move in closer than that to fill the frame, and the print blurs.
    nonisolated private static func readingZoom(for camera: AVCaptureDevice) -> CGFloat {
        guard camera.minimumFocusDistance > 0 else { return 1.3 }
        let distance = Double(camera.minimumFocusDistance) * 1.15   // millimetres, with a little margin
        let fieldOfView = Double(camera.activeFormat.videoFieldOfView) * .pi / 180
        // The field of view runs along the screen's height; a phone shows about 0.46 of that across.
        let visibleWidth = 2 * distance * tan(fieldOfView / 2) * 0.46
        let pageWidth = 120.0
        return min(max(visibleWidth / pageWidth, 1), 2)
    }

    /// Uncompressed when possible: encoding a photo only to decode it again wastes time.
    nonisolated private static func photoSettings(for output: AVCapturePhotoOutput) -> AVCapturePhotoSettings {
        let bgra = kCVPixelFormatType_32BGRA
        let settings = output.availablePhotoPixelFormatTypes.contains(bgra)
            ? AVCapturePhotoSettings(format: [kCVPixelBufferPixelFormatTypeKey as String: bgra])
            : AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .balanced
        return settings
    }

    func resume() {
        guard device != nil else { return }
        previewLayer.connection?.isEnabled = true
        starting = Task { [session, queue] in
            await withCheckedContinuation { continuation in
                queue.async {
                    if !session.isRunning { session.startRunning() }
                    continuation.resume(returning: session.isRunning)
                }
            }
        }
    }

    func pause() {
        isTorchOn = false
        starting = nil
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    /// Freezes the preview at once, then returns the full-resolution photo. Nothing touches disk.
    /// If the camera is still starting (just after closing a page), the shot waits for it.
    func capture() async -> CGImage? {
        guard inFlight == nil, !isPreparingShot, let starting, await starting.value,
              inFlight == nil, !isPreparingShot else { return nil }
        isPreparingShot = true
        await waitForFocus()
        isPreparingShot = false
        guard session.isRunning, output.connection(with: .video)?.isActive == true else { return nil }
        let image = await withCheckedContinuation { continuation in
            let receiver = PhotoReceiver { continuation.resume(returning: $0) }
            inFlight = receiver
            output.capturePhoto(with: Self.photoSettings(for: output), delegate: receiver)
            previewLayer.connection?.isEnabled = false
        }
        inFlight = nil
        if image == nil { resume() }
        return image
    }

    /// A shot taken mid-focus is blurry; give the lens a moment, but never hold the shutter long.
    private func waitForFocus() async {
        let deadline = ContinuousClock.now + .milliseconds(400)
        while device?.isAdjustingFocus == true, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// Upright frames until the consumer stops listening. Only the newest is kept.
    func liveFrames() -> AsyncStream<LiveFrame> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = frames.start(continuation)
            queue.async { [video] in video.connection(with: .video)?.isEnabled = true }
            continuation.onTermination = { [frames, queue, video] _ in
                // Skip if a newer listener has already taken over.
                guard frames.stop(id) else { return }
                queue.async { if !frames.isActive { video.connection(with: .video)?.isEnabled = false } }
            }
        }
    }

    func toggleTorch() {
        adjust { [self] camera in
            guard camera.hasTorch, camera.isTorchAvailable else { return }
            camera.torchMode = isTorchOn ? .off : .on
            isTorchOn.toggle()
        }
    }

    func focus(at layerPoint: CGPoint) {
        let point = previewLayer.captureDevicePointConverted(fromLayerPoint: layerPoint)
        adjust { camera in
            if camera.isFocusPointOfInterestSupported {
                camera.focusPointOfInterest = point
                camera.focusMode = .continuousAutoFocus
            }
            if camera.isExposurePointOfInterestSupported {
                camera.exposurePointOfInterest = point
                camera.exposureMode = .continuousAutoExposure
            }
        }
    }

    private func adjust(_ change: (AVCaptureDevice) -> Void) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        change(device)
        device.unlockForConfiguration()
    }
}

private final class FrameReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "yomu.frames", qos: .userInteractive)
    private let lock = NSLock()
    private var listener: (id: Int, continuation: AsyncStream<LiveFrame>.Continuation)?
    private var count = 0

    var isActive: Bool { lock.withLock { listener != nil } }

    func start(_ continuation: AsyncStream<LiveFrame>.Continuation) -> Int {
        lock.withLock {
            count += 1
            listener = (count, continuation)
            return count
        }
    }

    func stop(_ id: Int) -> Bool {
        lock.withLock {
            guard listener?.id == id else { return false }
            listener = nil
            return true
        }
    }

    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                                   from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.withLock { listener }?.continuation.yield(LiveFrame(buffer: buffer))
    }
}

private final class PhotoReceiver: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private var completion: ((CGImage?) -> Void)?
    init(completion: @escaping (CGImage?) -> Void) { self.completion = completion }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                                 error: (any Error)?) {
        finish(error == nil ? Self.uprightImage(photo) : nil)
    }

    /// Always called last, so a capture that never produced a photo still completes.
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput,
                                 didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        finish(nil)
    }

    private func finish(_ image: CGImage?) {
        completion?(image)
        completion = nil
    }

    nonisolated private static let renderer = CIContext(options: [.cacheIntermediates: false])

    /// Bakes in the photo's rotation so image pixels and OCR coordinates agree.
    nonisolated private static func uprightImage(_ photo: AVCapturePhoto) -> CGImage? {
        guard let sensor = photo.cgImageRepresentation() else { return nil }
        let raw = photo.metadata[kCGImagePropertyOrientation as String] as? UInt32 ?? 1
        guard let orientation = CGImagePropertyOrientation(rawValue: raw), orientation != .up else { return sensor }
        let upright = CIImage(cgImage: sensor).oriented(orientation)
        return renderer.createCGImage(upright, from: upright.extent, format: .BGRA8,
                                      colorSpace: sensor.colorSpace ?? CGColorSpaceCreateDeviceRGB())
    }
}
