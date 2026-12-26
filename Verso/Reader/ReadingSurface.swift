import SwiftUI

struct PageStatus: Equatable {
    var offsets = [0]
    var index = 0
    var first = 0
    var end = false
    func page(at offset: Int) -> Int { offsets.lastIndex(where: { $0 <= offset }) ?? 0 }
}

struct ReadingSurface: UIViewRepresentable {
    let chapters: [Chapter]
    var chapter: Chapter { chapters[target.location.chapter] }
    let directory: URL
    let style: Typesetting
    let slides: Bool
    let marks: [Mark]
    let target: Jump
    let report: (PageStatus) -> Void
    let turn: (Int) -> Void
    let beginScrolling: () -> Void
    let edit: (Mark) -> Void
    let tools: (SelectionPopup?) -> Void
    let selectionTurn: (Jump) -> Void
    let showPicture: (URL) -> Void
    let followContents: (Int) -> Void
    let toggle: () -> Void

    func makeUIView(context: Context) -> TextSurface { TextSurface() }
    func updateUIView(_ uiView: TextSurface, context: Context) { uiView.configure(self) }
}

/// Keep TextKit offsets in the original chapter, including when displaying a single page.
final class TextSurface: UIView, UITextViewDelegate, UIGestureRecognizerDelegate {
    let text = UITextView(usingTextLayoutManager: false)
    private(set) var input: ReadingSurface?
    private(set) var pages = [PageBreak]()
    private lazy var selection = InlineSelection(surface: self)
    private var measured = CGSize.zero
    private var offset = 0
    private var requested = 0
    private var refreshing = false
    private var flash: NSRange?
    private var backgrounds: [(NSRange, UIColor)] = []
    private(set) var lastStatus: PageStatus?
    private var navigating = false
    private var redraw = true
    private var pageY: CGFloat = 0
    private let pagePan = UIPanGestureRecognizer()
    private var slide: PageSlide?

    init() {
        super.init(frame: .zero)
        // The text clips to its page. The two knobs also need room in the margins.
        text.clipsToBounds = true
        text.backgroundColor = .clear
        text.isEditable = false
        text.isSelectable = UIAccessibility.isVoiceOverRunning
        text.isScrollEnabled = true
        text.showsVerticalScrollIndicator = false
        text.contentInsetAdjustmentBehavior = .never
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.layoutManager.allowsNonContiguousLayout = false
        text.delegate = self
        text.tintColor = UIColor(hex: 0xC25934)
        text.linkTextAttributes = [.underlineStyle: 1, .foregroundColor: UIColor(hex: 0xAE5635)]
        text.accessibilityIdentifier = "chapterText"
        addSubview(text)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        selection.install(tap: tap)
        pagePan.maximumNumberOfTouches = 1
        pagePan.delegate = self
        pagePan.addTarget(self, action: #selector(panPage))
        addGestureRecognizer(pagePan)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let gesture = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            gesture.direction = direction
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            removeSlide()
            selection.cancel(notify: false)
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) || selection.handle(at: point) != nil
    }

    func configure(_ next: ReadingSurface) {
        let old = input
        if old?.style != next.style || old?.slides != next.slides || old?.marks != next.marks
            || (old?.target.id != next.target.id && slide?.settling != true)
        {
            removeSlide()
        }
        pagePan.isEnabled = next.slides
        let chapterChanged = old?.target.location.chapter != next.target.location.chapter
        if chapterChanged || old?.style != next.style || old?.marks != next.marks {
            redraw = true
            lastStatus = nil
        }
        if old?.target.id != next.target.id {
            selection.willNavigate(to: next.target)
            // Committing a rail preview can show the same page twice. Publish
            // its offsets again so the next swipe uses the new chapter.
            lastStatus = nil
            offset = next.target.location.offset
            requested = next.target.length
            navigating = true
        }
        input = next
        if redraw || navigating { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let input, bounds.width > 10, bounds.height > 10, !refreshing else { return }
        guard redraw || measured != bounds.size || navigating else { return }
        refreshing = true
        defer { refreshing = false }
        let scrolling = input.style.scrolling
        if measured != bounds.size { removeSlide() }
        clearFlash()
        if redraw || measured != bounds.size {
            measured = bounds.size
            text.frame = bounds
            text.contentInset = .zero
            text.panGestureRecognizer.isEnabled = scrolling
            text.alwaysBounceVertical = scrolling
            text.textContainer.size = CGSize(width: measured.width, height: .greatestFiniteMagnitude)
            selection.willReplaceText()
            text.attributedText = Typesetter(style: input.style, size: measured, directory: input.directory)
                .compose(input.chapter, marks: input.marks, chapterIndex: input.target.location.chapter)
            text.layoutManager.ensureLayout(for: text.textContainer)
            text.layoutIfNeeded()
            pages = PageBreak.pages(text.layoutManager, height: measured.height - 1)
            redraw = false
        }
        navigating = false
        guard !pages.isEmpty else { return }
        text.selectedRange = NSRange(location: 0, length: 0)
        let i = pages.lastIndex { $0.offset <= offset } ?? 0
        let page = pages[i]
        let h = scrolling ? bounds.height : min(bounds.height, ceil(page.bottom - page.y))
        text.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        text.contentInset.bottom = scrolling ? 0 : bounds.height
        text.layoutIfNeeded()
        let position = min(offset, max(text.attributedText.length - 1, 0))
        var y = page.y
        if scrolling {
            let glyph = text.layoutManager.glyphIndexForCharacter(at: position)
            let line = text.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            y = min(line.minY, max(0, text.contentSize.height - bounds.height))
        }
        pageY = y
        UIView.performWithoutAnimation { text.setContentOffset(CGPoint(x: 0, y: y), animated: false) }
        if requested > 0 {
            let range = NSRange(location: position, length: min(requested, text.attributedText.length - position))
            flash = range
            text.textStorage.enumerateAttribute(.backgroundColor, in: range) { value, r, _ in
                if let color = value as? UIColor { self.backgrounds.append((r, color)) }
            }
            text.textStorage.addAttribute(
                .backgroundColor, value: UIColor.systemOrange.withAlphaComponent(0.52), range: range)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                if self?.flash == range { self?.clearFlash() }
            }
            requested = 0
        }
        publish(index: i, first: scrolling ? position : page.offset)
        selection.didLayout()
    }

    func clearFlash() {
        if let flash {
            text.textStorage.removeAttribute(.backgroundColor, range: flash)
            for (r, color) in backgrounds { text.textStorage.addAttribute(.backgroundColor, value: color, range: r) }
            backgrounds.removeAll()
        }
        flash = nil
    }

    private func publish(index: Int, first: Int) {
        guard let input else { return }
        let end =
            input.style.scrolling
            ? text.contentOffset.y + bounds.height >= text.contentSize.height - 2 : index == pages.count - 1
        let status = PageStatus(offsets: pages.map(\.offset), index: index, first: first, end: end)
        guard status != lastStatus else { return }
        lastStatus = status
        DispatchQueue.main.async { [weak self] in
            if self?.input?.target.id == input.target.id { input.report(status) }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !refreshing, !navigating, !pages.isEmpty else { return }
        // UIKit can scroll a selection into view even with the pan gesture disabled.
        // In paged mode the page origin must stay on a line boundary.
        if input?.style.scrolling != true {
            if abs(text.contentOffset.y - pageY) > 0.5 {
                text.setContentOffset(CGPoint(x: 0, y: pageY), animated: false)
            }
            return
        }
        let y = max(0, text.contentOffset.y)
        let index = pages.lastIndex { $0.y <= y + 1 } ?? 0
        let glyph = text.layoutManager.glyphIndex(for: CGPoint(x: 1, y: y + 2), in: text.textContainer)
        if glyph < text.layoutManager.numberOfGlyphs {
            offset = text.layoutManager.characterIndexForGlyph(at: glyph)
            publish(index: index, first: offset)
            selection.didScroll()
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard input?.style.scrolling == true, text.selectedRange.length == 0, !selection.active else { return }
        if scrollView.contentOffset.y < -65 { input?.turn(-1) }
        if scrollView.contentOffset.y > max(0, scrollView.contentSize.height - bounds.height) + 65 { input?.turn(1) }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if input?.style.scrolling == true { selection.cancel(); input?.beginScrolling() }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pagePan {
            let velocity = pagePan.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y) && text.selectedRange.length == 0 && !selection.active
        }
        if gestureRecognizer is UISwipeGestureRecognizer {
            return !pagePan.isEnabled && text.selectedRange.length == 0 && !selection.active
        }
        if gestureRecognizer is UITapGestureRecognizer && text.isSelectable { return text.selectedRange.length == 0 }
        return true
    }

    // A selectable UITextView also recognizes the first tap on a word. Leave
    // selection gestures intact while allowing the page to receive that tap.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer is UITapGestureRecognizer && otherGestureRecognizer is UITapGestureRecognizer
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        input?.turn(gesture.direction == .left ? 1 : -1)
    }

    private func removeSlide() {
        slide?.removeFromSuperview()
        slide = nil
    }

    private func showSlide(_ direction: Int) {
        if let slide, slide.direction == direction && !slide.settling { return }
        removeSlide()
        guard let next = PageSlide(surface: self, direction: direction) else { return }
        addSubview(next)
        slide = next
    }

    private func settle(_ direction: Int, commit: Bool, velocity: CGFloat = 0) {
        slide?.settle(commit: commit, velocity: velocity) { [weak self, weak slide] in
            if self?.slide === slide { self?.removeSlide() }
        }
        if commit { input?.turn(direction) }
    }

    @objc private func panPage() {
        let drag = PageDrag(
            distance: pagePan.translation(in: self).x, velocity: pagePan.velocity(in: self).x,
            width: bounds.width + 2 * (input?.style.margin ?? 0))
        switch pagePan.state {
        case .began, .changed:
            showSlide(drag.direction)
            slide?.follow(drag.distance)
        case .ended:
            showSlide(drag.direction)
            settle(drag.direction, commit: drag.commits, velocity: drag.velocity)
        case .failed, .cancelled: removeSlide()
        default: break
        }
    }

    func mark(at point: CGPoint) -> Mark? {
        guard let input, text.frame.contains(point) else { return nil }
        let p = text.convert(point, from: self)
        let layout = text.layoutManager
        let glyph = layout.glyphIndex(for: p, in: text.textContainer)
        guard glyph < layout.numberOfGlyphs,
            layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(p)
        else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        return input.marks.last {
            guard let range = $0.range(in: input.target.location.chapter, length: text.textStorage.length) else {
                return false
            }
            return NSLocationInRange(index, range)
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let input else { return }
        let point = gesture.location(in: self)
        if selection.handle(at: point) != nil { return }
        if let mark = mark(at: point) {
            selection.activate(mark)
            return
        }
        if selection.active {
            selection.cancel()
            return
        }
        let p = gesture.location(in: text)
        let layout = text.layoutManager
        let glyph = layout.glyphIndex(for: p, in: text.textContainer)
        if glyph < layout.numberOfGlyphs,
            layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(p)
        {
            let index = layout.characterIndexForGlyph(at: glyph)
            if let chapter = text.textStorage.attribute(.bookChapter, at: index, effectiveRange: nil) as? Int,
                input.chapters.indices.contains(chapter)
            {
                input.followContents(chapter)
                return
            }
            if text.textStorage.attribute(.attachment, at: index, effectiveRange: nil) != nil,
                let name = input.chapter.spans.first(where: {
                    $0.face.image != nil && NSLocationInRange(index, $0.range)
                })?.face.image
            {
                input.showPicture(input.directory.appending(path: name))
                return
            }
            if let link = text.attributedText.attribute(.link, at: index, effectiveRange: nil) {
                if !text.isSelectable, let url = URL(string: String(describing: link)),
                    let scheme = url.scheme, ["http", "https"].contains(scheme)
                {
                    UIApplication.shared.open(url)
                }
                return
            }
        }
        let ratio = p.x / max(1, bounds.width)
        if !input.style.scrolling && (ratio < 0.23 || ratio > 0.77) {
            let direction = ratio < 0.5 ? -1 : 1
            if input.slides { showSlide(direction) }
            settle(direction, commit: true)
        } else {
            input.toggle()
        }
    }

    // VoiceOver can still use the system text rotor and edit menu.
    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement])
        -> UIMenu?
    {
        guard let input, range.length > 0, NSMaxRange(range) <= textView.attributedText.length else { return nil }
        let highlight = UIAction(title: "Выделить", image: UIImage(systemName: "highlighter")) { [weak self] _ in
            self?.text.selectedRange = NSRange(location: range.location, length: 0)
            self?.selection.select(range: range, colors: true)
        }
        let note = UIAction(title: "Заметка", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            self?.text.selectedRange = NSRange(location: range.location, length: 0)
            let quote = (input.chapter.text as NSString).substring(with: range)
            input.edit(
                Mark(location: Location(chapter: input.target.location.chapter, offset: range.location), quote: quote))
        }
        return UIMenu(children: [highlight, note] + suggestedActions)
    }
}
