import Foundation

extension BooksTransfer {
    struct Batch {
        var books: [Book] = []
        var report = Report()
        var newFiles = Set<String>()

        func discard(in files: LibraryFiles) {
            for id in newFiles { try? FileManager.default.removeItem(at: files.folder(id)) }
        }
    }

    /// Keep the file provider's read grant for the entire stream and stage just
    /// one book at a time. Never use a title, path or asset ID as a file name.
    static func read(_ source: URL, files: LibraryFiles, current: [Book], progress: (Int, Int) -> Void) throws -> Batch
    {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var failure: NSError?
        var result: Result<Batch, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &failure) { url in
            result = Result {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw BooksPackage.Issue.damaged }
                let input = try FileHandle(forReadingFrom: url)
                defer { try? input.close() }
                let package = try BooksPackage.read(from: input)
                let temp = URL.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: temp) }
                var batch = Batch()
                var complete = false
                defer { if !complete { batch.discard(in: files) } }
                batch.report.skipped = package.omitted
                batch.report.missingAnnotations = package.missingAnnotations
                var known = Set(current.map(\.id)), loaded: Set<String> = []
                for (i, item) in package.books.enumerated() {
                    try Task.checkCancellation()
                    progress(i + 1, package.books.count)
                    let local = temp.appending(path: "source." + item.format)
                    try Data().write(to: local)
                    defer { try? FileManager.default.removeItem(at: local) }
                    let handle = try FileHandle(forWritingTo: local)
                    try BooksPackage.copy(item.bytes, from: input, to: handle)
                    try handle.close()
                    let id = LibraryFiles.identifier(try Data(contentsOf: local, options: .mappedIfSafe))
                    let previous =
                        current.first(where: { $0.id == id })
                        ?? current.first(where: { $0.appleAsset == item.asset && $0.title == item.title })
                    guard loaded.insert(previous?.id ?? id).inserted else { continue }
                    do {
                        var book = try previous ?? files.importBook(local, known: known, fallbackTitle: item.title)
                        if previous == nil { batch.newFiles.insert(id) }
                        let chapters = try files.read(book.id)
                        guard book.lengths == chapters.map({ $0.text.utf16.count }) else { throw ImportError.damaged }
                        // A re-import can advance an old position but must not rewind a newer local read.
                        let newer = (item.opened ?? .distantPast) > (book.lastRead ?? .distantPast)
                        if let fraction = item.progress, newer || (book.lastRead == nil && book.appleAsset == nil) {
                            book.position = position(fraction, book: book, chapters: chapters)
                            book.lastRead = item.opened ?? (fraction > 0 ? book.imported : nil)
                        }
                        if item.finished == true && book.completionChanged == nil { book.finished = true }
                        book.appleAsset = item.asset
                        try add(item.clips, to: &book, chapters: chapters)
                        known.insert(book.id)
                        batch.books.append(book)
                        batch.report.record(book, replacing: previous)
                    } catch is CancellationError { throw CancellationError() } catch {
                        if batch.newFiles.remove(id) != nil {
                            try? FileManager.default.removeItem(at: files.folder(id))
                        }
                        batch.report.skipped += 1
                    }
                }
                complete = true
                return batch
            }
        }
        if let failure { throw failure }
        guard let result else { throw BooksPackage.Issue.damaged }
        return try result.get()
    }
}
