import AppKit
import PDFKit
import SQLite3

/// Read-only, best effort export. Apple's private database schema can vary.
/// Tests pass an isolated directory and never touch the user's library.
private struct Export {
    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ text: String) { message = text }
    }

    private let fm = FileManager.default
    let databaseRoot: URL
    let roots: [URL]

    init(fixture: URL? = nil) {
        if let fixture {
            databaseRoot = fixture
            roots = [fixture.appending(path: "Books")]
        } else {
            let library = fm.homeDirectoryForCurrentUser.appending(path: "Library")
            databaseRoot = library.appending(path: "Containers/com.apple.iBooksX/Data/Documents")
            roots = [
                "Mobile Documents/iCloud~com~apple~iBooks/Documents",
                "Containers/com.apple.BKAgentService/Data/Documents/iBooks/Books",
            ].map { library.appending(path: $0) }
        }
    }

    typealias Row = [String: String]
    func rows(_ folder: String, table: String, fields: [String], required: Set<String>) throws -> [Row] {
        let problem = Problem(
            "Не удалось прочитать данные «Книг». Проверьте, что библиотека загружена на этот Mac и доступна для чтения. Можно также перенести книги на самом iPhone."
        )
        let files = try fm.contentsOfDirectory(
            at: databaseRoot.appending(path: folder),
            includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey])
        func date(_ file: URL) -> Date {
            (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        guard
            let file = files.filter({
                $0.lastPathComponent.hasPrefix(folder) && $0.pathExtension == "sqlite"
                    && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
            }).max(by: { date($0) < date($1) })
        else { throw problem }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw problem }
        sqlite3_busy_timeout(db, 2000)
        func query(_ sql: String) throws -> [Row] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw problem }
            defer { sqlite3_finalize(statement) }
            var rows: [Row] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_DONE: return rows
                case SQLITE_ROW:
                    var row: Row = [:]
                    for i in 0..<sqlite3_column_count(statement) {
                        if let value = sqlite3_column_text(statement, i) {
                            row[String(cString: sqlite3_column_name(statement, i))] = String(cString: value)
                        }
                    }
                    rows.append(row)
                default: throw problem
                }
            }
        }
        let available = Set(try query("PRAGMA table_info(\(table))").compactMap { $0["name"] })
        guard required.isSubset(of: available) else { throw problem }
        let columns = fields.filter(available.contains).joined(separator: ",")
        return try query("SELECT \(columns) FROM \(table)")
    }

    func annotations() throws -> [String: [BooksPackage.Clip]] {
        let data = try rows(
            "AEAnnotation", table: "ZAEANNOTATION",
            fields: [
                "Z_PK", "ZANNOTATIONUUID", "ZANNOTATIONASSETID", "ZANNOTATIONDELETED", "ZANNOTATIONSELECTEDTEXT",
                "ZANNOTATIONNOTE", "ZANNOTATIONSTYLE", "ZANNOTATIONMODIFICATIONDATE",
            ], required: ["ZANNOTATIONASSETID", "ZANNOTATIONDELETED", "ZANNOTATIONSELECTEDTEXT"])
        var clips: [String: [BooksPackage.Clip]] = [:]
        for row in data {
            guard row["ZANNOTATIONDELETED"] == "0", let asset = row["ZANNOTATIONASSETID"],
                let id = row["ZANNOTATIONUUID"] ?? row["Z_PK"]
            else { continue }
            let quote = row["ZANNOTATIONSELECTEDTEXT"] ?? "", note = row["ZANNOTATIONNOTE"] ?? ""
            guard !quote.isEmpty || !note.isEmpty else { continue }
            let modified = row["ZANNOTATIONMODIFICATIONDATE"].flatMap(Double.init).map(
                Date.init(timeIntervalSinceReferenceDate:))
            clips[asset, default: []].append(
                .init(
                    id: "books-" + id, quote: quote, note: note, style: Int(row["ZANNOTATIONSTYLE"] ?? "") ?? 0,
                    modified: modified))
        }
        return clips
    }

    /// Only enumerate managed Books folders. Never follow a database path
    /// outside them, and skip aliases, symlinks and cloud-only placeholders.
    func copies() -> [String: [URL]] {
        var index: [String: [URL]] = [:]
        let keys: Set<URLResourceKey> = [
            .isSymbolicLinkKey, .isAliasFileKey, .isDirectoryKey, .ubiquitousItemDownloadingStatusKey,
        ]
        for root in roots {
            guard
                let files = fm.enumerator(
                    at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            else { continue }
            for case let file as URL in files {
                guard let info = try? file.resourceValues(forKeys: keys),
                    info.isSymbolicLink != true, info.isAliasFile != true,
                    info.ubiquitousItemDownloadingStatus != .notDownloaded
                else {
                    files.skipDescendants(); continue
                }
                if ["epub", "pdf"].contains(file.pathExtension.lowercased()) {
                    if info.isDirectory == true { files.skipDescendants() }
                    index[file.lastPathComponent.lowercased(), default: []].append(file)
                }
            }
        }
        return index
    }

    func file(for row: Row, asset: String, in index: [String: [URL]]) -> URL? {
        let path = row["ZPATH"] ?? ""
        let component = (path.removingPercentEncoding ?? path).split(separator: "/").last.map(String.init) ?? ""
        if let files = index[component.lowercased()], files.count == 1 { return files[0] }
        let byAsset = ["epub", "pdf"].flatMap { index[asset.lowercased() + "." + $0] ?? [] }
        if byAsset.count == 1 { return byAsset[0] }
        return nil
    }

    private func archive(_ dir: URL, as target: URL) throws -> URL {
        let error = Problem("Не удалось упаковать EPUB.")
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isAliasFileKey, .fileSizeKey]
        guard let items = fm.enumerator(at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        else { throw error }
        var names: [String] = [], total = 0
        for case let file as URL in items {
            let info = try file.resourceValues(forKeys: keys)
            guard info.isSymbolicLink != true, info.isAliasFile != true else { throw error }
            guard info.isRegularFile == true else { continue }
            let name = file.pathComponents.dropFirst(dir.pathComponents.count).joined(separator: "/")
            if name == "iTunesMetadata.plist" || name == "iTunesArtwork" { continue }
            guard name != "META-INF/rights.xml", name != "META-INF/sinf.xml", !name.contains("\n"), !name.contains("\r")
            else { throw error }
            total += info.fileSize ?? 0
            guard total <= BooksPackage.maxBook, names.count < 50000 else { throw error }
            names.append(name)
        }
        guard names.contains("mimetype"), names.contains("META-INF/container.xml") else { throw error }
        func zip(_ args: [String], names: [String]) throws {
            let command = Process()
            command.currentDirectoryURL = dir
            command.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            command.arguments = ["-q", "-X"] + args + [target.path, "-@"]
            let pipe = Pipe()
            command.standardInput = pipe
            try command.run()
            let input = pipe.fileHandleForWriting
            do {
                try input.write(contentsOf: Data((names.joined(separator: "\n") + "\n").utf8))
                try input.close()
            } catch { try? input.close(); command.waitUntilExit(); throw error }
            command.waitUntilExit()
            guard command.terminationStatus == 0 else { throw error }
        }
        try zip(["-0"], names: ["mimetype"])
        try zip([], names: names.filter { $0 != "mimetype" }.sorted())
        return target
    }

    func save(to destination: URL) throws -> BooksPackage {
        let items = try rows(
            "BKLibrary", table: "ZBKLIBRARYASSET",
            fields: [
                "ZASSETID", "ZTITLE", "ZPATH", "ZISFINISHED", "ZREADINGPROGRESS", "ZLASTOPENDATE", "ZISDELETED",
                "ZISPROTECTED", "ZISSAMPLE",
            ], required: ["ZASSETID", "ZTITLE"])
        let clips = try? annotations()
        let index = copies()
        let temp = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        var sources: [URL] = [], package = BooksPackage(missingAnnotations: clips == nil)
        var used: Set<URL> = []
        for row in items {
            guard row["ZISDELETED"] != "1", row["ZISSAMPLE"] != "1", let asset = row["ZASSETID"], !asset.isEmpty else {
                continue
            }
            guard row["ZISPROTECTED"] != "1", let file = file(for: row, asset: asset, in: index),
                used.insert(file).inserted
            else { package.omitted += 1; continue }
            do {
                let ext = file.pathExtension.lowercased()
                let source: URL
                if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    guard ext == "epub" else { package.omitted += 1; continue }
                    source = try archive(file, as: temp.appending(path: UUID().uuidString + ".epub"))
                } else {
                    source = file
                    if ext == "pdf", PDFDocument(url: file)?.isLocked != false { package.omitted += 1; continue }
                }
                let length = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard (1...BooksPackage.maxBook).contains(length) else { package.omitted += 1; continue }
                let name = row["ZTITLE"] ?? ""
                let progress = row["ZREADINGPROGRESS"].flatMap(Double.init).flatMap { (0...1).contains($0) ? $0 : nil }
                let opened = row["ZLASTOPENDATE"].flatMap(Double.init).map(Date.init(timeIntervalSinceReferenceDate:))
                package.books.append(
                    .init(
                        asset: asset, title: name.isEmpty ? file.deletingPathExtension().lastPathComponent : name,
                        format: ext, bytes: length, progress: progress, finished: row["ZISFINISHED"] == "1",
                        opened: opened, clips: clips?[asset] ?? []))
                sources.append(source)
            } catch { package.omitted += 1 }
        }
        guard !sources.isEmpty else {
            throw Problem(
                "Не найдены загруженные EPUB или PDF. Загрузите оригиналы в «Книгах» или выберите файлы на iPhone.")
        }
        let packageFile = temp.appending(path: "Books.versobooks")
        try package.write(to: packageFile, sources: sources)
        let check = try FileHandle(forReadingFrom: packageFile)
        defer { try? check.close() }
        _ = try BooksPackage.read(from: check)
        try fm.moveItem(at: packageFile, to: destination)
        return package
    }
}

@main
private struct ExportBooks {
    static func summary(_ package: BooksPackage) -> String {
        var result =
            "Книг — \(package.books.count), заметок и выделений — \(package.books.reduce(0){$0+$1.clips.count})."
        if package.omitted > 0 { result += "\nПропущено — \(package.omitted). Некоторые книги недоступны на этом Mac." }
        if package.missingAnnotations { result += "\nНе удалось прочитать заметки Apple Книг." }
        return result
    }

    @MainActor static func main() {
        #if DEBUG
            let args = CommandLine.arguments
            guard args.count == 4, args[1] == "--fixture" else { exit(2) }
            do {
                let exporter = Export(fixture: URL(fileURLWithPath: args[2], isDirectory: true))
                let result = try exporter.save(to: URL(fileURLWithPath: args[3]))
                print(summary(result))
            } catch { print(error.localizedDescription); exit(1) }
        #else
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            app.activate(ignoringOtherApps: true)
            let panel = NSSavePanel()
            panel.title = "Перенос в Версо"
            panel.message =
                "Сохраните доступные книги, прогресс и заметки Apple Книг в личную папку. Откройте этот файл в «Версо» на iPhone."
            panel.prompt = "Сохранить"
            panel.nameFieldStringValue = "Книги · Версо.versobooks"
            panel.isExtensionHidden = false
            guard panel.runModal() == .OK, var url = panel.url else { return }
            if url.pathExtension.lowercased() != "versobooks" { url.appendPathExtension("versobooks") }
            let target = url
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 350, height: 112), styleMask: [.titled], backing: .buffered,
                defer: false)
            window.title = "Собираем книги и заметки"
            let indicator = NSProgressIndicator(frame: NSRect(x: 30, y: 49, width: 290, height: 16))
            indicator.isIndeterminate = true
            indicator.startAnimation(nil)
            window.contentView?.addSubview(indicator)
            window.center()
            window.makeKeyAndOrderFront(nil)
            Task { @MainActor in
                let alert = NSAlert()
                do {
                    let package = try await Task.detached(priority: .userInitiated) { try Export().save(to: target) }
                        .value
                    alert.messageText = "Файл готов"
                    alert.informativeText =
                        summary(package)
                        + "\n\nПередайте файл через AirDrop или iCloud Drive и откройте в «Версо» на iPhone."
                    alert.addButton(withTitle: "Показать в Finder")
                    alert.addButton(withTitle: "Готово")
                    window.orderOut(nil)
                    if alert.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.activateFileViewerSelecting([target])
                    }
                } catch {
                    window.orderOut(nil)
                    alert.messageText = "Не удалось создать файл"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
                app.terminate(nil)
            }
            app.run()
        #endif
    }
}
