import PDFKit
import UIKit

/// Reflow by paragraph, keeping the ordering of PDFKit's Unicode lines.
/// Coordinates also restore list markers that were painted as a separate column.
struct PDFText {
    private struct Row {
        var block: PrintBlock
        var rect: CGRect
        var text: String
        var isolated = false
        var column = 0
    }

    private(set) var book = PrintBook()
    private var remaining = 120 * 1024 * 1024
    private var mayContinue = false
    let base: CGFloat
    let directory: URL

    init(base: CGFloat, directory: URL) {
        self.base = base
        self.directory = directory
    }

    mutating func add(_ page: PDFPage, value: NSAttributedString, number: Int, outline: String?) throws {
        let graphics = page.pageRef.map(PDFGraphics.init)
        let crop = page.bounds(for: .cropBox)
        var rows = [Row]()
        var markers = [(index: Int, row: Row)]()
        let string = value.string as NSString
        var start = 0
        while start < string.length {
            var end = 0, content = 0
            string.getLineStart(nil, end: &end, contentsEnd: &content, for: NSRange(location: start, length: 0))
            guard end > start else { break }
            defer { start = end }
            var a = start, b = content
            while a < b && string.character(at: a) <= 32 { a += 1 }
            while b > a && string.character(at: b - 1) <= 32 { b -= 1 }
            guard a < b else { continue }
            // Some print drivers draw several item numbers first. PDFKit
            // joins them to an unrelated line even across different baselines.
            while a < b, (48...57).contains(string.character(at: a)), markers.count < 512 {
                let prefix = string.range(
                    of: #"^\d{1,3}[.)]\s+"#, options: [.anchored, .regularExpression],
                    range: NSRange(location: a, length: b - a))
                let next = NSMaxRange(prefix)
                guard prefix.length > 0, next < b,
                    let mark = page.selection(for: NSRange(location: a, length: 1))?.bounds(for: page),
                    let rest = page.selection(for: NSRange(location: next, length: 1))?.bounds(for: page),
                    abs(mark.midY - rest.midY) > base * 0.6
                else { break }
                let text = string.substring(with: prefix).trimmed
                let marker = Row(block: PrintBlock(runs: [(text, Face())], page: number), rect: mark, text: text)
                markers.append((rows.count, marker))
                a = next
            }
            let range = NSRange(location: a, length: b - a)
            let label = string.substring(with: range)
            // PDF character indices can follow paint order (including a footer
            // painted first). Selection ranges use the Unicode reading order.
            let rect =
                page.selection(for: range)?.bounds(for: page)
                ?? page.characterBounds(at: a).union(page.characterBounds(at: b - 1))
            if (rect.minY < crop.minY + crop.height * 0.08 || rect.maxY > crop.maxY - crop.height * 0.08),
                label.count <= 5, label.allSatisfy(\.isNumber), string.length > 10
            {
                continue
            }
            let hints = graphics?.styles(at: rect, length: range.length) ?? []
            var position = a
            var spans = [(String, Face)]()
            func append(_ length: Int, _ hint: PDFGraphics.Weight?) {
                let r = NSRange(location: position, length: min(length, b - position))
                guard r.length > 0 else { return }
                position += r.length
                value.enumerateAttributes(in: r) { attrs, run, _ in
                    let font = attrs[.font] as? UIFont
                    let traits = font?.fontDescriptor.symbolicTraits ?? []
                    let face = Face(
                        bold: traits.contains(.traitBold) || hint?.bold == true,
                        italic: traits.contains(.traitItalic) || hint?.italic == true,
                        underline: (attrs[.underlineStyle] as? Int ?? 0) > 0,
                        scale: max(0.65, min(2.4, (font?.pointSize ?? base) / base)),
                        family: font?.familyName)
                    let text = string.substring(with: run)
                    if spans.last?.1 == face { spans[spans.count - 1].0 += text } else { spans.append((text, face)) }
                }
            }
            for (n, hint) in hints {
                // PDF byte counts need not be UTF-16 boundaries.
                if position + n < b, (0xdc00...0xdfff).contains(string.character(at: position + n)) { break }
                append(n, hint)
            }
            append(b - position, nil)
            let row = Row(block: PrintBlock(runs: spans, page: number), rect: rect, text: label)
            if label.count <= 4, markers.count < 512,
                label.range(of: #"^\d{1,3}[.)]$"#, options: .regularExpression) != nil
            {
                markers.append((rows.count, row))
            } else {
                rows.append(row)
            }
        }
        if !markers.isEmpty {
            for (index, marker) in markers.reversed() {
                if let i = rows.firstIndex(where: {
                    abs($0.rect.midY - marker.rect.midY) < base * 0.5 && $0.rect.minX > marker.rect.maxX
                        && $0.rect.minX - marker.rect.minX < base * 6
                }) {
                    let prefix = marker.text + " "
                    rows[i].block.runs[0].0 = prefix + rows[i].block.runs[0].0
                    rows[i].text = prefix + rows[i].text
                    rows[i].rect = rows[i].rect.union(marker.rect)
                } else {
                    rows.insert(marker, at: index)
                }
            }
            // Leave multi-column reading order alone.
            if rows.filter({ $0.rect.width > crop.width * 0.52 }).count > rows.count / 2 {
                rows.sort { $0.rect.midY > $1.rect.midY }
            }
        }
        let left = rows.map(\.rect.minX).min() ?? crop.minX
        let right = rows.map(\.rect.maxX).max() ?? crop.maxX
        let center = (left + right) * 0.5
        let width = max(1, right - left)
        // In comparisons, PDFKit can give us the left column followed by
        // the right. Use each column's own margins when joining wrapped lines.
        let leftLines = rows.filter { $0.rect.maxX < center && $0.rect.width > width * 0.36 }
        let rightLines = rows.filter { $0.rect.minX > center && $0.rect.width > width * 0.36 }
        let innerLeft = leftLines.map(\.rect.maxX).max() ?? center
        let innerRight = rightLines.map(\.rect.minX).min() ?? center
        let columns = leftLines.count >= 3 && rightLines.count >= 3 && innerRight - innerLeft > base
        for i in rows.indices {
            let r = rows[i].rect, t = rows[i].text, f = rows[i].block.face
            let column = columns ? (r.maxX < center ? 1 : (r.minX > center ? 2 : 0)) : 0
            rows[i].column = column
            let middle = column == 1 ? (left + innerLeft) * 0.5 : (column == 2 ? (innerRight + right) * 0.5 : center)
            let centered =
                r.width < width * (column == 0 ? 0.87 : 0.39) && abs(r.midX - middle) < max(width * 0.032, base * 0.6)
            let title =
                t.looksLikeHeading || t.isDisplayTitle || (t.count < 90 && (f.scale > 1.36 || (f.bold && centered)))
            let caption = f.scale < 0.9 && centered
            let standalone = centered || title || t.contains("……") || t.contains("....")
            rows[i].isolated = standalone
            if centered { rows[i].block.format { $0.block = caption ? .caption : .centered } }
            if f.bold && centered && !title && !caption {
                rows[i].block.format { $0.heading = 3 }
            }
        }
        if let pageRef = page.pageRef, let graphics {
            for rect in graphics.figures.sorted(by: { $0.midY > $1.midY }) {
                try Task.checkCancellation()
                guard let image = PDFGraphics.render(rect, page: pageRef) else { continue }
                try addPicture(image, to: &rows, rect: rect, page: number)
            }
        }
        if let outline, !rows.isEmpty { mayContinue = false; rows[0].block.outline = outline }
        for i in rows.indices {
            guard book.blocks.count < 200_000 else { throw ImportError.large }
            let row = rows[i]
            let columnChanged = i > 0 && rows[i - 1].column != row.column
            let margin = row.column == 2 ? innerRight : left
            let sameInset = i > 0 && abs(rows[i - 1].rect.minX - row.rect.minX) < base * 0.5
            let interrupted = book.blocks.last?.runs.last?.0.hasSuffix("-") == true
            let indented = row.rect.minX > margin + base * 1.1 && !sameInset && !interrupted
            let gap = i > 0 && rows[i - 1].rect.minY - row.rect.maxY > base * 1.4
            let list = row.text.prefix(8).range(of: #"^(?:\d+[.)]|[•▪])\s"#, options: .regularExpression) != nil
            let caption = i > 0 && row.block.face.block == .caption && rows[i - 1].block.face.block == .caption
            let continued = mayContinue && (!row.isolated || (interrupted && row.text.first?.isLowercase == true))
            let join = !book.blocks.isEmpty && !gap && !columnChanged && (caption || (continued && !indented && !list))
            if join {
                let last = book.blocks.count - 1
                let index = book.blocks[last].runs.count - 1
                let before = book.blocks[last].runs[index].0
                let broken =
                    (before.hasSuffix("-") || before.hasSuffix("\u{ad}")) && before.dropLast().last?.isLetter == true
                    && row.text.first?.isLowercase == true
                if broken {
                    if !Self.keepsHyphen(before: before, after: row.text) {
                        book.blocks[last].runs[index].0.removeLast()
                    }
                } else {
                    book.blocks[last].runs[index].0 += " "
                }
                for part in row.block.runs {
                    let j = book.blocks[last].runs.count - 1
                    if book.blocks[last].runs[j].1 == part.1 {
                        book.blocks[last].runs[j].0 += part.0
                    } else {
                        book.blocks[last].runs.append(part)
                    }
                }
            } else {
                book.blocks.append(row.block)
            }
            let full = row.rect.maxX > (row.column == 1 ? innerLeft : right) - max(base * 2, width * 0.08)
            mayContinue =
                !row.isolated && (full || row.text.hasSuffix("-"))
                && (i + 1 < rows.count || row.text.last.map { !".!?…»".contains($0) } == true)
        }
    }

    private static func keepsHyphen(before: String, after: String) -> Bool {
        guard before.last == "-" else { return false }
        let word = before.dropLast().split(whereSeparator: { !$0.isLetter }).last?.lowercased()
        let suffix = after.prefix(while: \.isLetter).lowercased()
        if ["то", "либо", "нибудь", "таки", "ка"].contains(suffix) { return true }
        return ["кое", "из", "по", "во", "в", "всё", "все"].contains(word)
    }

    private mutating func addPicture(_ data: Data, to rows: inout [Row], rect: CGRect, page: Int) throws {
        guard data.count <= remaining else { throw ImportError.large }
        remaining -= data.count
        let name = UUID().uuidString + ".png"
        try data.write(to: directory.appending(path: name))
        let block = PrintBlock(runs: [("\u{fffc}", Face(image: name, block: .centered))], page: page)
        let index = rows.firstIndex { $0.rect.midY < rect.midY } ?? rows.count
        rows.insert(Row(block: block, rect: rect, text: "", isolated: true), at: index)
    }

    mutating func recognized(_ text: String, number: Int, outline: String?) {
        mayContinue = false
        var entry = outline
        for line in text.split(whereSeparator: \.isNewline) {
            book.blocks.append(PrintBlock(runs: [(String(line), Face())], outline: entry, page: number))
            entry = nil
        }
    }
}
