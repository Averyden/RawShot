import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Renders our own minimal "develop" of a captured DNG, standing in for
/// everything Apple's ISP would normally do.
///
/// The look targeted here is early-iPhone camera output: a single exposure
/// with honest contrast, film-like saturation, warm-leaning white balance,
/// and visible grain instead of watercolor noise reduction.
nonisolated struct RawDeveloper: Sendable {

    /// Dials for the look. Exposed for later UI (Image Lab-style sliders).
    struct Look: Sendable {
        /// Stronger blacks / brighter whites than Apple's flat HDR tone curve.
        var contrast: Float = 1.10
        /// Slightly lifted saturation; early ISPs oversaturated a touch.
        var saturation: Float = 1.08
        /// A gentle S-curve on top of CIRAWFilter's neutral render.
        var filmicS: Float = 0.12
        /// Warm bias in kelvins added to the sensor's neutral estimate.
        var warmthKelvin: Float = 150
        /// Grain amount, 0...1. Roughly matches ISO 400 film stock feel.
        var grain: Float = 0.35
        /// Extra exposure in stops applied after the sensor's own metadata.
        var exposureBias: Float = 0.0
    }

    var look = Look()

    /// One shared Metal-backed context; creating these is expensive.
    /// Working color space sRGB keeps the look predictable across devices.
    private let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        .cacheIntermediates: false,
    ])

    enum DevelopError: Error, LocalizedError {
        case noRawFilter
        case noOutputImage

        var errorDescription: String? {
            switch self {
            case .noRawFilter: return "Could not create a RAW filter for the captured DNG."
            case .noOutputImage: return "Image rendering produced no output."
            }
        }
    }

    // MARK: - Pipeline

    /// Develops `dngData` (raw sensor data) into a finished JPEG + preview.
    func develop(dngData: Data) throws -> DevelopedPhoto {
        let filter = try makeRAWFilter(dngData: dngData)
        guard var image = filter.outputImage else { throw DevelopError.noRawFilter }

        image = applyLook(to: image)
        guard let rendered = context.createCGImage(image, from: image.extent) else {
            throw DevelopError.noOutputImage
        }

        let jpegData = try encodeJPEG(rendered, quality: 0.92)
        let preview = try downsample(rendered, maxDimension: 2048)

        return DevelopedPhoto(dngData: dngData, jpegData: jpegData, previewImage: preview)
    }

    /// Builds the RAW develop filter with our neutral, non-HDR settings.
    private func makeRAWFilter(dngData: Data) throws -> CIRAWFilter {
        // Orientation: left unset on purpose — the DNG's own metadata governs.
        guard let filter = CIRAWFilter(imageData: dngData, identifierHint: nil) else {
            throw DevelopError.noRawFilter
        }
        // Neutral baseline: Apple's "as shot" defaults with augmentation off.
        filter.isDraftModeEnabled = false
        filter.isLensCorrectionEnabled = false
        filter.isGamutMappingEnabled = true

        // Warm the neutral point slightly for that early-digital character.
        if look.warmthKelvin != 0 {
            filter.neutralTemperature += look.warmthKelvin
        }
        return filter
    }

    /// Applies the look in three stages: linear-space exposure, tone/S-curve,
    /// then grain last so it sits on top of everything.
    private func applyLook(to raw: CIImage) -> CIImage {
        var image = raw

        // Exposure bias belongs in linear space, before the tone curve.
        if look.exposureBias != 0 {
            let exp = CIFilter.exposureAdjust()
            exp.inputImage = image
            exp.ev = look.exposureBias
            image = exp.outputImage ?? image
        }

        // Contrast + saturation from the RAW filter's neutral render.
        let controls = CIFilter.colorControls()
        controls.inputImage = image
        controls.saturation = look.saturation
        controls.contrast = look.contrast
        controls.brightness = 0.0
        image = controls.outputImage ?? image

        // Gentle filmic S-curve: lifts mids, keeps extremes.
        if look.filmicS > 0 {
            let curve = CIFilter.toneCurve()
            curve.inputImage = image
            curve.point0 = CGPoint(x: 0.00, y: 0.02)
            curve.point1 = CGPoint(x: 0.25, y: 0.28)
            curve.point2 = CGPoint(x: 0.50, y: 0.50)
            curve.point3 = CGPoint(x: 0.75, y: 0.72)
            curve.point4 = CGPoint(x: 1.00, y: 0.98)
            image = curve.outputImage ?? image
        }

        if look.grain > 0 {
            image = addGrain(to: image, amount: look.grain)
        }

        return image
    }

    /// Monochromatic, symmetric film grain: desaturated random noise,
    /// scaled around mid-gray so it lightens and darkens equally.
    private func addGrain(to image: CIImage, amount: Float) -> CIImage {
        guard let rawNoise = CIFilter.randomGenerator().outputImage else { return image }
        let noise = rawNoise
            // Luminance-only noise.
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.0,
            ])
            // Scale to ±amount/2 around zero so it adds both ways.
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(amount), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(amount), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(amount), w: 0),
                "inputBiasVector": CIVector(
                    x: CGFloat(-amount / 2), y: CGFloat(-amount / 2),
                    z: CGFloat(-amount / 2), w: 0
                ),
            ])
            .cropped(to: image.extent)

        return CIFilter(name: "CIAdditionCompositing", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputImageKey: noise,
        ])?.outputImage ?? image
    }

    // MARK: - Encoding helpers

    private func encodeJPEG(_ image: CGImage, quality: CGFloat) throws -> Data {
        guard let data = context.jpegRepresentation(
            of: CIImage(cgImage: image),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            options: [
                CIImageRepresentationOption(
                    rawValue: kCGImageDestinationLossyCompressionQuality as String
                ): quality,
            ]
        ) else {
            throw DevelopError.noOutputImage
        }
        return data
    }

    private func downsample(_ image: CGImage, maxDimension: CGFloat) throws -> CGImage {
        let maxSide = max(image.width, image.height)
        guard maxSide > Int(maxDimension) else { return image }
        let scale = maxDimension / CGFloat(maxSide)
        let scaled = CIImage(cgImage: image)
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: scale,
            ])
        guard let out = context.createCGImage(scaled, from: scaled.extent) else {
            throw DevelopError.noOutputImage
        }
        return out
    }
}
