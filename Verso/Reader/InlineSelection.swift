import UIKit

/// One gesture owner survives every page and chapter turn. Only the displayed
/// text is replaced, so iOS never has to transfer a live touch to a new view.
@MainActor final class InlineSelection: NSObject, UIGestureRecognizerDelegate {
    private typealias Edge = QuoteSelection.Edge
    private unowned let surface: TextSurface
    private var text: UITextView { surface.text }
    private var input: ReadingSurface? { surface.input }
    private var chapter: Int { input?.target.location.chapter ?? 0 }
    private let start = SelectionHandle(top: true, inline: true)
    private let end = SelectionHandle(top: false, inline: true)
    private let fill = CAShapeLayer()
    private let drag = UIPanGestureRecognizer()
    private let press = UILongPressGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private var quote: InlineQuote?
    private var quickEdit = false
    private var masked: (range: NSRange, attributes: NSAttributedString)?
    private var area = CGRect.null
    private var words = [NSRange]()
    private var visible = NSRange()
    private var dragged: Edge?
    private var origin = CGPoint.zero
    private var correction = CGPoint.zero
    private var finger = CGPoint.zero
    private var turnPoint = CGPoint.zero
    private var hold = EdgeHold()
    private var timer: Task<Void, Never>?
    private var scrolling: Timer?
    private var turning: (id: UUID, direction: Int, edge: Edge)?
    var active: Bool { quote != nil }

    init(surface: TextSurface) {
        self.surface = surface
    }

    func install(tap: UITapGestureRecognizer) {
        surface.layer.insertSublayer(fill, below: text.layer)
        for marker in [start, end] {
            marker.isHidden = true
            surface.addSubview(marker)
        }
        drag.addTarget(self, action: #selector(dragHandle))
        drag.maximumNumberOfTouches = 1
        press.addTarget(self, action: #selector(pressText))
        press.minimumPressDuration = 0.35
        press.allowableMovement = 14
        doubleTap.addTarget(self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        for gesture in [drag, press, doubleTap] {
            gesture.delegate = self
            surface.addGestureRecognizer(gesture)
        }
        tap.require(toFail: doubleTap)
        text.panGestureRecognizer.require(toFail: drag)
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(stopTracking), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(
            self, selector: #selector(voiceOverChanged), name: UIAccessibility.voiceOverStatusDidChangeNotification,
            object: nil)
    }

    @objc private func voiceOverChanged() {
        cancel()
        text.isSelectable = UIAccessibility.isVoiceOverRunning
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !text.isSelectable else { return false }
        let point = touch.location(in: surface)
        if gestureRecognizer === drag { return handle(at: point) != nil }
        if gestureRecognizer === doubleTap && active { return quote?.original != nil && text.frame.contains(point) }
        return !active && text.frame.contains(point)
    }

    func handle(at point: CGPoint) -> SelectionHandle? {
        [start, end].filter { !$0.isHidden && $0.frame.contains(point) }
            .min {
                hypot($0.center.x - point.x, $0.center.y - point.y)
                    < hypot($1.center.x - point.x, $1.center.y - point.y)
            }
    }

    private func readPage() {
        guard let input, let status = surface.lastStatus else { return }
        let length = text.textStorage.length
        if input.style.scrolling {
            let glyphs = text.layoutManager.glyphRange(forBoundingRect: text.bounds, in: text.textContainer)
            visible = text.layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        } else {
            let start = status.offsets[status.index]
            let stop = status.index + 1 < status.offsets.count ? status.offsets[status.index + 1] : length
            visible = NSRange(location: start, length: stop - start)
        }
        words = QuoteWords.ranges(in: input.chapter.text, range: visible)
    }

    private func word(at point: CGPoint, exact: Bool) -> NSRange? {
        guard visible.length > 0 else { return nil }
        let layout = text.layoutManager
        let hit = CGPoint(
            x: max(0, min(text.bounds.width - 1, point.x)),
            y: max(0, min(text.bounds.height - 1, point.y)) + text.contentOffset.y)
        let glyph = layout.glyphIndex(for: hit, in: text.textContainer)
        guard glyph < layout.numberOfGlyphs else { return nil }
        if exact
            && !layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).insetBy(dx: -4, dy: -3).contains(
                hit)
        {
            return nil
        }
        let index = min(NSMaxRange(visible) - 1, max(visible.location, layout.characterIndexForGlyph(at: glyph)))
        if let match = words.first(where: { NSLocationInRange(index, $0) }) { return match }
        let source = text.textStorage.string as NSString
        let token = source.rangeOfComposedCharacterSequence(at: index)
        if !exact && !source.substring(with: token).trimmed.isEmpty { return token }
        func distance(_ word: NSRange) -> Int { max(word.location - index, index - NSMaxRange(word) + 1) }
        return words.min { distance($0) < distance($1) } ?? token
    }

    private func begin(at point: CGPoint) {
        guard let input else { return }
        readPage()
        guard let word = word(at: point, exact: true) else { return }
        let existing = input.marks.last {
            guard let slice = $0.range(in: chapter, length: text.textStorage.length) else { return false }
            return NSIntersectionRange(slice, word).length > 0
        }
        surface.clearFlash()
        quote = InlineQuote(chapter: chapter, word: word, existing: existing)
        maskOriginal()
        origin = point
        correction = .zero
        input.tools(nil)
        draw()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func select(range: NSRange, colors: Bool) {
        readPage()
        quote = InlineQuote(chapter: chapter, word: range, existing: nil)
        draw()
        showTools(colors: colors)
    }

    func activate(_ mark: Mark) {
        if quote?.original?.id == mark.id {
            quickEdit = true
            showTools()
            return
        }
        cancel(notify: false)
        surface.clearFlash()
        readPage()
        quote = InlineQuote(chapter: chapter, word: mark.range, existing: mark)
        quickEdit = true
        maskOriginal()
        draw()
        showTools()
    }

    @objc private func doubleTapped() {
        let point = doubleTap.location(in: surface)
        guard let input else { return }
        let saved = surface.mark(at: point)
        // A newly extended part of an unsaved draft isn't in the library yet.
        let onDraft = quote?.original != nil && (fill.path?.contains(point) == true || quote?.original?.id == saved?.id)
        if let mark = onDraft ? quote?.mark(in: input.chapters) : saved {
            cancel()
            input.edit(mark)
            return
        }
        if active { cancel(); return }
        begin(at: point)
        showTools()
    }

    @objc private func pressText() {
        let point = press.location(in: surface)
        switch press.state {
        case .began: begin(at: point)
        case .changed:
            guard let quote else { return }
            if dragged == nil {
                guard hypot(point.x - origin.x, point.y - origin.y) >= 8,
                    let word = word(at: point, exact: false)
                else { return }
                dragged = Location(chapter: chapter, offset: word.location) < quote.span.lowerBound ? .start : .end
            }
            track(point)
        case .ended, .cancelled, .failed: stopTracking()
        default: break
        }
    }

    @objc private func dragHandle() {
        let point = drag.location(in: surface)
        switch drag.state {
        case .began:
            let delta = drag.translation(in: surface)
            let touch = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
            guard let marker = handle(at: touch) else { return }
            dragged = marker === start ? .start : .end
            correction = CGPoint(x: marker.anchor.x - touch.x, y: marker.anchor.y - touch.y)
            input?.tools(nil)
            track(point)
        case .changed: track(point)
        case .ended, .cancelled, .failed: stopTracking()
        default: break
        }
    }

    private func track(_ point: CGPoint) {
        guard let dragged, turning == nil, let input else { return }
        // A short chapter can put the stationary finger in the middle of
        // the next page. Wait for deliberate movement before extending again.
        if hold.consumed && hypot(point.x - turnPoint.x, point.y - turnPoint.y) < 18 { return }
        finger = point
        let previous = hold.direction
        hold.update(y: point.y, height: text.frame.height)
        guard !hold.consumed else { return }
        let hit = CGPoint(x: point.x + correction.x, y: point.y + correction.y)
        if let word = word(at: hit, exact: false) {
            quote?.move(dragged, chapter: chapter, word: word)
            draw()
        }
        if previous != hold.direction { stopWaiting() }
        guard let direction = hold.direction else { return }
        if input.style.scrolling && canScroll(direction) {
            startScrolling()
        } else if timer == nil, destination(direction: direction, edge: dragged) != nil {
            waitForTurn(direction, edge: dragged)
        }
    }

    private func canScroll(_ direction: Int) -> Bool {
        direction < 0
            ? text.contentOffset.y > 0.5 : text.contentOffset.y + text.bounds.height < text.contentSize.height - 0.5
    }

    private func startScrolling() {
        guard scrolling == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollStep() }
        }
        scrolling = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func scrollStep() {
        guard let direction = hold.direction, active else { stopWaiting(); return }
        if canScroll(direction) {
            let y = text.contentOffset.y + CGFloat(direction) * 5
            text.contentOffset.y = max(0, min(text.contentSize.height - text.bounds.height, y))
        } else {
            scrolling?.invalidate()
            scrolling = nil
        }
        track(finger)
    }

    func didScroll() {
        guard active && input?.style.scrolling == true else { return }
        readPage()
        draw()
    }

    private func destination(direction: Int, edge: Edge) -> Location? {
        guard let input, let status = surface.lastStatus, let quote else { return nil }
        let lower = Location(chapter: chapter, offset: visible.location)
        let upper = Location(chapter: chapter, offset: NSMaxRange(visible))
        guard quote.canTurn(direction, moving: edge, page: lower..<upper) else { return nil }
        let index = status.index + direction
        if !input.style.scrolling && status.offsets.indices.contains(index) {
            return Location(chapter: chapter, offset: status.offsets[index])
        }
        let next = chapter + direction
        guard input.chapters.indices.contains(next) else { return nil }
        return Location(chapter: next, offset: direction > 0 ? 0 : max(0, input.chapters[next].text.utf16.count - 1))
    }

    private func waitForTurn(_ direction: Int, edge: Edge) {
        (edge == .start ? start : end).indicateHold(true)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(EdgeHold.seconds)) } catch { return }
            guard let self, self.surface.window != nil, self.hold.direction == direction,
                self.dragged == edge, let location = self.destination(direction: direction, edge: edge)
            else { return }
            self.stopWaiting()
            self.hold.consume()
            self.turnPoint = self.finger
            let jump = Jump(location: location)
            self.turning = (jump.id, direction, edge)
            self.input?.selectionTurn(jump)
        }
    }

    private func stopWaiting() {
        scrolling?.invalidate()
        scrolling = nil
        timer?.cancel()
        timer = nil
        start.indicateHold(false)
        end.indicateHold(false)
    }

    func willNavigate(to jump: Jump) {
        if jump.id != turning?.id && active { cancel(notify: false) }
    }

    func willReplaceText() { masked = nil }

    func didLayout() {
        guard active else { return }
        readPage()
        maskOriginal()
        if let turning, turning.id == input?.target.id {
            self.turning = nil
            let forward = turning.direction > 0
            let first = forward ? words.first : words.last
            if let word = first ?? fallbackWord(forward: forward) {
                quote?.move(turning.edge, chapter: chapter, word: word)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        draw()
        if dragged == nil {
            DispatchQueue.main.async { [weak self] in self?.showTools() }
        }
    }

    private func fallbackWord(forward: Bool) -> NSRange? {
        guard visible.length > 0 else { return nil }
        let index = forward ? visible.location : NSMaxRange(visible) - 1
        return (text.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: index)
    }

    @objc private func stopTracking() {
        stopWaiting()
        hold = EdgeHold()
        dragged = nil
        showTools()
    }

    private func showTools(colors: Bool = false) {
        guard dragged == nil, turning == nil, let input, let quote,
            let mark = quote.mark(in: input.chapters)
        else { return }
        let changed = quote.original.map { $0.location != mark.location || $0.upperBound != mark.upperBound } ?? false
        input.tools(
            SelectionPopup(
                mark: mark, rect: area, editing: quote.original != nil,
                quickEdit: quickEdit, changed: changed, colors: colors,
                dismiss: { [weak self] in self?.cancel() }))
    }

    func cancel(notify: Bool = true) {
        guard active else { return }
        stopWaiting()
        restoreOriginal()
        turning = nil
        hold = EdgeHold()
        dragged = nil
        quote = nil
        quickEdit = false
        draw()
        if notify { input?.tools(nil) }
    }

    // Hide the old paint while resizing a saved note. Preserve all original
    // runs, including overlapping highlights and underlines from the book.
    private func maskOriginal() {
        let storage = text.textStorage
        guard masked == nil, let original = quote?.original,
            let range = original.range(in: chapter, length: storage.length)
        else { return }
        masked = (range, storage.attributedSubstring(from: range))
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: range)
        if !original.note.isEmpty {
            storage.removeAttribute(.underlineColor, range: range)
            storage.removeAttribute(.underlineStyle, range: range)
        }
        storage.endEditing()
    }

    private func restoreOriginal() {
        guard let masked else { return }
        self.masked = nil
        let storage = text.textStorage
        storage.beginEditing()
        masked.attributes.enumerateAttributes(in: NSRange(location: 0, length: masked.range.length)) {
            attributes, part, _ in
            storage.setAttributes(
                attributes, range: NSRange(location: masked.range.location + part.location, length: part.length))
        }
        storage.endEditing()
    }

    /// Paint only the visible glyphs. This doesn't change pagination, stored
    /// highlights or the text layout under the finger.
    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        start.isHidden = true
        end.isHidden = true
        fill.path = nil
        area = .null
        guard let quote, let slice = quote.span.slice(in: chapter, length: text.textStorage.length) else { return }
        let range = NSIntersectionRange(slice, visible)
        guard range.length > 0 else { return }
        let layout = text.layoutManager
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let path = UIBezierPath()
        let offset = text.contentOffset.y
        let viewport = text.frame
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: text.textContainer)
        { rect, _ in
            let local = rect.offsetBy(dx: 0, dy: -offset).intersection(viewport)
            if !local.isEmpty { path.append(UIBezierPath(rect: local)) }
        }
        area = path.bounds
        fill.frame = surface.bounds
        let dark = input?.style.dark == true
        if let original = quote.original {
            fill.fillColor = original.color.ui.withAlphaComponent(dark ? 0.30 : 0.40).cgColor
        } else {
            fill.fillColor = UIColor(hex: dark ? 0xFFA179 : 0xC25934).withAlphaComponent(0.23).cgColor
        }
        fill.path = path.cgPath
        if quote.span.lowerBound.chapter == chapter && slice.location == range.location {
            position(start, at: range.location)
        }
        if quote.span.upperBound.chapter == chapter && NSMaxRange(slice) == NSMaxRange(range) {
            position(end, at: NSMaxRange(range) - 1)
        }
    }

    private func position(_ marker: SelectionHandle, at index: Int) {
        let layout = text.layoutManager
        let character = (text.textStorage.string as NSString).rangeOfComposedCharacterSequence(at: index)
        let glyphs = layout.glyphRange(forCharacterRange: character, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: text.textContainer)
            .offsetBy(dx: 0, dy: -text.contentOffset.y)
        guard rect.intersects(text.frame) else { return }
        marker.lineHeight = rect.height
        marker.center = CGPoint(x: marker.top ? rect.minX : rect.maxX, y: rect.midY + (marker.top ? -9 : 9))
        marker.isHidden = false
    }
}
