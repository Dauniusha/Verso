import Foundation

enum Service: String, Codable, CaseIterable {
    case local = "Только на iPhone"
    case notes = "Apple Заметки"
    case markdown = "Папка Markdown"
}

struct SyncOptions: Codable, Equatable {
    var service = Service.local
    var path = "Чтение"
    var shortcut = AppIdentity.name
    var automatic = true
    var bookmark: Data?
    var folderName = ""

    func command(for path: String) -> String {
        if path.trimmed.isEmpty || path.trimmed == self.path.trimmed { return shortcut.trimmed }
        return "\(shortcut.trimmed) — \(path.trimmed)"
    }

    var destination: any NoteDestination {
        switch service {
        case .notes: return AppleNotes()
        case .markdown: return MarkdownFolder()
        case .local: return LocalOnly()
        }
    }
}

struct Transfer: Codable, Equatable {
    let token: UUID
    let book: String
    let mark: UUID
    let revision: UUID

    func callback(_ url: URL) -> Bool? {
        guard url.scheme == "polya-reader", url.host == "delivery", url.pathComponents.count == 3,
            url.pathComponents[1] == token.uuidString
        else { return nil }
        switch url.pathComponents[2] {
        case "success":
            let output = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: {
                $0.name == "result"
            })?.value
            return output?.trimmed.uppercased() == "OK"
        case "cancel", "error": return false
        default: return nil
        }
    }
}

struct NotePayload {
    let transfer: Transfer
    let markdown: String
    let path: String
    let command: String
    let options: SyncOptions

    static func title(for book: Book) -> String {
        let safe = book.title.replacingOccurrences(of: "/", with: "–").replacingOccurrences(of: ":", with: "–")
            .replacingOccurrences(of: "\\", with: "–").oneLine.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        var title = String(safe.prefix(50))
        while title.utf8.count > 220 { title.removeLast() }
        return title.isEmpty ? "Книга" : title
    }

    init(_ book: Book, _ mark: Mark, _ config: SyncOptions) {
        transfer = Transfer(token: UUID(), book: book.id, mark: mark.id, revision: mark.revision)
        command = config.command(for: mark.path)
        options = config
        let title = Self.title(for: book)
        let base = config.path.trimmed
        path = mark.path.trimmed.isEmpty ? (base.isEmpty ? title : "\(base)/\(title)") : mark.path.trimmed
        let meta = [book.byline, book.chapterTitles[mark.location.chapter]].filter { !$0.isEmpty }.joined(
            separator: " · ")
        let quote = Self.escape(mark.quote).replacingOccurrences(of: "\n", with: "\n> ")
        let parts = [
            "## " + Self.escape(book.title), Self.escape(meta), "Цвет выделения — " + mark.color.rawValue.lowercased(),
            "> " + quote,
            Self.escape(mark.note), "[\(AppIdentity.openLabel)](\(mark.link(in: book).absoluteString))",
        ]
        markdown = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func escape(_ value: String) -> String {
        var result = ""
        for c in value {
            if "\\[]()*_\u{60}<>#~!|".contains(c) { result.append("\\") }
            result.append(c)
        }
        return result
    }
}

enum Delivery { case saved, open(URL), local }

protocol NoteDestination {
    func deliver(_ payload: NotePayload) throws -> Delivery
}

struct LocalOnly: NoteDestination {
    func deliver(_ payload: NotePayload) throws -> Delivery { .local }
}

struct AppleNotes: NoteDestination {
    func deliver(_ payload: NotePayload) throws -> Delivery {
        guard !payload.command.isEmpty else { throw ImportError("Укажите имя быстрой команды.") }
        guard payload.markdown.utf8.count < 32_000 else {
            throw ImportError("Фрагмент слишком длинный для «Команд». Отправьте его через «Поделиться» или в папку.")
        }
        var link = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")!
        let base = "polya-reader://delivery/" + payload.transfer.token.uuidString
        link.queryItems = [
            .init(name: "name", value: payload.command),
            .init(name: "input", value: "text"),
            .init(name: "text", value: payload.markdown),
            .init(name: "x-success", value: base + "/success"),
            .init(name: "x-cancel", value: base + "/cancel"),
            .init(name: "x-error", value: base + "/error"),
        ]
        link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = link.url else { throw ImportError("Не удалось собрать ссылку для «Команд».") }
        return .open(url)
    }
}

/// One managed block per annotation. Text outside these blocks belongs to the user.
struct MarkdownFolder: NoteDestination {
    func deliver(_ payload: NotePayload) throws -> Delivery {
        try Self.withFolder(payload.options) { try write(payload, to: $0) }
        return .saved
    }

    static func withFolder<Value>(_ options: SyncOptions, _ read: (URL) throws -> Value) throws -> Value {
        guard let data = options.bookmark else { throw ImportError("Сначала выберите папку в «Файлах».") }
        var stale = false
        let folder = try URL(
            resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, folder.startAccessingSecurityScopedResource() else {
            throw ImportError("Выберите папку повторно, чтобы восстановить доступ.")
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        return try read(folder)
    }

    static func validate(_ path: String) throws {
        let items = path.components(separatedBy: "/")
        guard !path.isEmpty, items.count <= 16,
            items.allSatisfy({ part in
                !part.trimmed.isEmpty && !part.hasPrefix(".") && part.utf8.count < 240 && !part.contains(":")
                    && !part.contains("\\") && part.rangeOfCharacter(from: .controlCharacters) == nil
            })
        else { throw ImportError("Укажите относительный путь через /, например «Учёба/Идеи».") }
    }

    func write(_ payload: NotePayload, to root: URL) throws {
        try Self.validate(payload.path)
        let fm = FileManager.default
        var components = payload.path.components(separatedBy: "/")
        var name = components.removeLast()
        if !name.lowercased().hasSuffix(".md") { name += ".md" }
        var dir = root.resolvingSymlinksInPath()
        func check(_ url: URL) throws {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw ImportError("В пути к заметке есть символическая ссылка.")
            }
        }
        for item in components {
            dir.appendPathComponent(item, isDirectory: true)
            try check(dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let target = dir.appending(path: name)
        try check(target)
        var problem: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forMerging, error: &problem) { url in
            do {
                try check(url)
                var content = fm.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
                let id = payload.transfer.mark.uuidString
                let start = "<!-- polya \(id) -->", end = "<!-- /polya \(id) -->"
                let block = "\(start)\n\(payload.markdown)\n\(end)"
                if let a = content.range(of: start) {
                    guard let b = content.range(of: end, range: a.upperBound..<content.endIndex) else {
                        throw ImportError("Внешняя заметка изменена. Проверьте границы выделения в Markdown.")
                    }
                    content.replaceSubrange(a.lowerBound..<b.upperBound, with: block)
                } else {
                    if !content.isEmpty { content += "\n\n" }
                    content += block + "\n"
                }
                try content.write(to: url, atomically: true, encoding: .utf8)
            } catch { failure = error }
        }
        if let error = failure ?? problem { throw error }
    }
}
