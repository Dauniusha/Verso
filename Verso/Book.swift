import Foundation

enum AppIdentity {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Версо"
    static let openLabel = "Открыть в \(name)"
}

struct Book: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let author: String
    let format: String
    let chapterTitles: [String]
    let lengths: [Int]
    let imported: Date
    var lastRead: Date?
    var position = Location()
    var finished = false
    var favorite = false
    var bookmarks: [Location] = []
    var marks: [Mark] = []
    var notice: String?
    var unplaced: [BooksPackage.Clip]?
    var appleAsset: String?
    var completionChanged: Date?

    // Keep the original sample bytes and IDs so old links keep opening at the same place.
    var byline: String {
        guard author == "Редакция Полей", LibraryFiles.sampleIDs.contains(id) else { return author }
        return "Редакция «\(AppIdentity.name)»"
    }

    var total: Int { lengths.reduce(0, +) }
    var progress: Double { finished ? 1 : fraction(position) }
    func fraction(_ location: Location) -> Double {
        min(1, Double(lengths.prefix(location.chapter).reduce(0, +) + location.offset) / Double(max(total, 1)))
    }
    func location(at fraction: Double) -> Location {
        var offset = Int(Double(max(0, total - 1)) * min(1, max(0, fraction)))
        for (i, length) in lengths.enumerated() {
            if offset < length { return Location(chapter: i, offset: offset) }
            offset -= length
        }
        return Location()
    }
    func contains(_ loc: Location) -> Bool {
        lengths.indices.contains(loc.chapter) && (0..<lengths[loc.chapter]).contains(loc.offset)
    }
}

struct Location: Codable, Hashable, Comparable {
    var chapter = 0
    var offset = 0  // Always UTF-16, in the unstyled chapter.
    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.chapter, lhs.offset) < (rhs.chapter, rhs.offset)
    }
}

enum Ink: String, Codable, CaseIterable {
    case honey = "Жёлтый", mint = "Мятный", sky = "Голубой", rose = "Розовый", lilac = "Сиреневый"
}

struct Mark: Identifiable, Hashable, Codable {
    var id = UUID()
    var location: Location
    var quote: String
    var note = ""
    var color: Ink = .honey
    var path = ""
    var modified = Date()
    var revision = UUID()
    var receipt: UUID?
    // Only needed for selections spanning chapter boundaries. End is exclusive.
    var end: Location?
    var shareManually: Bool?
    var localOnly: Bool?
    var importID: String?
    var upperBound: Location { end ?? Location(chapter: location.chapter, offset: location.offset + quote.utf16.count) }
    func range(in chapter: Int, length: Int) -> NSRange? {
        guard location < upperBound else { return nil }
        return (location..<upperBound).slice(in: chapter, length: length)
    }
    var range: NSRange { NSRange(location: location.offset, length: quote.utf16.count) }
    var needsSync: Bool { localOnly != true && shareManually != true && revision != receipt }
    func link(in book: Book) -> URL {
        URL(
            string:
                "polya-reader://read/\(book.id)/\(location.chapter)/\(location.offset)/\(id.uuidString)?length=\(range.length)"
        )!
    }
}

extension Range where Bound == Location {
    func slice(in chapter: Int, length: Int) -> NSRange? {
        guard chapter >= lowerBound.chapter, chapter <= upperBound.chapter else { return nil }
        let start = chapter == lowerBound.chapter ? lowerBound.offset : 0
        let stop = chapter == upperBound.chapter ? upperBound.offset : length
        guard start >= 0, start < stop, stop <= length else { return nil }
        return NSRange(location: start, length: stop - start)
    }
}

struct Anchor: Equatable {
    let bookID: String
    let location: Location
    let markID: UUID
    let length: Int
    init?(_ url: URL) {
        let p = url.pathComponents
        guard url.scheme == "polya-reader", url.host == "read", p.count == 5,
            let chapter = Int(p[2]), let offset = Int(p[3]), chapter >= 0, offset >= 0,
            let id = UUID(uuidString: p[4])
        else { return nil }
        bookID = p[1]
        location = Location(chapter: chapter, offset: offset)
        markID = id
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: {
            $0.name == "length"
        })?.value
        length = max(1, Int(value ?? "") ?? 1)
    }
}

enum Typeface: String, Codable, CaseIterable {
    case original = "Из книги", georgia = "Georgia", palatino = "Palatino", times = "Times", sans = "Системный",
        avenir = "Avenir", mono = "Menlo", charter = "Charter"
}

enum Paper: String, Codable, CaseIterable {
    case white = "Снег", cream = "Бумага", sand = "Песок", green = "Шалфей", grey = "Графит", black = "Ночь"
    case bold = "Акцент", focus = "Фокус"

    // Keep the original raw values as persistent keys in the library.
    var label: String {
        switch self {
        case .white: "Оригинал"
        case .grey: "Тишина"
        case .sand: "Покой"
        default: rawValue
        }
    }
}

enum ReadingAppearance: String, Codable, CaseIterable {
    case theme = "Как в теме", light = "Светлое", dark = "Тёмное", system = "Как на iPhone"
}

enum ReadingMode: String, CaseIterable {
    case slide = "Слайд"
    case instant = "Без анимации"
    case scroll = "Прокрутка"
}

struct Typesetting: Codable, Equatable {
    var font = Typeface.original
    var size: Double = 20
    var spacing: Double = 1.24
    var tracking: Double = 0
    var paragraph: Double = 10
    var margin: Double = 24
    var justified = false
    var hyphens = true
    var page: Paper = .cream
    var scrolling = false
    var heavy = false
    // Optional additions keep existing library.json files readable.
    var wordSpacing: Double?
    var appearance: ReadingAppearance?

    static func preset(_ paper: Paper) -> Self {
        var result = Self(page: paper)
        switch paper {
        case .white: result.font = .original
        case .cream: break
        case .sand: result.font = .palatino; result.spacing = 1.32
        case .green: result.font = .avenir; result.spacing = 1.34
        case .grey: result.font = .georgia
        case .black: result.font = .sans; result.heavy = true
        case .bold: result.font = .sans; result.heavy = true
        case .focus: result.font = .avenir; result.spacing = 1.4; result.tracking = 0.4; result.margin = 30
        }
        return result
    }

    func resolved(systemDark: Bool) -> Self {
        var result = self
        if appearance == .system { result.appearance = systemDark ? .dark : .light }
        return result
    }
}

struct Catalog: Codable {
    var books: [Book] = []
    var style = Typesetting()
    var sync = SyncOptions()
    var pending: Transfer?
    var themeStyles: [String: Typesetting]?
    var readingBrightness: Double?
    var slidePages: Bool?
}

// The imported text never changes when the user changes reading preferences.
struct Chapter: Codable, Hashable {
    var title: String
    var text = ""
    var spans: [Span] = []

    struct Span: Codable, Hashable {
        var offset: Int
        var length: Int
        let face: Face
        var range: NSRange { NSRange(location: offset, length: length) }
    }
}

struct Face: Codable, Hashable {
    enum Block: String, Codable { case centered, right, quotation, caption, list }
    var bold = false
    var italic = false
    var underline = false
    var scale = 1.0
    var family: String?
    var heading = 0
    var image: String?
    var href: String?
    var block: Block?
    var destination: Int?
}

struct Manuscript {
    var title: String
    var author = ""
    var chapters: [Chapter] = []
    var cover: Data?
    var notice: String?
}

struct ImportError: LocalizedError {
    var errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
    static let damaged = ImportError("Структура файла повреждена или не поддерживается.")
    static let locked = ImportError("Книга защищена. Для импорта нужна копия без пароля и DRM.")
    static let noText = ImportError("В документе не удалось найти текст для чтения.")
    static let large = ImportError("Документ слишком велик для обработки на этом устройстве.")
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var oneLine: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    var looksLikeHeading: Bool {
        count < 110
            && (isChapterNumber
                || range(
                    of:
                        #"^(?:пролог|эпилог|введение|предисловие|заключение|послесловие|библиография|prologue|epilogue|foreword|introduction)[.:\s]*$"#,
                    options: [.regularExpression, .caseInsensitive]) != nil)
    }

    var isChapterNumber: Bool {
        count < 150
            && range(
                of:
                    #"^(?:глава|часть|раздел|книга|приложение|chapter|part|section|book|appendix)\s+(?:\d{1,4}|[ivxlcdm]{1,9}|[а-яё]+ая|[а-яё]+ый|one|two|three|four|five|six|seven|eight|nine|ten)(?:[.:)]?\s*|[.:)]\s+.+|\s+[—–-]\s+.+)$"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    var isRomanNumeral: Bool {
        count < 12 && range(of: #"^[IVXLCDM]{1,9}[.:]?$"#, options: .regularExpression) != nil
    }

    var isDisplayTitle: Bool {
        count < 125 && filter(\.isLetter).count >= 4 && self == uppercased()
            && !contains("……") && !contains("....")
    }

    var sentenceCase: String {
        guard isDisplayTitle else { return self }
        return prefix(1).uppercased() + dropFirst().lowercased()
    }
}

/// Turns blocks from all the decoders into the same local edition.
final class Composer {
    private(set) var chapters = [Chapter]()
    private var current = Chapter(title: "")
    private var count = 0
    private var total = 0
    private var paragraphStart = true
    private var pendingSpace = false
    private var fallback: String
    init(_ fallback: String) { self.fallback = fallback }

    func split(_ name: String) {
        if count > 0 { chapters.append(current) }
        current = Chapter(title: name.oneLine.isEmpty ? fallback : String(name.oneLine.prefix(180)))
        count = 0
        paragraphStart = true
        pendingSpace = false
    }

    func paragraph() {
        paragraphStart = true
        pendingSpace = false
    }

    func heading(_ title: String, level: Int = 1, newChapter: Bool = true, source: Face = Face()) throws {
        if newChapter { split(title) }
        paragraph()
        var face = source
        face.bold = true
        face.heading = level
        face.scale = max(face.scale, level == 1 ? 1.55 : 1.24)
        try write(title, face)
        paragraph()
    }

    func write(_ value: String, _ face: Face = Face()) throws {
        let text = value.oneLine
        if text.isEmpty {
            if !value.isEmpty && !paragraphStart { pendingSpace = true }
            return
        }
        if paragraphStart && count > 110_000 { split("\(current.title) · продолжение") }
        if paragraphStart && count > 0 {
            current.text += "\n"
            count += 1
        } else if !paragraphStart && (pendingSpace || value.first?.isWhitespace == true) {
            current.text += " "
            count += 1
        }
        let length = text.utf16.count
        total += length
        guard total < 20_000_000, chapters.count < 15_000, current.spans.count < 200_000 else {
            throw ImportError.large
        }
        if face != Face() {
            current.spans.append(.init(offset: count, length: length, face: face))
        }
        current.text += text
        count += length
        pendingSpace = value.last?.isWhitespace == true
        paragraphStart = false
    }

    func finish() throws -> [Chapter] {
        split("")
        guard !chapters.isEmpty else { throw ImportError.noText }
        return chapters
    }
}
