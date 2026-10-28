import AVFoundation
import CoreImage
import os
import UIKit

/// Errors surfaced by the capture pipeline.
enum CameraError: LocalizedError {
    case cameraUnavailable
    case configurationFailed(String)
    case notAuthorized
    case rawCaptureUnsupported

    var errorDescription: String? {
        switch self {
        case .cameraUnavailable: return "No back wide camera found on this device."
        case .configurationFailed(let reason): return "Camera configuration failed: \(reason)"
        case .notAuthorized: return "Camera access was denied. Enable it in Settings."
        case .rawCaptureUnsupported: return "This device reports no Bayer RAW pixel formats."
        }
    }
}

/// Runs an AVCaptureSession configured for single-exposure Bayer RAW capture.
///
/// Deliberately avoids everything Apple's pipeline does by default: no frame
/// fusion, no Smart HDR, no Deep Fusion, no scene-aware tone mapping. We ask
/// the photo output for a Bayer RAW pixel format and develop the resulting
/// DNG ourselves in `RawDeveloper`.
///
/// Bayer RAW capture rules enforced here (per AVCapturePhotoOutput docs):
/// zoom factor stays at 1.0, photo quality prioritization is .speed, and no
/// Live Photo / depth / segmentation extras are requested.
///
/// `@unchecked Sendable`: mutable state is confined to `sessionQueue` or
/// guarded by `captureInFlight`; the delegate callbacks arrive on AVFoundation's
/// internal queue by contract.
nonisolated final class CameraController: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {

    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let developer = RawDeveloper()
    private let sessionQueue = DispatchQueue(label: "com.averyden.rawshot.session")
    private let logger = Logger(subsystem: "com.averyden.rawshot", category: "camera")

    /// The live session, for the preview layer. Read-only handle.
    var captureSession: AVCaptureSession { session }

    /// Guards one capture at a time (RAW + develop is deliberately heavyweight).
    private let captureInFlight = OSAllocatedUnfairLock(initialState: false)

    /// Called on the main actor when a shot has been developed.
    var onPhotoDeveloped: (@MainActor @Sendable (DevelopedPhoto) -> Void)?
    /// Called on the main actor when capture or development fails.
    var onCaptureError: (@MainActor @Sendable (String) -> Void)?

    // MARK: - Lifecycle

    var isAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// Builds the capture session: wide camera in, photo output out.
    /// Must be called once, before `start()`.
    func configure() throws {
        guard isAuthorized else { throw CameraError.notAuthorized }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraError.cameraUnavailable
        }
        // Fixed 1x only: Bayer RAW requires videoZoomFactor == 1.0, and the
        // "2x" on newer phones is a crop that only exists inside Apple's
        // processing pipeline anyway.
        do {
            try device.lockForConfiguration()
            device.focusMode = .continuousAutoFocus
            device.unlockForConfiguration()
        } catch {
            logger.error("could not lock device for configuration: \(error.localizedDescription, privacy: .public)")
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw CameraError.configurationFailed("device input: \(error.localizedDescription)")
        }
        guard session.canAddInput(input) else {
            throw CameraError.configurationFailed("could not add camera input")
        }
        session.addInput(input)

        guard session.canAddOutput(photoOutput) else {
            throw CameraError.configurationFailed("could not add photo output")
        }
        session.addOutput(photoOutput)

        // Bayer RAW wants the fastest lane; heavier prioritizations imply
        // Apple's own processing chain.
        photoOutput.maxPhotoQualityPrioritization = .speed

        // AVCapturePhotoOutput bakes orientation into EXIF tags; 90° = portrait.
        if let connection = photoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }

        logger.info("configured: raw formats available = \(self.photoOutput.availableRawPhotoPixelFormatTypes.count)")
    }

    /// Starts the session off the main thread.
    func start() {
        sessionQueue.async { [self] in
            if rawPixelFormat() == nil {
                Task { @MainActor [onCaptureError] in
                    onCaptureError?(CameraError.rawCaptureUnsupported.errorDescription ?? "RAW unsupported")
                }
                return
            }
            session.startRunning()
            logger.info("session running")
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    // MARK: - Capture

    /// Fires a single-exposure RAW capture.
    /// Returns `false` (and does nothing) if a capture is already in flight.
    @discardableResult
    func capturePhoto() -> Bool {
        let mayCapture = captureInFlight.withLock { inFlight -> Bool in
            if inFlight { return false }
            inFlight = true
            return true
        }
        guard mayCapture else {
            logger.info("capture ignored, one already in flight")
            return false
        }

        sessionQueue.async { [self] in
            guard let pixelFormat = rawPixelFormat() else {
                fail(CameraError.rawCaptureUnsupported.localizedDescription)
                return
            }
            // RAW-only request: no processed image from Apple at all.
            let settings = AVCapturePhotoSettings(
                rawPixelFormatType: pixelFormat,
                rawFileType: .dng,
                processedFormat: nil,
                processedFileType: nil
            )
            // Required for Bayer RAW captures.
            settings.photoQualityPrioritization = .speed
            settings.flashMode = .off

            photoOutput.capturePhoto(with: settings, delegate: self)
        }

        return true
    }

    /// Picks a Bayer RAW format if the sensor offers one, else any RAW.
    private func rawPixelFormat() -> OSType? {
        let formats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayer = formats.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        return bayer ?? formats.first
    }

    private func fail(_ message: String) {
        captureInFlight.withLock { $0 = false }
        logger.error("capture failed: \(message, privacy: .public)")
        Task { @MainActor [onCaptureError] in
            onCaptureError?(message)
        }
    }

    // MARK: - AVCapturePhotoCaptureDelegate

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            fail("processing: \(error.localizedDescription)")
            return
        }
        // For a RAW-only request this is the DNG: untouched sensor data,
        // one exposure, no merging.
        guard let dngData = photo.fileDataRepresentation() else {
            fail("no file data representation for RAW photo")
            return
        }

        let developer = self.developer

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do {
                let developed = try developer.develop(dngData: dngData)
                captureInFlight.withLock { $0 = false }
                Task { @MainActor [onPhotoDeveloped] in
                    onPhotoDeveloped?(developed)
                }
            } catch {
                fail("develop: \(error.localizedDescription)")
            }
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        // End-of-capture marker; failures already surfaced via fail(_:).
        if let error {
            logger.error("capture completed with error: \(error.localizedDescription, privacy: .public)")
        }
    }
}
