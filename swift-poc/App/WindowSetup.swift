import SwiftUI

/// Sets what SwiftUI can't: floating above other apps, dragging from anywhere,
/// and hiding the standard buttons, because the title bar draws its own.
struct WindowSetup: NSViewRepresentable {
    let visibilityChanged: (Bool) -> Void

    func makeNSView(context: Context) -> NSView { SetupView(visibilityChanged: visibilityChanged) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class SetupView: NSView {
        private let visibilityChanged: (Bool) -> Void

        init(visibilityChanged: @escaping (Bool) -> Void) {
            self.visibilityChanged = visibilityChanged
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            window.level = .floating
            window.isMovableByWindowBackground = true
            window.collectionBehavior.insert(.fullScreenNone)
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = true
            }
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }

        /// Minimized, on another desktop or completely covered.
        @objc private func occlusionChanged() {
            if let window { visibilityChanged(window.occlusionState.contains(.visible)) }
        }
    }
}
