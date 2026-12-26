import Foundation
import PDFKit

enum BooksTransfer {
    typealias Clip = BooksPackage.Clip

    struct Update {
        var fraction: Double?
        var phrase = ""
        var finished: Bool
        var clips: [Clip] = []
    }

    struct Report {
        var books = 0
        var placed = 0
        var unplaced = 0
        var skipped = 0
        var missingAnnotations = false

        var message: String {
            var lines = ["Книг обработано — \(books)", "Новых выделений — \(placed)"]
            if unplaced > 0 { lines.append("Без точного места — \(unplaced). Их можно найти в разделе «Заметки».") }
            if skipped > 0 { lines.append("Недоступных или неподдерживаемых книг — \(skipped).") }
            if missingAnnotations { lines.append("На Mac не удалось прочитать данные заметок.") }
            return lines.joined(separator: "\n")
        }

        mutating func record(_ book: Book, replacing old: Book?) {
            books += 1
            placed += max(0, book.marks.count - (old?.marks.count ?? 0))
            unplaced += max(0, (book.unplaced?.count ?? 0) - (old?.unplaced?.count ?? 0))
        }
    }

    // Work on the pasted text only. If a byline isn't present, look for a
    // sufficiently long unique excerpt. Always show the result before saving.
    static func suggestedBook(_ raw: String, books: [Book], files: LibraryFiles) -> Book? {
        let lines = raw.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isEmpty }
        var titles = Set<String>()
        for i in lines.indices {
            for prefix in ["отрывок из", "excerpt from"] where lines[i].lowercased().hasPrefix(prefix) {
                var name = String(lines[i].dropFirst(prefix.count)).trimmingCharacters(
                    in: CharacterSet(charactersIn: ": \t"))
                if name.isEmpty, i + 1 < lines.count { name = lines[i + 1] }
                if !name.isEmpty { titles.insert(BooksScan.normalized(name)) }
            }
        }
        if !titles.isEmpty {
            guard titles.count == 1 else { return nil }
            let candidates = books.filter { titles.contains(BooksScan.normalized($0.title)) }
            return candidates.count == 1 ? candidates.first : nil
        }
        guard let quote = parse(raw).first(where: { $0.quote.count >= 16 })?.quote else { return nil }
        var matched: Book?
        for book in books {
            guard !Task.isCancelled else { return nil }
            let found = autoreleasepool {
                guard let chapters = try? files.read(book.id) else { return false }
                return TextIndex(chapters).match(quote) != nil
            }
            if found {
                guard matched == nil else { return nil }
                matched = book
            }
        }
        return matched
    }

    // Only use user-provided text. There is no background access to the pasteboard.
    static func parse(_ raw: String) -> [Clip] {
        let cleaned = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #"\n[ \t]*\n+"#, with: "\n\n", options: .regularExpression)
        var entries: [Clip] = []
        for block in cleaned.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n").map(\.trimmed)
            let content = lines.prefix { line in
                let value = line.lowercased()
                return ![
                    "отрывок из", "excerpt from", "этот материал может быть защищен",
                    "этот материал может быть защищён", "this material may be protected",
                ].contains(where: value.hasPrefix)
            }
            var quote = "", note = ""
            func finish() {
                let text = quote.trimmed, comment = note.trimmed
                guard !text.isEmpty || !comment.isEmpty else { return }
                let id = LibraryFiles.identifier(Data((text.oneLine + "\u{0}" + comment).utf8))
                entries.append(Clip(id: "paste-" + id, quote: text, note: comment))
                quote = ""; note = ""
            }
            var closed = false
            for line in content where !line.isEmpty {
                let tag = ["Комментарий:", "Заметка:", "Note:", "Comment:"].first {
                    line.lowercased().hasPrefix($0.lowercased())
                }
                if let tag {
                    note += "\n" + line.dropFirst(tag.count).trimmingCharacters(in: .whitespaces)
                    closed = true
                } else if let last = ["«": "»", "“": "”", "„": "“", "\"": "\""][String(line.prefix(1))],
                    let end = line.dropFirst().lastIndex(of: Character(last))
                {
                    if closed && !quote.isEmpty { finish() }
                    if !closed && !quote.isEmpty { note = quote }
                    quote = String(line[line.index(after: line.startIndex)..<end])
                    note += "\n" + line[line.index(after: end)...]
                    closed = true
                } else if closed {
                    note += "\n" + line
                } else {
                    quote += "\n" + (line.hasPrefix("> ") ? String(line.dropFirst(2)) : line)
                }
            }
            finish()
        }
        return entries
    }

    /// Keep the original chapter text. A synthetic paragraph between chapters is never an anchor.
    struct TextIndex {
        let text: NSString
        let starts: [Int]
        init(_ chapters: [Chapter]) {
            var offsets: [Int] = [], count = 0
            for chapter in chapters {
                offsets.append(count)
                count += chapter.text.utf16.count + 2
            }
            starts = offsets
            text = chapters.map(\.text).joined(separator: "\n\n") as NSString
        }

        func match(_ phrase: String) -> Mark? {
            let words = phrase.split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty, phrase.utf16.count <= text.length + 4096 else { return nil }
            let pattern = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                let found = regex.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length))?
                    .range
            else { return nil }
            // ICU can report a second truncated match when the search starts
            // on a low surrogate inside the same emoji.
            let after = NSMaxRange(text.rangeOfComposedCharacterSequence(at: found.location))
            guard
                regex.firstMatch(in: text as String, range: NSRange(location: after, length: text.length - after))
                    == nil
            else { return nil }
            let span = text.rangeOfComposedCharacterSequences(for: found)
            guard let first = starts.lastIndex(where: { $0 <= span.location }),
                let last = starts.lastIndex(where: { $0 < NSMaxRange(span) })
            else { return nil }
            let start = Location(chapter: first, offset: span.location - starts[first])
            var mark = Mark(location: start, quote: text.substring(with: span))
            if last != first { mark.end = Location(chapter: last, offset: NSMaxRange(span) - starts[last]) }
            return mark
        }
    }

    static func position(_ fraction: Double, book: Book, chapters: [Chapter]) -> Location {
        var loc = book.location(at: fraction)
        if book.contains(loc) {
            loc.offset =
                (chapters[loc.chapter].text as NSString).rangeOfComposedCharacterSequence(at: loc.offset).location
        }
        return loc
    }

    static func apply(_ update: Update, to book: Book, chapters: [Chapter]) throws -> Book {
        guard chapters.map({ $0.text.utf16.count }) == book.lengths else { throw ImportError.damaged }
        var result = book
        if !update.phrase.trimmed.isEmpty {
            let index = TextIndex(chapters)
            let phrase = parse(update.phrase).first?.quote ?? update.phrase
            guard let anchor = index.match(phrase) else {
                throw ImportError(
                    "Не нашлось единственного совпадения. Скопируйте более длинную фразу из этой книги или укажите процент."
                )
            }
            result.position = anchor.location
            result.lastRead = Date()
        } else if let fraction = update.fraction {
            result.position = position(fraction, book: book, chapters: chapters)
            result.lastRead = Date()
        }
        if update.finished != book.finished { result.completionChanged = Date() }
        result.finished = update.finished
        try add(update.clips, to: &result, chapters: chapters)
        return result
    }

    static func add(_ clips: [Clip], to book: inout Book, chapters: [Chapter]) throws {
        guard !clips.isEmpty else { return }
        let index = TextIndex(chapters)
        var known = Set(book.marks.compactMap(\.importID) + (book.unplaced ?? []).map(\.id))
        var loose = book.unplaced ?? []
        let colors: [Int: Ink] = [1: .mint, 2: .sky, 3: .honey, 4: .rose, 5: .lilac]
        for clip in clips {
            try Task.checkCancellation()
            guard known.insert(clip.id).inserted, !clip.quote.trimmed.isEmpty || !clip.note.trimmed.isEmpty else {
                continue
            }
            guard var mark = index.match(clip.quote) else { loose.append(clip); continue }
            if book.marks.contains(where: {
                $0.location == mark.location && $0.upperBound == mark.upperBound && $0.note == clip.note
            }) {
                continue
            }
            mark.localOnly = true
            mark.importID = clip.id
            mark.note = clip.note
            mark.color = colors[clip.style] ?? .honey
            mark.modified = clip.modified ?? Date()
            book.marks.append(mark)
        }
        book.unplaced = loose.isEmpty ? nil : loose
    }

    static func pdfNotes(_ url: URL) throws -> [Clip] {
        guard let pdf = PDFDocument(url: url) else { return [] }
        var notes: [Clip] = []
        for pageIndex in 0..<pdf.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = pdf.page(at: pageIndex) else { return }
                for (i, annotation) in page.annotations.enumerated() {
                    let kind = annotation.type ?? ""
                    guard ["Highlight", "Underline", "StrikeOut", "Text", "FreeText"].contains(kind) else { continue }
                    let note = annotation.contents?.trimmed ?? ""
                    var quote = ""
                    if kind != "Text" && kind != "FreeText" {
                        quote = page.selection(for: annotation.bounds)?.string?.trimmed ?? ""
                    }
                    guard !quote.isEmpty || !note.isEmpty else { continue }
                    notes.append(
                        Clip(
                            id: "pdf-\(pageIndex)-\(i)", quote: quote, note: note == quote ? "" : note,
                            modified: annotation.modificationDate))
                }
            }
        }
        return notes
    }
}
