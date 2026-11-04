import Foundation
import Photos
import UniformTypeIdentifiers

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

    /// Saves the DNG + JPEG pair as a single photo library asset. The JPEG is
    /// the primary resource (what Photos displays); the DNG rides along as the
    /// alternate resource that raw-aware editors pick up.
    ///
    /// Files go to disk first: PhotoKit rejects some in-memory resource
    /// combinations with PHPhotosErrorDomain 3300, while the file-URL path
    /// with explicit UTIs is what Apple's AVCam sample uses.
    func save(dngData: Data, jpegData: Data) async throws {
        if !isAuthorized {
            guard await requestAccess() else { throw SaveError.notAuthorized }
        }

        let directory = FileManager.default.temporaryDirectory
        let jpegURL = directory.appendingPathComponent("RawShot-\(UUID().uuidString).jpg")
        let dngURL = directory.appendingPathComponent("RawShot-\(UUID().uuidString).dng")
        defer {
            try? FileManager.default.removeItem(at: jpegURL)
            try? FileManager.default.removeItem(at: dngURL)
        }

        do {
            try jpegData.write(to: jpegURL)
            try dngData.write(to: dngURL)
        } catch {
            throw SaveError.addFailed(error.localizedDescription)
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()

                let jpegOptions = PHAssetResourceCreationOptions()
                jpegOptions.originalFilename = "RawShot.jpg"
                jpegOptions.uniformTypeIdentifier = UTType.jpeg.identifier
                request.addResource(
                    with: .photo,
                    fileURL: jpegURL,
                    options: jpegOptions
                )

                let dngOptions = PHAssetResourceCreationOptions()
                dngOptions.originalFilename = "RawShot.dng"
                dngOptions.uniformTypeIdentifier = UTType.rawImage.identifier
                request.addResource(
                    with: .alternatePhoto,
                    fileURL: dngURL,
                    options: dngOptions
                )
            }
        } catch {
            throw SaveError.addFailed(error.localizedDescription)
        }
    }
}
