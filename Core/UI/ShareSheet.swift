import SwiftUI
import UIKit

/// A file to share, for `.sheet(item:)`.
struct ShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}

/// iOS's share sheet (Mail, Messages, Files, Print, ...).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
