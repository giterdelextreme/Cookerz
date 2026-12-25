#if os(iOS)
import SwiftUI
import UIKit

/// Loads the system keyboard once, shortly after launch, so the first tap into a text field
/// is instant.
///
/// The first time a field gets focus, UIKit loads the text-input frameworks from disk, creates
/// its shared keyboard object and connects the keyboard window: about half a second on the
/// main thread (measured on an iPhone 12, Release build). Doing it here, once the app is idle and
/// before the user reaches for a field, moves that cost out of both launch and the first tap.
///
/// An invisible field takes focus and gives it up in the same run-loop turn, before the
/// keyboard is placed on screen, so nothing appears.
struct KeyboardWarmup: UIViewRepresentable {
    func makeUIView(context: Context) -> WarmupView {
        WarmupView()
    }

    func updateUIView(_ uiView: WarmupView, context: Context) {}

    final class WarmupView: UIView {
        /// Once per process: the keyboard stays loaded afterwards.
        private static var hasWarmedUp = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            accessibilityElementsHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !Self.hasWarmedUp else { return }
            Self.hasWarmedUp = true
            // About 0.3 s of main-thread work (iPhone 12): keep it out of the launch itself.
            // A timer in the default run-loop mode doesn't fire while the user scrolls
            // (tracking mode), so it waits for an idle moment instead of stuttering a scroll.
            let timer = Timer(timeInterval: Self.delay, repeats: false) { [weak self] _ in
                self?.warmUp()
            }
            RunLoop.main.add(timer, forMode: .default)
        }

        /// Long enough for launch to finish and the list to settle.
        private static let delay: TimeInterval = 1.5

        private func warmUp() {
            // Never steal focus from a field the user already picked.
            guard let window, !Self.hasFirstResponder(in: window) else { return }
            let field = UITextField(frame: .zero)
            field.alpha = 0
            field.isAccessibilityElement = false
            addSubview(field)
            field.becomeFirstResponder()
            field.resignFirstResponder()
            field.removeFromSuperview()
        }

        private static func hasFirstResponder(in view: UIView) -> Bool {
            view.isFirstResponder || view.subviews.contains { hasFirstResponder(in: $0) }
        }
    }
}
#endif
