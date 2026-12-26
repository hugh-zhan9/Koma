import SwiftUI
import UIKit

struct ShareablePhotoFile: Identifiable, Sendable {
    let id = UUID()
    let fileURL: URL
}

/// System iOS share sheet (`UIActivityViewController`) sharing an EXIF-preserved exported file URL.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let fileURL: URL
    var onComplete: ((Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [fileURL],
            applicationActivities: nil
        )
        let tempURL = fileURL
        let completionCallback = onComplete
        controller.completionWithItemsHandler = { _, completed, _, _ in
            try? FileManager.default.removeItem(at: tempURL)
            completionCallback?(completed)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
