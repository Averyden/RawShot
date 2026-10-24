import CoreGraphics
import Foundation

/// A finished shot, ready for persistence and display.
struct DevelopedPhoto: Sendable {
    /// The untouched single-exposure DNG straight from the sensor.
    let dngData: Data
    /// Our own minimal develop, rendered to JPEG.
    let jpegData: Data
    /// Small rendering of the developed image for immediate display.
    let previewImage: CGImage
}
