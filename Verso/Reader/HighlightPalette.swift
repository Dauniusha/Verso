import SwiftUI
import Translation

struct SelectionPopup {
    let mark: Mark
    let rect: CGRect
    let editing: Bool
    let quickEdit: Bool
    let changed: Bool
    var colors = false
    let dismiss: () -> Void
    var showsNote: Bool { quickEdit && !mark.note.trimmed.isEmpty }
    // At the start of a page keep the next words and the active knob unobstructed.
    var inHeader: Bool { rect.minY < 64 }
}

/// The bubble has no full-screen hit area. Both handles stay draggable with either row open.
struct HighlightPalette: View {
    let request: SelectionPopup
    let save: (Mark) -> Void
    let note: (Mark) -> Void
    let adjust: (Mark) -> Void
    @State private var choosing = false
    @State private var dictionary = false
    @State private var translating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mark: Mark { request.mark }
    private var width: CGFloat {
        if request.quickEdit { return request.changed ? 316 : 272 }
        return choosing ? 272 : (request.editing ? 228 : 184)
    }

    var body: some View {
        GeometryReader { geo in
            let rect = request.rect
            let size = min(width, geo.size.width)
            let x = request.inHeader ? geo.size.width / 2 : min(geo.size.width - size / 2, max(size / 2, rect.midX))
            let y = request.inHeader ? geo.size.height / 2 : rect.minY - 43
            HStack(spacing: 0) {
                if request.quickEdit {
                    QuickMarkControls(request: request, save: save, note: note)
                } else if choosing {
                    colors
                } else {
                    actions
                }
            }
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
            .frame(width: size, height: 44)
            .background {
                Capsule().fill(.regularMaterial).frame(height: 40)
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.14), radius: 7, y: 3)
            }
            .position(x: x, y: y)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: choosing)
            .accessibilityAction(.escape, request.dismiss)
        }
        .onAppear { choosing = request.colors }
        .sheet(isPresented: $dictionary) { Definition(text: mark.quote) }
        .modifier(TranslateQuote(isPresented: $translating, text: mark.quote))
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
    }

    @ViewBuilder private var actions: some View {
        if request.editing {
            Button {
                commit(mark.color)
            } label: {
                icon("checkmark").foregroundStyle(Color.vermilion)
            }
            .accessibilityLabel("Сохранить границы")
        }
        Button {
            choosing = true
        } label: {
            icon("highlighter")
        }
        .accessibilityLabel("Выделить")
        Button {
            request.dismiss(); note(mark)
        } label: {
            icon("square.and.pencil")
        }
        .accessibilityLabel("Заметка")
        Button {
            UIPasteboard.general.string = mark.quote; request.dismiss()
        } label: {
            icon("doc.on.doc")
        }
        .accessibilityLabel("Скопировать")
        Menu {
            Button {
                request.dismiss()
                adjust(mark)
            } label: {
                Label("Границы", systemImage: "selection.pin.in.out")
            }.accessibilityIdentifier("adjustHighlight")
            Button {
                dictionary = true
            } label: {
                Label("Словарь", systemImage: "character.book.closed")
            }
            if #available(iOS 17.4, *) {
                Button {
                    translating = true
                } label: {
                    Label("Перевести", systemImage: "character.bubble")
                }
            }
            ShareLink(item: mark.quote) { Label("Поделиться", systemImage: "square.and.arrow.up") }
            Button(action: request.dismiss) { Label("Отменить выделение", systemImage: "xmark") }
        } label: {
            icon("ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Ещё").accessibilityIdentifier("quoteMore")
    }

    @ViewBuilder private var colors: some View {
        Button {
            choosing = false
        } label: {
            icon("chevron.left").font(.system(size: 14, weight: .semibold))
        }
        .accessibilityLabel("К действиям")
        InkChoices(selected: request.editing ? mark.color : nil, choose: commit)
    }

    private func commit(_ ink: Ink) {
        var result = mark
        result.color = ink
        request.dismiss()
        save(result)
    }
}

struct InkChoices: View {
    let selected: Ink?
    var hitHeight: CGFloat = 44
    let choose: (Ink) -> Void

    var body: some View {
        ForEach(Ink.allCases, id: \.self) { ink in
            Button {
                choose(ink)
            } label: {
                Circle().fill(ink.tint)
                    .overlay(Circle().strokeBorder(.black.opacity(0.08), lineWidth: 0.6))
                    .overlay {
                        if selected == ink {
                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black)
                        }
                    }
                    .frame(width: 23, height: 23)
                    .frame(maxWidth: .infinity, minHeight: hitHeight).contentShape(Rectangle())
            }
            .accessibilityLabel(ink.rawValue)
            .accessibilityAddTraits(selected == ink ? .isSelected : [])
        }
    }
}

struct QuickMarkControls: View {
    let request: SelectionPopup
    let save: (Mark) -> Void
    let note: (Mark) -> Void

    var body: some View {
        HStack(spacing: 0) {
            InkChoices(selected: request.mark.color) { ink in
                var result = request.mark
                result.color = ink
                request.dismiss()
                save(result)
            }
            Divider().frame(height: 22)
            Button {
                request.dismiss()
                note(request.mark)
            } label: {
                Image(systemName: "square.and.pencil").frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Заметка").accessibilityIdentifier("editSelectedNote")
            if request.changed {
                Button {
                    request.dismiss()
                    save(request.mark)
                } label: {
                    Image(systemName: "checkmark").bold().foregroundStyle(Color.vermilion)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Сохранить границы")
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 17, weight: .medium))
    }
}

private struct Definition: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: text)
    }
    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}

private struct TranslateQuote: ViewModifier {
    @Binding var isPresented: Bool
    let text: String
    func body(content: Content) -> some View {
        if #available(iOS 17.4, *) {
            content.translationPresentation(isPresented: $isPresented, text: text)
        } else {
            content
        }
    }
}
