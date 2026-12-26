import Vision
import ImageIO

/// Only titles with an unambiguous reading status on the same row of the Books
/// list are proposed. Screen images and unrelated OCR results are never saved.
enum BooksScan {
    struct Line {
        let text: String
        let box: CGRect  // normalized coordinates, origin at the top left
    }
    enum Status: Equatable {
        case finished, percent(Int)

        var label: String {
            switch self {
            case .finished: "Прочитано"
            case .percent(let value): "\(value) %"
            }
        }
    }
    struct Suggestion: Identifiable {
        let book: Book
        let status: Status
        var id: String { book.id }
        var selected: Bool {
            switch status {
            case .finished: !book.finished
            case .percent(let value): !book.finished && value > Int((book.fraction(book.position) * 100).rounded())
            }
        }
    }

    static func recognize(_ data: Data) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(data: data, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let rect = observation.boundingBox
            return Line(text: text, box: CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height))
        }
    }

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func status(_ text: String) -> Status? {
        let value = normalized(text)
        if ["прочитано", "прочтено", "прочитана", "завершено", "finished", "completed"].contains(where: {
            value == $0 || value.hasSuffix(" " + $0)
        }) && !value.contains("не проч") && !value.contains("not finished") {
            return .finished
        }
        guard let range = text.range(of: #"(?<![\d.,])(?:100|[1-9]?\d)\s*%"#, options: .regularExpression),
            let number = Int(text[range].filter(\.isNumber))
        else { return nil }
        return number == 100 ? .finished : .percent(number)
    }

    static func matches(_ lines: [Line], books: [Book]) -> [Suggestion] {
        let catalog = Dictionary(grouping: books, by: { normalized($0.title) })
        let rows = lines.sorted { $0.box.minY < $1.box.minY }
        let labels = rows.map { normalized($0.text) }
        let titles: [(Int, Book?)] = rows.indices.compactMap { i in
            let key = labels[i]
            guard !key.isEmpty else { return nil }
            var found = catalog[key]
            if found == nil,
                let next = rows.indices.first(where: { j in
                    rows[j].box.midY > rows[i].box.maxY && rows[j].box.midY - rows[i].box.midY < 0.036
                        && abs(rows[j].box.minX - rows[i].box.minX) < 0.025
                })
            {
                found = catalog[key + " " + labels[next]]
            }
            if found == nil {
                let possible = catalog.keys.filter { title in
                    guard title.count >= 5 else { return false }
                    if key.hasPrefix(title + " ") && status(rows[i].text) != nil { return true }
                    return key.count >= 12 && (rows[i].text.hasSuffix("…") || rows[i].text.hasSuffix("..."))
                        && title.hasPrefix(key)
                }
                if possible.count == 1 { found = catalog[possible[0]] }
            }
            guard let found else { return nil }
            return (i, found.count == 1 ? found.first : nil)
        }
        var output: [Suggestion] = []
        for line in rows {
            guard let value = status(line.text) else { continue }
            let candidates = titles.filter { i, _ in
                let box = rows[i].box
                let delta = line.box.midY - box.midY
                return delta >= -0.009 && delta < min(0.095, max(0.062, box.height * 5.2))
                    && line.box.minX >= box.minX - 0.14
            }
            guard let (idx, book) = candidates.last, let book else { continue }
            let title = rows[idx].box
            // Ignore grid layouts with two different columns on the same row.
            if candidates.dropLast().contains(where: { abs(rows[$0.0].box.midY - title.midY) < 0.012 }) { continue }
            if rows.contains(where: { row in
                row.box.midY > title.midY + 0.035 && row.box.maxY < line.box.minY
                    && abs(row.box.minX - title.minX) < 0.04 && row.box.height >= title.height * 0.88
            }) {
                continue
            }
            output.append(Suggestion(book: book, status: value))
        }
        return unique(output)
    }

    static func unique(_ matches: [Suggestion]) -> [Suggestion] {
        let byBook = Dictionary(grouping: matches, by: \.id)
        var seen: Set<String> = []
        return matches.filter { suggestion in
            seen.insert(suggestion.id).inserted
                && byBook[suggestion.id]?.allSatisfy { $0.status == suggestion.status } == true
        }
    }
}
