import SwiftUI

/// A brightness change belongs to this window's screen, and only while reading.
private struct ScreenSetting: UIViewRepresentable {
    let fraction: Double?

    func makeUIView(context: Context) -> Monitor { Monitor() }
    func updateUIView(_ uiView: Monitor, context: Context) {
        uiView.desired = fraction
        uiView.apply()
    }

    static func dismantleUIView(_ uiView: Monitor, coordinator: ()) { uiView.restore() }

    final class Monitor: UIView {
        var desired: Double?
        private weak var screen: UIScreen?
        private var previous: CGFloat?
        private var applied: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let next = window?.windowScene?.screen
            if next !== screen { restore(); screen = next }
            apply()
        }

        func apply() {
            guard let screen, let desired else { restore(); return }
            if applied == desired { return }
            if previous == nil { previous = screen.brightness }
            screen.brightness = desired
            applied = desired
        }

        func restore() {
            if let screen, let previous, let applied, abs(screen.brightness - applied) < 0.02 {
                screen.brightness = previous
            }
            previous = nil
            applied = nil
        }
    }
}

private struct BrightnessScope: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let setting: Double?

    func body(content: Content) -> some View {
        content.background(ScreenSetting(fraction: phase == .active ? setting : nil).allowsHitTesting(false))
    }
}

extension View {
    func readingBrightness(_ value: Double?) -> some View { modifier(BrightnessScope(setting: value)) }
}
