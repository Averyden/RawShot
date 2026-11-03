import AVFoundation
import SwiftUI

/// UIKit bridge for the AVCaptureSession preview layer.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

/// Main shooting screen: full-bleed viewfinder with a single shutter button.
struct CameraScreen: View {
    @State private var controller = CameraController()
    @State private var library = PhotoLibrary()
    @State private var isAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @State private var lastShot: DevelopedPhoto?
    @State private var latestErrorMessage: String?
    @State private var isProcessing = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isAuthorized {
                CameraPreview(session: controller.captureSession)
                    .ignoresSafeArea()
            } else {
                PermissionPrompt {
                    Task { await requestAccess() }
                }
            }

            VStack {
                Spacer()
                shutterBar
            }
        }
        .overlay(alignment: .top) {
            if let message = latestErrorMessage {
                ErrorBanner(message: message)
                    .padding(.top, 8)
                    .task {
                        try? await Task.sleep(for: .seconds(3))
                        latestErrorMessage = nil
                    }
            }
        }
        .task {
            guard isAuthorized else { return }
            await startCamera()
        }
        .onDisappear {
            controller.stop()
        }
    }

    private var shutterBar: some View {
        HStack {
            Spacer()
            if let lastShot {
                Thumbnail(image: lastShot.previewImage)
            } else {
                Spacer().frame(width: 56, height: 56)
            }
            Spacer()
            ShutterButton(isBusy: isProcessing) {
                takePhoto()
            }
            Spacer()
            // Mirrored spacer keeps the shutter optically centered.
            Spacer().frame(width: 56, height: 56)
            Spacer()
        }
        .padding(.bottom, 24)
    }

    private func takePhoto() {
        guard !isProcessing else { return }
        isProcessing = true
        let captured = controller.capturePhoto()
        if !captured { isProcessing = false }
    }

    private func save(_ photo: DevelopedPhoto) {
        Task {
            do {
                try await library.save(dngData: photo.dngData, jpegData: photo.jpegData)
            } catch {
                latestErrorMessage = error.localizedDescription
            }
        }
    }

    private func requestAccess() async {
        isAuthorized = await controller.requestAccess()
        guard isAuthorized else { return }
        await startCamera()
    }

    private func startCamera() async {
        do {
            try controller.configure()
            controller.onPhotoDeveloped = { photo in
                lastShot = photo
                isProcessing = false
                save(photo)
            }
            controller.onCaptureError = { message in
                latestErrorMessage = message
                isProcessing = false
            }
            controller.start()
        } catch {
            latestErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Pieces

private struct ShutterButton: View {
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(.white, lineWidth: 3).frame(width: 72, height: 72)
                Circle()
                    .fill(isBusy ? .gray : .white)
                    .frame(width: 58, height: 58)
            }
        }
        .disabled(isBusy)
        .accessibilityLabel("Take photo")
    }
}

private struct Thumbnail: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.6), lineWidth: 1))
    }
}

private struct ErrorBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.7), in: Capsule())
    }
}

private struct PermissionPrompt: View {
    let onRequest: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("RawShot needs the camera")
                .font(.headline)
            Button("Allow Access", action: onRequest)
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }
}
