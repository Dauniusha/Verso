import Foundation

/// Anchors live in the book, even when only one handle is on the current page.
/// Only materialize the quote on release, never on every movement of the finger.
struct InlineQuote {
    typealias Edge = QuoteSelection.Edge
    let original: Mark?
    private(set) var span: Range<Location>

    init(chapter: Int, word: NSRange, existing: Mark?) {
        original = existing
        if let existing {
            span = existing.location..<existing.upperBound
        } else {
            span =
                Location(chapter: chapter, offset: word.location)..<Location(chapter: chapter, offset: NSMaxRange(word))
        }
    }

    mutating func move(_ edge: Edge, chapter: Int, word: NSRange) {
        let start = edge == .start ? Location(chapter: chapter, offset: word.location) : span.lowerBound
        let end = edge == .end ? Location(chapter: chapter, offset: NSMaxRange(word)) : span.upperBound
        if start < end { span = start..<end }
    }

    /// The fixed end must remain in the selection when dragging back over a page break.
    func canTurn(_ direction: Int, moving edge: Edge, page: Range<Location>) -> Bool {
        if edge == .end && direction < 0 { return span.lowerBound < page.lowerBound }
        if edge == .start && direction > 0 { return span.upperBound > page.upperBound }
        return true
    }

    func mark(in chapters: [Chapter]) -> Mark? {
        guard chapters.indices.contains(span.lowerBound.chapter),
            chapters.indices.contains(span.upperBound.chapter)
        else { return nil }
        var parts = [String]()
        for index in span.lowerBound.chapter...span.upperBound.chapter {
            let text = chapters[index].text as NSString
            guard let part = span.slice(in: index, length: text.length) else { return nil }
            parts.append(text.substring(with: part))
        }
        let quote = parts.joined(separator: "\n\n")
        guard !quote.trimmed.isEmpty else { return nil }
        var mark = original ?? Mark(location: span.lowerBound, quote: quote)
        mark.location = span.lowerBound
        mark.quote = quote
        mark.end = span.lowerBound.chapter == span.upperBound.chapter ? nil : span.upperBound
        return mark
    }
}

/// A dwell is consumed by a single turn. Lift, or move back into the text, to arm it again.
struct EdgeHold {
    static let seconds: TimeInterval = 0.6
    private(set) var direction: Int?
    private(set) var consumed = false

    mutating func update(y: CGFloat, height: CGFloat) {
        let zone = min(22, height / 4)
        if consumed {
            guard y > zone + 12 && y < height - zone - 12 else { return }
            consumed = false
        }
        direction = y <= zone ? -1 : (y >= height - zone ? 1 : nil)
    }

    mutating func consume() {
        direction = nil
        consumed = true
    }
}
