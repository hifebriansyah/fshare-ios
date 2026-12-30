import SwiftUI
import UIKit

/// iOS's own camera screen, for one photo. The photo is only sent, not kept in Photos.
struct Camera: UIViewControllerRepresentable {
    let onPhoto: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var available: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context: Context) { context.coordinator.camera = self }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var camera: Camera

        init(_ camera: Camera) { self.camera = camera }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let photo = info[.originalImage] as? UIImage { camera.onPhoto(photo) }
            camera.dismiss()
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) { camera.dismiss() }
    }
}
