import SwiftUI
import VisionKit

struct DocumentScannerView: UIViewControllerRepresentable {
    let onScanComplete: @MainActor ([UIImage]) -> Void
    let onCancel: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScanComplete: onScanComplete, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate, @unchecked Sendable {
        private let onScanComplete: @MainActor ([UIImage]) -> Void
        private let onCancel: @MainActor () -> Void

        init(
            onScanComplete: @escaping @MainActor ([UIImage]) -> Void,
            onCancel: @escaping @MainActor () -> Void
        ) {
            self.onScanComplete = onScanComplete
            self.onCancel = onCancel
        }

        nonisolated func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            var images: [UIImage] = []
            for idx in 0..<scan.pageCount {
                images.append(scan.imageOfPage(at: idx))
            }
            let callback = onScanComplete
            Task { @MainActor in
                callback(images)
            }
        }

        nonisolated func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            let callback = onCancel
            Task { @MainActor in
                callback()
            }
        }

        nonisolated func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            let callback = onCancel
            Task { @MainActor in
                callback()
            }
        }
    }
}
