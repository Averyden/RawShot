import Foundation
import Photos

nonisolated final class PhotoLibrary {
    enum SaveError: LocalizedError {
        case notAuthorized
        case addFailed(String)
        case failedToCreateResource

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Photo library access was denied. Enable it in Settings."
            case .addFailed(let underlying):
                return "Could not save photo: \(underlying)"
            case .failedToCreateResource:
                return "Could not assemble photo resources."
            }
        }
    }

    var isAuthorized: Bool {
        PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized
    }

    func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    /// Saves the DNG + JPEG pair as a single photo library asset.
    func save(dngData: Data, jpegData: Data) async throws {
        if !isAuthorized {
            guard await requestAccess() else { throw SaveError.notAuthorized }
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()

            // JPEG as the primary resource: what Photos displays by default.
            request.addResource(with: .photo, data: jpegData, options: nil)

            // DNG as the alternate resource: Lightroom et al. will find the
            // raw data here and treat the JPEG as the preview.
            let rawOptions = PHAssetResourceCreationOptions()
            rawOptions.shouldMoveFile = false
            request.addResource(with: .alternatePhoto, data: dngData, options: rawOptions)
        }
    }
}
