import CookerzCore
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Off-main-actor wrappers around `ImageProcessor` for the editor.
enum PhotoProcessing {

    /// Downsamples picked image data into the HEIC thumbnail + detail pair.
    @concurrent
    nonisolated static func images(from data: Data) async throws -> RecipeImages {
        try ImageProcessor.makeImages(from: data)
    }

    /// Decodes encoded image data for an on-screen preview.
    @concurrent
    nonisolated static func decode(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    #if os(iOS)
    /// Camera captures arrive fully decoded; redraw them upright at detail size first,
    /// so the large bitmap is released as soon as possible.
    @concurrent
    nonisolated static func images(from image: UIImage) async throws -> RecipeImages {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, CGFloat(ImageProcessor.photoMaxPixelSize) / longest)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size)) // applies imageOrientation
        }
        guard let cgImage = upright.cgImage else { throw ImageProcessorError.unreadableImage }
        return try ImageProcessor.makeImages(from: cgImage)
    }
    #endif
}

#if os(iOS)
/// System camera UI. Calls `onCapture` with the photo and dismisses itself.
struct CameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onCapture(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
#endif
