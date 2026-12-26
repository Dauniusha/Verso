import SwiftUI

struct PageRail: View {
    let pages: BookPages
    let current: Int
    let preview: Int?
    let ink: Color
    let accent: Color
    let change: (Int?) -> Void
    let commit: (Int) -> Void

    private var expanded: Bool { preview != nil }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let x = width * pages.fraction(at: current)
            let selection = width * pages.fraction(at: preview ?? current)
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(ink.opacity(0.09))
                    Rectangle().fill(ink.opacity(0.92)).frame(width: selection)
                    Canvas { context, size in
                        // Keep chapter marks distinct even in books with lots of short chapters.
                        var previous: CGFloat = -10
                        for index in pages.boundaries {
                            let tick = size.width * pages.fraction(at: index)
                            guard tick - previous >= 3.5 else { continue }
                            previous = tick
                            let color =
                                tick < selection ? Color(uiColor: .systemBackground).opacity(0.72) : ink.opacity(0.34)
                            context.fill(
                                Path(CGRect(x: tick - 0.6, y: 0, width: 1.2, height: size.height)),
                                with: .color(color))
                        }
                    }
                }
                .frame(height: expanded ? 15 : 7).clipShape(Capsule())
                Capsule().fill(accent).frame(width: 2, height: expanded ? 19 : 10).offset(x: x - 1)
                RailTouch(
                    changed: { change($0.map { pages.index(at: $0) }) },
                    ended: { commit(pages.index(at: $0)) })
            }
            .animation(.easeOut(duration: 0.14), value: expanded)
            .frame(width: width, height: geometry.size.height)
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("pageRail")
        .accessibilityLabel("Переход по страницам")
        .accessibilityValue("\((preview ?? current) + 1) из \(pages.count)")
        .accessibilityHint("Удерживайте и ведите пальцем вдоль линии")
        .accessibilityAdjustableAction { direction in
            let next = current + (direction == .increment ? 1 : -1)
            if pages.starts.indices.contains(next) { commit(next) }
        }
    }
}

/// A short tap never changes the reading position. Recognizer coordinates stay
/// stable while the visible track expands.
private struct RailTouch: UIViewRepresentable {
    let changed: (Double?) -> Void
    let ended: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press))
        hold.minimumPressDuration = 0.3
        hold.allowableMovement = 12
        view.addGestureRecognizer(hold)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.input = self }

    final class Coordinator: NSObject {
        var input: RailTouch
        init(_ input: RailTouch) { self.input = input }

        @objc func press(_ hold: UILongPressGestureRecognizer) {
            guard let view = hold.view else { return }
            let value = min(1, max(0, hold.location(in: view).x / max(1, view.bounds.width)))
            switch hold.state {
            case .began:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                input.changed(value)
            case .changed: input.changed(value)
            case .ended: input.ended(value)
            case .cancelled, .failed: input.changed(nil)
            default: break
            }
        }
    }
}
