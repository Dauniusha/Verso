import Foundation

/// A paragraph is kept separate from a chapter until the next line is known.
/// Printed books often put the chapter number and its name on different lines.
struct PrintBlock {
    var runs: [(String, Face)]
    var outline: String?
    var page: Int?
    var text: String { runs.map(\.0).joined().oneLine }
    var face: Face { runs.first(where: { !$0.0.trimmed.isEmpty })?.1 ?? Face() }

    mutating func format(_ body: (inout Face) -> Void) {
        for i in runs.indices where runs[i].1.image == nil { body(&runs[i].1) }
    }
}

struct PrintBook {
    var blocks = [PrintBlock]()

    private func titlePage() -> (title: Int, author: Int)? {
        let start = blocks.indices.prefix(7).filter { blocks[$0].face.image == nil }
        guard start.count >= 2 else { return nil }
        let a = start[0], b = start[1]
        let author = blocks[a].text, name = blocks[b].text
        guard (2...5).contains(author.split(separator: " ").count), author.count < 64,
            author.first?.isUppercase == true, !author.looksLikeHeading,
            !name.looksLikeHeading, name.isDisplayTitle, blocks[b].face.scale > 1.1 || blocks[b].face.bold
        else { return nil }
        return (b, a)
    }

    private func printedContents(_ lines: [String]) -> Range<Int>? {
        guard
            let start = lines.prefix(120).firstIndex(where: {
                ["содержание", "оглавление", "contents", "table of contents"].contains($0.lowercased())
            })
        else { return nil }
        let candidates = (start + 1)..<min(lines.count, start + 300)
        // Page leaders are reliable boundaries even when the table continues onto another page.
        let leaders = candidates.prefix(while: { lines[$0].count < 200 }).filter {
            lines[$0].contains("……") || lines[$0].contains("....")
        }
        if leaders.count >= 3, let end = leaders.last { return start..<(end + 1) }
        guard
            let end = candidates.first(where: {
                lines[$0].looksLikeHeading && !lines[$0].isChapterNumber && lines[$0].lowercased() != "библиография"
                    && lines.indices.contains($0 + 1) && (lines[$0 + 1].isDisplayTitle || lines[$0 + 1].count > 120)
            })
        else { return nil }
        return start..<end
    }

    func compose(title fallback: String, author byline: String = "") throws -> Manuscript {
        let lines = blocks.map(\.text)
        let opening = titlePage()
        let title = opening.map { lines[$0.title].sentenceCase } ?? fallback
        let author = opening.map { lines[$0.author] } ?? byline
        let contents = printedContents(lines)
        let outline = blocks.contains { $0.outline != nil }
        let numbered = lines.indices.filter { contents?.contains($0) != true && lines[$0].isChapterNumber }
        let writer = Composer(title)
        writer.split(opening != nil ? "Титульный лист" : title)
        var subtitle = Set<Int>()
        var entries = [String: Int]()
        var tocChapter: Int?
        var lastPage = 1
        for i in blocks.indices {
            try Task.checkCancellation()
            var block = blocks[i]
            let text = lines[i]
            let face = block.face
            let inTable = contents?.contains(i) == true
            let isLabel = text.isChapterNumber
            let isFront = opening?.title == i || opening?.author == i
            let numeral = numbered.isEmpty && text.isRomanNumeral && (face.bold || face.block == .centered)
            let structural =
                numeral || (text.looksLikeHeading && (text.lowercased() != "заключение" || i > (numbered.last ?? -1)))
            var name = block.outline
            let strong = face.bold || face.scale > 1.35 || face.heading > 0
            let display = text.isDisplayTitle && !inTable
            let large = face.scale >= 1.4 && text.count < 95 && !isFront && !inTable
            if !outline && !inTable && !subtitle.contains(i) && !isFront {
                if structural || ((1...2).contains(face.heading) && (opening == nil || i > (opening?.title ?? 0) + 1))
                    || (numbered.isEmpty && large)
                {
                    var heading = text.sentenceCase
                    if i + 1 < lines.count, isLabel || structural, !lines[i + 1].looksLikeHeading,
                        lines[i + 1].isDisplayTitle
                            || (isLabel && (blocks[i + 1].face.block == .centered || blocks[i + 1].face.bold)
                                && lines[i + 1].count < 110)
                    {
                        subtitle.insert(i + 1)
                        var second = lines[i + 1]
                        if second.hasSuffix(":"), i + 2 < lines.count, lines[i + 2].isDisplayTitle,
                            !lines[i + 2].looksLikeHeading
                        {
                            second += " " + lines[i + 2]
                            subtitle.insert(i + 2)
                        }
                        heading += (isLabel ? ". " : " ") + (isLabel ? second.sentenceCase : second.lowercased())
                    }
                    name = heading
                }
            }
            if !outline, let page = block.page, numbered.isEmpty && page >= lastPage + 25, name == nil {
                name = "Страница \(page)"
            }
            if contents?.lowerBound == i && !outline { name = text.sentenceCase }
            if let name {
                writer.split(name)
                if let page = block.page { lastPage = page }
                if contents?.lowerBound == i { tocChapter = writer.chapters.count }
                entries[text.lowercased()] = writer.chapters.count
                entries[name.lowercased()] = writer.chapters.count
                if subtitle.contains(i + 1) {
                    entries[lines[i + 1].lowercased()] = writer.chapters.count
                    if subtitle.contains(i + 2) { entries[lines[i + 2].lowercased()] = writer.chapters.count }
                    if isLabel, let n = text.split(separator: " ").last, Int(n) != nil {
                        entries["\(n). " + lines[i + 1].lowercased()] = writer.chapters.count
                    }
                }
            }
            if inTable && contents?.lowerBound != i {
                let cleaned = text.replacingOccurrences(
                    of: #"[.…]{3,}\s*\d+\s*$"#, with: "", options: .regularExpression)
                if text != cleaned { block.runs = [(cleaned, face)] }
                block.format {
                    $0.heading = 0; $0.scale = min(1, $0.scale)
                }
            } else if opening?.title == i || opening?.author == i {
                block.format {
                    $0.block = .centered
                    $0.scale = opening?.title == i ? 1.42 : 1.1
                    $0.bold = true
                }
            } else if structural || subtitle.contains(i) || face.heading > 0 || large || (display && text.count >= 5)
                || (strong && text.count < 90 && face.block == .centered) || contents?.lowerBound == i
            {
                let level = isLabel || (name != nil && !outline) ? 1 : max(face.heading, 2)
                block.format {
                    $0.heading = level
                    $0.bold = true
                    $0.scale = max(min(1.6, $0.scale), level == 1 || subtitle.contains(i) ? 1.22 : 1.08)
                    if isLabel || subtitle.contains(i) { $0.block = .centered }
                }
            } else if text.hasPrefix("«") && text.count > 40
                && text.suffix(100).range(of: #"»[.,]?(?:\s*\([^()]{1,85}\))?[.!?]?$"#, options: .regularExpression)
                    != nil
            {
                block.format { $0.block = .quotation }
            } else if text.range(of: #"^(?:\d{1,3}[.)]|[•▪])\s+"#, options: .regularExpression) != nil {
                block.format { $0.block = .list }
            }
            writer.paragraph()
            for (s, style) in block.runs { try writer.write(s, style) }
        }
        var chapters = try writer.finish()
        if let n = tocChapter, chapters.indices.contains(n) {
            linkEntries(&chapters[n], entries: entries, index: n)
        }
        return Manuscript(title: title, author: author, chapters: chapters)
    }

    /// Keep a printed table readable without hard-coded print page numbers.
    /// Only unambiguous entries get a local tap target.
    private func linkEntries(_ chapter: inout Chapter, entries: [String: Int], index: Int) {
        let text = chapter.text as NSString
        var position = 0
        while position < text.length {
            var end = 0, content = 0
            text.getLineStart(nil, end: &end, contentsEnd: &content, for: NSRange(location: position, length: 0))
            guard end > position else { break }
            let range = NSRange(location: position, length: content - position)
            let label = text.substring(with: range).lowercased()
            let key = label.replacingOccurrences(of: #"^\d{1,3}[.)]\s*"#, with: "", options: .regularExpression)
            let spaced = label.replacingOccurrences(
                of: #"^(приложение|глава|часть)(\d)"#, with: "$1 $2", options: .regularExpression)
            if let target = entries[spaced] ?? entries[key], target > index {
                chapter.spans.append(.init(offset: position, length: range.length, face: Face(destination: target)))
            }
            position = end
        }
    }
}
