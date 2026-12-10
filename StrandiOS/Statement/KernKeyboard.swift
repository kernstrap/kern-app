import UIKit

// LOCAL PATCH 204 (not upstream): the keyboard goes away the way it does in Apple's own apps. Done
// once for the whole app instead of form by form:
//
// - A tap anywhere that is not a text field or text view ends editing. The recognizer is added to every
//   window (sheets and full-screen covers are in the same window) and never cancels the touch, so the
//   button, row or switch under the finger still gets it.
// - Dragging any scroll view (forms and lists are scroll views too) pulls the keyboard down with it.
enum KernKeyboard {
    @MainActor private static var installed = false
    @MainActor private static let catcher = TapCatcher()

    @MainActor static func install() {
        guard !installed else { return }
        installed = true
        UIScrollView.appearance().keyboardDismissMode = .interactive
        addToWindows()
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { addToWindows() }
        }
    }

    @MainActor private static func addToWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows where !(window.gestureRecognizers ?? []).contains(where: { $0.name == TapCatcher.name }) {
                let tap = UITapGestureRecognizer(target: catcher, action: #selector(TapCatcher.tapped(_:)))
                tap.name = TapCatcher.name
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                tap.delegate = catcher
                window.addGestureRecognizer(tap)
            }
        }
    }

    private final class TapCatcher: NSObject, UIGestureRecognizerDelegate {
        static let name = "kern.keyboard.tap"

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            recognizer.view?.endEditing(true)
        }

        /// Not for a tap on a text input itself: that one moves the cursor or starts editing there.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView || current is UISearchBar { return false }
                view = current.superview
            }
            return true
        }

        /// Alongside every other gesture, so no button, list or swipe loses its own.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
