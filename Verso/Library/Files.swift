import UIKit
import CryptoKit
import UniformTypeIdentifiers
import ImageIO

struct LibraryFiles: Sendable {
    let root: URL
    init(root: URL = URL.applicationSupportDirectory.appending(path: "Polya")) { self.root = root }
    static let samples = ["Beacon", "Orchard", "Range", "Orbit"].compactMap {
        Bundle.main.url(forResource: $0, withExtension: "epub")
    }
    static let sampleIDs = Set(
        samples.compactMap { url -> String? in
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return identifier(data)
        })
    static func identifier(_ raw: Data) -> String {
        SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    }

    static let types: [UTType] = ["epub", "pdf", "doc", "docx", "rtf", "txt"].compactMap {
        UTType(filenameExtension: $0)
    }
    static let packageType = UTType(exportedAs: "dev.polya.reader.books", conformingTo: .data)
    var catalog: URL { root.appending(path: "library.json") }
    func folder(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }
    func original(_ book: Book) -> URL { folder(book.id).appending(path: "Original." + book.format.lowercased()) }
    func cover(_ id: String) -> URL { folder(id).appending(path: "cover.jpg") }

    func read(_ id: String) throws -> [Chapter] {
        let data = try Data(contentsOf: folder(id).appending(path: "chapters.json"), options: .mappedIfSafe)
        return try JSONDecoder().decode([Chapter].self, from: data)
    }

    func save(_ value: Catalog) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(
            to: catalog, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func importBook(
        _ source: URL, known: Set<String>, fallbackTitle: String? = nil, onPage: (Int, Int) -> Void = { _, _ in }
    ) throws -> Book {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let format = source.pathExtension.lowercased()
        let title = fallbackTitle ?? source.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        let scratch = root.appending(path: ".import-" + UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { if fm.fileExists(atPath: scratch.path) { try? fm.removeItem(at: scratch) } }
        let local = scratch.appending(path: "Original." + format)
        var problem: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &problem) { url in
            do {
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw ImportError.damaged }
                guard (info.fileSize ?? 0) <= 512 * 1024 * 1024 else { throw ImportError.large }
                try fm.copyItem(at: url, to: local)
            } catch { failure = error }
        }
        if let error = failure ?? problem { throw error }
        let raw = try Data(contentsOf: local, options: .mappedIfSafe)
        let id = Self.identifier(raw)
        if known.contains(id) { throw ImportError("Эта книга уже есть в библиотеке.") }
        try Task.checkCancellation()
        var book: Manuscript
        switch format {
        case "epub":
            book = try EPUBDecoder(raw, title: title, directory: scratch).decode(fallback: title)
        case "pdf": book = try Documents.pdf(local, title: title, directory: scratch, onPage: onPage)
        case "docx": book = try Documents.docx(raw, title: title, directory: scratch)
        case "doc" where raw.starts(with: [0xd0, 0xcf]):
            book = try LegacyWord(raw).decode(title: title, directory: scratch)
            book.notice =
                "DOC адаптирован для чтения. Таблицы, формулы и сложную вёрстку можно сверить с оригиналом."
        case "doc" where raw.starts(with: [0x50, 0x4b]):
            book = try Documents.docx(raw, title: title, directory: scratch)
        case "doc", "txt", "rtf":
            guard raw.count <= 32 * 1024 * 1024 else { throw ImportError.large }
            if format == "doc", let root = try? Element.parse(raw, html: true), let body = root.all("body").first,
                !raw.starts(with: "{\\rtf".utf8), body.children.contains(where: { !$0.tag.isEmpty })
            {
                let writer = Composer(title)
                func walk(_ item: Element, _ face: Face) throws {
                    var face = face
                    if ["script", "style"].contains(item.tag) { return }
                    if ["h1", "h2"].contains(item.tag) { try writer.heading(item.text); return }
                    if ["b", "strong"].contains(item.tag) { face.bold = true }
                    if ["i", "em"].contains(item.tag) { face.italic = true }
                    if ["p", "br", "div"].contains(item.tag) { writer.paragraph() }
                    if item.tag.isEmpty { try writer.write(item.value, face) }
                    for node in item.children { try walk(node, face) }
                }
                try walk(body, Face())
                book = Manuscript(title: title, chapters: try writer.finish())
            } else {
                book = try Documents.plain(raw, title: title)
            }
        default: throw ImportError("Выберите EPUB, PDF, DOC, DOCX, RTF или TXT.")
        }
        try Task.checkCancellation()
        if let data = book.cover, let image = Self.thumbnail(data, pixels: 720) {
            try image.jpegData(compressionQuality: 0.9)?.write(to: scratch.appending(path: "cover.jpg"))
        }
        try JSONEncoder().encode(book.chapters).write(to: scratch.appending(path: "chapters.json"))
        var result = Book(
            id: id, title: book.title, author: book.author, format: format.uppercased(),
            chapterTitles: book.chapters.map(\.title), lengths: book.chapters.map { $0.text.utf16.count },
            imported: Date(), notice: book.notice)
        if format == "pdf" {
            let clips = try BooksTransfer.pdfNotes(local)
            if !clips.isEmpty {
                try BooksTransfer.add(clips, to: &result, chapters: book.chapters)
            }
        }
        let target = folder(id)
        // An interrupted earlier import may have committed the files but not the index.
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: scratch)
        } else {
            try fm.moveItem(at: scratch, to: target)
        }
        return result
    }

    static func thumbnail(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
