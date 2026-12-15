import SwiftUI
import UIKit

/// Tapping anywhere that isn't a text box closes the keyboard, on every screen (gig editor, posts,
/// messages, forms). Installed once on the app's window by RootView. The tap still goes through to
/// whatever was under the finger (a button, a row), and tapping another text box just moves the
/// cursor there.
struct KeyboardDismissOnTap: UIViewRepresentable {
    func makeUIView(context: Context) -> InstallerView { InstallerView() }
    func updateUIView(_ uiView: InstallerView, context: Context) {}

    final class InstallerView: UIView, UIGestureRecognizerDelegate {
        private weak var installedOn: UIWindow?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, window !== installedOn else { return }
            installedOn = window
            if window.gestureRecognizers?.contains(where: { $0.name == Self.name }) == true { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.name = Self.name
            tap.cancelsTouchesInView = false
            tap.requiresExclusiveTouchType = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
        }

        private static let name = "artistsphere.dismissKeyboard"

        @objc private func tapped(_ g: UITapGestureRecognizer) {
            g.view?.endEditing(true)
        }

        // Taps on a text box (or inside one) keep the keyboard up.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var v = touch.view
            while let view = v {
                if view is UITextField || view is UITextView || view is UISearchBar { return false }
                v = view.superview
            }
            return true
        }

        // Never block scrolling, buttons or other gestures.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
