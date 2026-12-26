import Foundation

/// Shared with the macOS export utility. Only the manifest has a name for each
/// book. No paths from the Mac are stored or used to create files on the phone.
struct BooksPackage: Codable {
    static let magic = Data("VERSOBOOKS/1\n".utf8)
    static let maxHeader = 32 * 1024 * 1024
    static let maxBook = 512 * 1024 * 1024

    struct Clip: Codable, Hashable, Identifiable {
        let id: String
        var quote: String
        var note: String
        var style: Int = 0
        var modified: Date?
    }
    struct Item: Codable {
        let asset: String
        let title: String
        let format: String
        var bytes = 0
        var progress: Double?
        var finished: Bool?
        var opened: Date?
        var clips: [Clip] = []
    }
    var books: [Item] = []
    var omitted = 0
    var missingAnnotations = false

    enum Issue: LocalizedError {
        case damaged, tooLarge
        var errorDescription: String? {
            switch self {
            case .damaged: "Не удалось прочитать перенос из Apple Книг. Создайте новый файл на Mac."
            case .tooLarge: "Слишком большой перенос. Разделите библиотеку на несколько частей."
            }
        }
    }

    private func validate() throws {
        guard books.count <= 10000, (0...10000000).contains(omitted) else { throw Issue.tooLarge }
        for item in books {
            guard ["epub", "pdf"].contains(item.format), !item.asset.isEmpty,
                !item.title.isEmpty, item.title.utf8.count <= 4096,
                (1...Self.maxBook).contains(item.bytes),
                (0...1).contains(item.progress ?? 0), item.clips.count <= 20000,
                item.clips.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 512 })
            else { throw Issue.damaged }
        }
    }

    func write(to url: URL, sources: [URL]) throws {
        try validate()
        guard sources.count == books.count else { throw Issue.damaged }
        let header = try JSONEncoder().encode(self)
        guard header.count <= Self.maxHeader else { throw Issue.tooLarge }
        var length = UInt32(header.count).littleEndian
        try (Self.magic + withUnsafeBytes(of: &length) { Data($0) } + header).write(
            to: url, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        for (item, source) in zip(books, sources) {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            try Self.copy(item.bytes, from: input, to: file)
        }
        try file.synchronize()
    }

    static func read(from file: FileHandle) throws -> Self {
        let size = try file.seekToEnd()
        try file.seek(toOffset: 0)
        guard try file.read(upToCount: magic.count) == magic,
            let prefix = try file.read(upToCount: 4), prefix.count == 4
        else { throw Issue.damaged }
        let length = Int(prefix.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
        guard length <= maxHeader else { throw Issue.tooLarge }
        guard let header = try file.read(upToCount: length), header.count == length,
            let package = try? JSONDecoder().decode(Self.self, from: header)
        else { throw Issue.damaged }
        try package.validate()
        let expected = magic.count + 4 + length + package.books.reduce(0) { $0 + $1.bytes }
        guard size == expected else { throw Issue.damaged }
        return package
    }

    static func copy(_ count: Int, from input: FileHandle, to output: FileHandle) throws {
        var remaining = count
        while remaining > 0 {
            try Task.checkCancellation()
            guard let block = try input.read(upToCount: min(remaining, 1024 * 1024)), !block.isEmpty else {
                throw Issue.damaged
            }
            try output.write(contentsOf: block)
            remaining -= block.count
        }
    }
}
