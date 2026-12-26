import Foundation

/// Use the same word boundaries for dragging on a page and stepping in the editor.
enum QuoteWords {
    private static let regex = try! NSRegularExpression(pattern: #"[^\s\p{P}]+(?:[-’'][^\s\p{P}]+)*"#)

    static func ranges(in text: String, range: NSRange) -> [NSRange] {
        regex.matches(in: text, range: range).map(\.range)
    }
}

/// A temporary continuous slice for adjusting the two ends of one annotation.
/// All offsets are UTF-16. The inserted paragraph between chapters is never an anchor.
struct QuoteSelection {
    enum Edge { case start, end }
    private struct Segment {
        let chapter: Int
        let span: NSRange
    }
    let text: NSString
    private let segments: [Segment]
    private let words: [NSRange]
    let original: Mark
    let initial: NSRange

    init(chapters: [Chapter], mark: Mark) throws {
        let first = mark.location, last = mark.upperBound
        guard chapters.indices.contains(first.chapter), chapters.indices.contains(last.chapter),
            first < last, first.offset >= 0, first.offset < chapters[first.chapter].text.utf16.count,
            last.offset > 0, last.offset <= chapters[last.chapter].text.utf16.count
        else { throw ImportError("Не удалось найти границы выделения в книге.") }

        let start = max(0, first.chapter - 1), stop = min(chapters.count - 1, last.chapter + 1)
        var string = "", spans = [Segment](), offset = 0
        for index in start...stop {
            if index > start { string += "\n\n"; offset += 2 }
            let chapter = chapters[index].text
            spans.append(Segment(chapter: index, span: NSRange(location: offset, length: chapter.utf16.count)))
            string += chapter
            offset += chapter.utf16.count
        }
        let a = spans[first.chapter - start].span.location + first.offset
        let b = spans[last.chapter - start].span.location + last.offset
        original = mark
        segments = spans
        text = string as NSString
        initial = text.rangeOfComposedCharacterSequences(for: NSRange(location: a, length: b - a))
        // Punctuation between two words travels with the selection, without
        // consuming an extra step or cutting a composed emoji in two.
        words = QuoteWords.ranges(in: string, range: NSRange(location: 0, length: offset))
    }

    private func trimmedRange(_ proposed: NSRange) -> NSRange? {
        guard proposed.location >= 0, proposed.location < text.length, proposed.length > 0,
            proposed.length <= text.length - proposed.location
        else { return nil }
        let expanded = text.rangeOfComposedCharacterSequences(for: proposed)
        let content = CharacterSet.whitespacesAndNewlines.inverted
        let start = text.rangeOfCharacter(from: content, options: [], range: expanded)
        guard start.location != NSNotFound else { return nil }
        let end = text.rangeOfCharacter(from: content, options: [.backwards], range: expanded)
        return text.rangeOfComposedCharacterSequences(for: NSUnionRange(start, end))
    }

    func locations(_ range: NSRange) -> (start: Location, end: Location)? {
        guard let actual = trimmedRange(range),
            let from = segments.first(where: { NSLocationInRange(actual.location, $0.span) }),
            let to = segments.first(where: { NSLocationInRange(NSMaxRange(actual) - 1, $0.span) })
        else { return nil }
        return (
            Location(chapter: from.chapter, offset: actual.location - from.span.location),
            Location(chapter: to.chapter, offset: NSMaxRange(actual) - to.span.location)
        )
    }

    func updated(_ range: NSRange, color: Ink) -> Mark? {
        guard let actual = trimmedRange(range), let endpoints = locations(actual) else { return nil }
        var result = original
        result.location = endpoints.start
        result.end = endpoints.end.chapter == endpoints.start.chapter ? nil : endpoints.end
        result.quote = text.substring(with: actual)
        result.color = color
        return result
    }

    func moving(_ edge: Edge, in range: NSRange, to position: Int) -> NSRange {
        let a = edge == .start ? max(0, position) : range.location
        let b = edge == .end ? min(text.length, position) : NSMaxRange(range)
        guard a < b else { return range }
        return trimmedRange(NSRange(location: a, length: b - a)) ?? range
    }

    func step(_ edge: Edge, in range: NSRange, forward: Bool) -> NSRange {
        let endpoint = edge == .start ? range.location : NSMaxRange(range)
        func boundary(_ word: NSRange) -> Int { edge == .start ? word.location : NSMaxRange(word) }
        var low = 0, high = words.count
        while low < high {
            let mid = (low + high) / 2
            let point = boundary(words[mid])
            if point < endpoint || (forward && point == endpoint) { low = mid + 1 } else { high = mid }
        }
        let i = forward ? low : low - 1
        guard words.indices.contains(i) else { return range }
        return moving(edge, in: range, to: boundary(words[i]))
    }

    func tapped(_ index: Int, in range: NSRange) -> NSRange {
        guard let word = words.first(where: { NSMaxRange($0) > index }) ?? words.last else { return range }
        if NSMaxRange(word) <= range.location
            || (word.location < NSMaxRange(range)
                && abs(word.location - range.location) < abs(NSMaxRange(range) - NSMaxRange(word)))
        {
            return moving(.start, in: range, to: word.location)
        }
        return moving(.end, in: range, to: NSMaxRange(word))
    }
}
