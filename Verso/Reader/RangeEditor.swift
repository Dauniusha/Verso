import SwiftUI

struct RangeEditor: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let bookID: String
    let mark: Mark
    var pages: BookPages? = nil
    let apply: (Mark) -> Void
    @State private var document: QuoteSelection?
    @State private var range = NSRange()
    @State private var color = Ink.honey
    @State private var error: String?

    private var style: Typesetting { library.style.resolved(systemDark: scheme == .dark) }

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    VStack(spacing: 0) {
                        Divider()
                        RangeText(document: document, range: $range, style: style, color: color)
                            .background(style.background)
                        Divider()
                        VStack(spacing: 12) {
                            if let pages, let limits = document.locations(range) {
                                let last = Location(chapter: limits.end.chapter, offset: limits.end.offset - 1)
                                let a = pages.index(at: limits.start) + 1, b = pages.index(at: last) + 1
                                Text(a == b ? "Страница \(a)" : "Страницы \(a)–\(b)")
                                    .font(.footnote.weight(.medium)).accessibilityIdentifier("rangePages")
                            }
                            HStack(spacing: 12) {
                                steps(.start, label: "Начало", in: document)
                                steps(.end, label: "Конец", in: document)
                            }
                            Text("Перетащите маркер или коснитесь слова. Кнопки сдвигают границу на одно слово.")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            HStack {
                                ForEach(Ink.allCases, id: \.self) { ink in
                                    Button {
                                        color = ink
                                    } label: {
                                        Circle().fill(ink.tint).frame(width: 30, height: 30)
                                            .overlay {
                                                if ink == color {
                                                    Image(systemName: "checkmark").bold().foregroundStyle(.black)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, minHeight: 40)
                                    }.accessibilityLabel(ink.rawValue)
                                }
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 12)
                    }
                } else if let error {
                    ContentUnavailableView(error, systemImage: "text.magnifyingglass")
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Границы").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        if let changed = document?.updated(range, color: color) {
                            apply(changed)
                            dismiss()
                        }
                    }.disabled(document == nil).accessibilityIdentifier("applyRange")
                }
            }
        }
        .tint(.vermilion)
        .preferredColorScheme(library.style.preferredScheme)
        .task {
            guard document == nil else { return }
            let chapters = library.reading?.id == bookID ? library.reading?.chapters : nil
            let files = library.files
            do {
                let content = try await Task.detached(priority: .userInitiated) {
                    try QuoteSelection(chapters: chapters ?? files.read(bookID), mark: mark)
                }.value
                range = content.initial
                color = mark.color
                document = content
            } catch { self.error = error.localizedDescription }
        }
    }

    private func steps(_ edge: QuoteSelection.Edge, label: String, in document: QuoteSelection) -> some View {
        HStack(spacing: 0) {
            move(edge, forward: false, in: document)
            Text(label).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            move(edge, forward: true, in: document)
        }.background(Color.primary.opacity(0.07), in: Capsule())
    }

    private func move(_ edge: QuoteSelection.Edge, forward: Bool, in document: QuoteSelection) -> some View {
        let next = document.step(edge, in: range, forward: forward)
        return Button {
            range = next
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left").font(.body.bold())
                .frame(width: 42, height: 44).contentShape(Rectangle())
        }
        .disabled(next == range)
        .accessibilityLabel((edge == .start ? "Начало" : "Конец") + (forward ? " на слово вперёд" : " на слово назад"))
    }
}

private struct RangeText: UIViewRepresentable {
    let document: QuoteSelection
    @Binding var range: NSRange
    let style: Typesetting
    let color: Ink

    func makeUIView(context: Context) -> QuoteView { QuoteView(document: document, style: style) }
    func updateUIView(_ uiView: QuoteView, context: Context) {
        uiView.onChange = { range = $0 }
        uiView.apply(range, color: color)
    }
}

/// Keep both endpoints in text coordinates, independent of the current page or scroll position.
private final class QuoteView: UITextView {
    let document: QuoteSelection
    private let storage = NSTextStorage()
    private var active = NSRange()
    private var ink: Ink?
    private var viewport = CGSize.zero
    private var anchored = false
    private var draggedEdge: QuoteSelection.Edge?
    private var finger = CGPoint.zero
    private var dragOffset = CGPoint.zero
    private var timer: Timer?
    private let start = SelectionHandle(top: true)
    private let end = SelectionHandle(top: false)
    var onChange: ((NSRange) -> Void)?

    init(document: QuoteSelection, style: Typesetting) {
        self.document = document
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = false
        backgroundColor = .clear
        accessibilityIdentifier = "selectionText"
        contentInsetAdjustmentBehavior = .never
        textContainer.lineFragmentPadding = 0
        textContainerInset = UIEdgeInsets(top: 26, left: 22, bottom: 26, right: 22)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = max(1.2, min(style.spacing, 1.5))
        paragraph.paragraphSpacing = min(13, style.paragraph)
        attributedText = NSAttributedString(
            string: document.text as String,
            attributes: [
                .font: style.font.resolve(Face(), size: min(25, max(17, style.size)), heavy: style.heavy),
                .foregroundColor: style.foreground, .paragraphStyle: paragraph,
            ])
        for handle in [start, end] {
            addSubview(handle)
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            handle.addGestureRecognizer(drag)
            panGestureRecognizer.require(toFail: drag)
        }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopDrag() } else { anchored = false; setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.width > 40, bounds.height > 50, active.length > 0 else { return }
        if viewport != bounds.size || !anchored {
            viewport = bounds.size
            anchored = true
            layoutManager.ensureLayout(for: textContainer)
            updateHandles()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.layoutIfNeeded()
                self.updateHandles()
                self.reveal(.start, centered: true)
            }
        }
    }

    func apply(_ value: NSRange, color: Ink) {
        guard active != value || color != ink else { return }
        let old = active
        textStorage.beginEditing()
        if active.length > 0 { textStorage.removeAttribute(.backgroundColor, range: active) }
        active = value
        ink = color
        textStorage.addAttribute(.backgroundColor, value: color.ui.withAlphaComponent(0.58), range: value)
        textStorage.endEditing()
        if anchored {
            updateHandles()
            if old != value && draggedEdge == nil {
                reveal(old.location == value.location ? .end : .start, centered: false)
            }
        } else {
            setNeedsLayout()
        }
        accessibilityValue = document.text.substring(with: value)
    }

    private func updateHandles() {
        for handle in [start, end] {
            let from = handle === start
            let index = from ? active.location : NSMaxRange(active) - 1
            let character = document.text.rangeOfComposedCharacterSequence(at: index)
            let glyphs = layoutManager.glyphRange(forCharacterRange: character, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
                .offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
            handle.center = CGPoint(x: from ? rect.minX : rect.maxX, y: rect.midY + (from ? -9 : 9))
            handle.lineHeight = rect.height
            bringSubviewToFront(handle)
        }
    }

    private func reveal(_ edge: QuoteSelection.Edge, centered: Bool) {
        let marker = edge == .start ? start : end
        let y = marker.center.y
        if centered || y < contentOffset.y + 30 || y > contentOffset.y + bounds.height - 30 {
            let target = y - bounds.height * (centered ? 0.32 : 0.5)
            setContentOffset(CGPoint(x: 0, y: max(0, min(contentSize.height - bounds.height, target))), animated: false)
        }
    }

    private func index(at point: CGPoint) -> Int {
        let p = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        return min(
            document.text.length - 1,
            layoutManager.characterIndex(
                for: p, in: textContainer,
                fractionOfDistanceBetweenInsertionPoints: nil))
    }

    private func change(_ value: NSRange) {
        guard value != active, let ink else { return }
        apply(value, color: ink)
        onChange?(value)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        guard !start.frame.contains(point), !end.frame.contains(point) else { return }
        change(document.tapped(index(at: point), in: active))
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        let p = gesture.location(in: self)
        finger = CGPoint(x: p.x, y: p.y - contentOffset.y)
        switch gesture.state {
        case .began:
            guard let knob = gesture.view as? SelectionHandle else { return }
            draggedEdge = knob === start ? .start : .end
            let origin = gesture.translation(in: self)
            dragOffset = CGPoint(
                x: knob.center.x - p.x + origin.x, y: knob.center.y - p.y + origin.y + (knob === start ? 9 : -9))
            let timer = Timer(timeInterval: 1.0 / 45, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.trackFinger() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .changed: trackFinger(autoscroll: false)
        case .ended: trackFinger(autoscroll: false); stopDrag()
        default: stopDrag()
        }
    }

    private func trackFinger(autoscroll: Bool = true) {
        guard let draggedEdge else { return }
        if autoscroll {
            let speed = min(0, finger.y - 42) + max(0, finger.y - bounds.height + 42)
            let y = contentOffset.y + max(-8, min(8, speed * 0.2))
            contentOffset.y = max(0, min(contentSize.height - bounds.height, y))
        }
        let point = CGPoint(x: finger.x + dragOffset.x, y: finger.y + contentOffset.y + dragOffset.y)
        let char = document.text.rangeOfComposedCharacterSequence(at: index(at: point))
        change(document.moving(draggedEdge, in: active, to: draggedEdge == .start ? char.location : NSMaxRange(char)))
    }

    private func stopDrag() {
        timer?.invalidate()
        timer = nil
        draggedEdge = nil
    }
}
