import SwiftUI

/// A nonmodal preview. The rest of the page still receives handle drags and taps.
struct NotePreview: View {
    let request: SelectionPopup
    let save: (Mark) -> Void
    let edit: (Mark) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pull: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let selection = request.rect
            let height = geo.size.height
            Color.clear.allowsHitTesting(false)
                .overlay(alignment: .bottom) {
                    card(maxLines: height < 400 ? 2 : 4)
                        .frame(maxWidth: 430)
                        .padding(.horizontal, 10)
                        .alignmentGuide(.bottom) { size in
                            let bottom = height - 6
                            // Make room for the lower handle without reflowing the book.
                            if selection.maxY + 28 <= bottom - size.height { return size.height + 6 }
                            let above = selection.minY - 28
                            if above >= size.height { return size.height + height - above }
                            // When the quote fills the page, keep both ends reachable.
                            return size.height + height - max(size.height, selection.maxY - 42)
                        }
                        .offset(y: reduceMotion ? 0 : max(-52, min(80, pull * 0.6)))
                }
        }
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private func card(maxLines: Int) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.secondary.opacity(0.45))
                .frame(width: 34, height: 4)
                .padding(.top, 9)
                .accessibilityHidden(true)
            Text(request.mark.note)
                .font(.body)
                .lineSpacing(2)
                .lineLimit(maxLines)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .noteStripe(request.mark.color)
                .padding(.horizontal, 20)
                .padding(.top, 13)
                .padding(.bottom, 10)
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .accessibilityIdentifier("notePreview")
                .accessibilityHint("Открыть заметку для редактирования")
                .accessibilityAddTraits(.isButton)
            QuickMarkControls(request: request, save: save, note: edit)
                .padding(.horizontal, 10).padding(.bottom, 8)
        }
        .foregroundStyle(.primary)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.primary.opacity(0.09), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.13), radius: 14, y: 4)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 9, coordinateSpace: .global)
                .updating($pull) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    let delta = value.translation.height
                    guard abs(delta) > abs(value.translation.width) else { return }
                    if delta < -32 || value.predictedEndTranslation.height < -90 {
                        open()
                    } else if delta > 32 || value.predictedEndTranslation.height > 90 {
                        request.dismiss()
                    }
                }
        )
        .accessibilityAction(.escape, request.dismiss)
    }

    private func open() {
        request.dismiss()
        edit(request.mark)
    }
}
