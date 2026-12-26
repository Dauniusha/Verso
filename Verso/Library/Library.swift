import SwiftUI

struct OpenBook: Identifiable {
    let id: String
    let chapters: [Chapter]
}

struct Jump: Identifiable, Equatable {
    var id = UUID()
    let location: Location
    var length = 0
}

@MainActor @Observable
final class Library {
    private(set) var data = Catalog()
    let files: LibraryFiles
    private let openShortcut: (URL) async -> Bool
    var reading: OpenBook?
    var jump: Jump?
    var problem: String?
    var importing: String?
    var transferReport: String?
    var sending = false
    var loading = false
    private var ready = false
    private var readOnly = false
    @ObservationIgnored private var deferredURLs: [URL] = []
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    // Saving a new annotation must not give permission to send the local archive.
    // Only the explicit retry action enqueues older, unconfirmed revisions.
    private var scheduled = [UUID]()

    init(
        files: LibraryFiles = .init(),
        openShortcut: @escaping (URL) async -> Bool = { await UIApplication.shared.open($0) }
    ) {
        self.files = files
        self.openShortcut = openShortcut
    }

    var style: Typesetting {
        get { data.style }
        set { data.style = newValue; scheduleSave() }
    }

    var brightness: Double? {
        get { data.readingBrightness }
        set { data.readingBrightness = newValue; scheduleSave() }
    }

    // Keep vertical scrolling compatible with existing libraries. Animation is
    // global and doesn't change line breaking or the user's saved themes.
    var readingMode: ReadingMode {
        get {
            if style.scrolling { return .scroll }
            return data.slidePages == false ? .instant : .slide
        }
        set {
            data.style.scrolling = newValue == .scroll
            if newValue != .scroll { data.slidePages = newValue == .slide }
            scheduleSave()
        }
    }

    func theme(_ paper: Paper, defaults: Bool = false) -> Typesetting {
        if paper == style.page && !defaults { return style }
        var value = defaults ? Typesetting.preset(paper) : data.themeStyles?[paper.rawValue] ?? .preset(paper)
        value.size = style.size
        value.scrolling = style.scrolling
        value.appearance = style.appearance
        return value
    }

    func selectTheme(_ paper: Paper) {
        guard paper != style.page else { return }
        var saved = data.themeStyles ?? [:]
        saved[style.page.rawValue] = style
        data.themeStyles = saved
        style = theme(paper)
    }

    var books: [Book] { data.books }
    func book(_ id: String) -> Book? { books.first { $0.id == id } }
    var annotations: [(Book, Mark)] {
        books.flatMap { b in b.marks.map { (b, $0) } }.sorted { $0.1.modified > $1.1.modified }
    }
    var unsent: [(Book, Mark)] { annotations.filter { $0.1.needsSync } }

    func bootstrap() async {
        guard !ready, importing == nil else { return }
        if FileManager.default.fileExists(atPath: files.catalog.path) {
            do {
                data = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: files.catalog))
            } catch {
                readOnly = true
                problem =
                    "Не удалось открыть библиотеку. Данные сохранены на устройстве без изменений. \(error.localizedDescription)"
            }
        } else {
            await process(LibraryFiles.samples, samples: true)
            save()
        }
        ready = true
        let queued = deferredURLs
        deferredURLs = []
        for url in queued { handle(url) }
    }

    @discardableResult
    func save() -> Bool {
        guard !readOnly, ready || !data.books.isEmpty else { return false }
        saving?.cancel()
        do { try files.save(data); return true } catch {
            problem = "Не удалось сохранить библиотеку. \(error.localizedDescription)"; return false
        }
    }

    private func scheduleSave() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { save() }
        }
    }

    private func edit(_ id: String, _ change: (inout Book) -> Void) {
        guard let i = data.books.firstIndex(where: { $0.id == id }) else { return }
        change(&data.books[i])
    }

    func add(_ urls: [URL]) {
        guard !readOnly, let first = urls.first else { return }
        if importing != nil { deferredURLs.append(contentsOf: urls); return }
        importing = first.lastPathComponent
        importTask = Task { await process(urls) }
    }

    func cancelImport() { importTask?.cancel() }

    private func process(_ urls: [URL], samples: Bool = false) async {
        var errors: [String] = []
        let files = files
        for url in urls {
            if Task.isCancelled { break }
            let name = url.lastPathComponent
            importing = samples ? "Готовим библиотеку" : name
            let known = Set(books.map(\.id))
            do {
                if url.pathExtension.lowercased() == "versobooks" {
                    try await importBooksPackage(url)
                    continue
                }
                let task = Task.detached(priority: .userInitiated) {
                    try files.importBook(url, known: known) { [weak self] page, count in
                        Task { @MainActor in
                            if self?.importing != nil { self?.importing = "\(name)\n\(page) из \(count)" }
                        }
                    }
                }
                let book = try await withTaskCancellationHandler(
                    operation: { try await task.value }, onCancel: { task.cancel() })
                if samples { data.books.append(book) } else { data.books.insert(book, at: 0) }
                save()
            } catch is CancellationError { break } catch { errors.append("\(name)\n\(error.localizedDescription)") }
        }
        importing = nil
        if !errors.isEmpty { problem = errors.joined(separator: "\n\n") }
        if ready && !deferredURLs.isEmpty {
            let pending = deferredURLs
            deferredURLs = []
            add(pending)
        }
    }

    func applyScans(_ items: [BooksScan.Suggestion]) async throws {
        guard !readOnly else { throw ImportError.damaged }
        let files = files
        let positions = try await Task.detached(priority: .userInitiated) {
            var targets: [String: Location] = [:]
            for item in items {
                if case .percent(let value) = item.status {
                    let chapters = try files.read(item.id)
                    guard chapters.map({ $0.text.utf16.count }) == item.book.lengths else { throw ImportError.damaged }
                    targets[item.id] = BooksTransfer.position(Double(value) / 100, book: item.book, chapters: chapters)
                }
            }
            return targets
        }.value
        guard items.allSatisfy({ book($0.id) == $0.book }) else {
            throw ImportError("Книга изменилась. Выберите снимок ещё раз.")
        }
        let before = books
        for item in items {
            edit(item.id) { book in
                if let position = positions[item.id] {
                    book.position = position
                    book.lastRead = Date()
                    book.finished = false
                } else {
                    book.finished = true
                }
                book.completionChanged = Date()
            }
        }
        guard save() else { data.books = before; throw ImportError("Не удалось сохранить прогресс.") }
    }

    func transfer(_ update: BooksTransfer.Update, into id: String) async throws -> BooksTransfer.Report {
        guard !readOnly, let old = book(id) else { throw ImportError.damaged }
        let files = files
        let replacement = try await Task.detached(priority: .userInitiated) {
            try BooksTransfer.apply(update, to: old, chapters: files.read(id))
        }.value
        guard book(id) == old else { throw ImportError("Книга изменилась. Откройте перенос ещё раз.") }
        edit(id) { $0 = replacement }
        guard save() else {
            edit(id) { $0 = old }
            throw ImportError("Не удалось сохранить перенос.")
        }
        var report = BooksTransfer.Report()
        report.record(replacement, replacing: old)
        return report
    }

    private func importBooksPackage(_ url: URL) async throws {
        let files = files, current = books
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            try BooksTransfer.read(url, files: files, current: current) { i, total in
                Task { @MainActor [weak self] in
                    if self?.importing != nil { self?.importing = "Apple Книги\n\(i) из \(total)" }
                }
            }
        }
        let batch = try await withTaskCancellationHandler(
            operation: { try await task.value }, onCancel: { task.cancel() })
        var committed = false
        defer { if !committed { batch.discard(in: files) } }
        try Task.checkCancellation()
        let before = books
        var report = batch.report
        for item in batch.books.reversed() {
            if let original = current.first(where: { $0.id == item.id }) {
                guard original == book(item.id) else {
                    report.books -= 1
                    report.skipped += 1
                    continue
                }
                edit(item.id) { $0 = item }
            } else {
                data.books.insert(item, at: 0)
            }
        }
        guard save() else { data.books = before; throw ImportError("Не удалось сохранить перенос.") }
        committed = true
        transferReport = report.message
    }

    func open(_ book: Book, at target: Jump? = nil) {
        guard !loading else { return }
        if let target, !book.contains(target.location) {
            problem = "В этой версии книги нет такого фрагмента."
            return
        }
        if reading?.id == book.id {
            if let target { jump = target }
            return
        }
        loading = true
        let files = files
        Task {
            defer { loading = false }
            do {
                let content = try await Task.detached(priority: .userInitiated) { try files.read(book.id) }.value
                guard !content.isEmpty, content.map({ $0.text.utf16.count }) == book.lengths else {
                    throw ImportError.damaged
                }
                edit(book.id) { $0.lastRead = Date() }
                save()
                jump = target
                reading = OpenBook(id: book.id, chapters: content)
            } catch { problem = error.localizedDescription }
        }
    }

    func progress(_ id: String, _ location: Location, finished: Bool) {
        edit(id) { book in
            guard book.contains(location) else { return }
            book.position = location
            // Opening an old quote or the appendix doesn't undo a completed read.
            if finished { book.finished = true }
            book.lastRead = Date()
        }
        scheduleSave()
    }

    func toggleBookmark(_ id: String, _ location: Location) {
        edit(id) {
            if $0.bookmarks.contains(location) {
                $0.bookmarks.removeAll { $0 == location }
            } else {
                $0.bookmarks.append(location); $0.bookmarks.sort()
            }
        }
        save()
    }

    func favorite(_ id: String) { edit(id) { $0.favorite.toggle() }; save() }

    @discardableResult
    func setFinished(_ id: String, _ finished: Bool) -> Bool {
        guard let old = book(id), old.finished != finished else { return false }
        edit(id) {
            $0.finished = finished; $0.completionChanged = Date()
        }
        guard save() else {
            edit(id) { $0 = old }
            return false
        }
        return true
    }

    func remove(_ book: Book) {
        let old = data
        data.books.removeAll { $0.id == book.id }
        if data.pending?.book == book.id { data.pending = nil }
        guard save() else { data = old; return }
        do { try FileManager.default.removeItem(at: files.folder(book.id)) } catch {
            problem = error.localizedDescription
        }
    }

    func store(_ mark: Mark, in id: String) {
        var updated = mark
        updated.note = mark.note.trimmed
        updated.path = mark.path.trimmed
        if let old = book(id)?.marks.first(where: { $0.id == updated.id }),
            old.note == updated.note && old.path == updated.path && old.color == updated.color
                && old.location == updated.location && old.end == updated.end && old.quote == updated.quote
                && old.shareManually == updated.shareManually && old.localOnly == updated.localOnly
        {
            return
        }
        updated.revision = UUID()
        updated.modified = Date()
        edit(id) { book in
            book.marks.removeAll { $0.id == mark.id }
            book.marks.append(updated)
        }
        guard save() else { return }
        if updated.needsSync && data.sync.service != .local && data.sync.automatic {
            if !scheduled.contains(updated.id) { scheduled.append(updated.id) }
            sendNext()
        }
    }

    func delete(_ mark: Mark, in id: String) {
        edit(id) { $0.marks.removeAll { $0.id == mark.id } }
        if data.pending?.mark == mark.id { data.pending = nil }
        save()
    }

    func removeClip(_ clip: BooksPackage.Clip, in id: String) {
        let before = books
        edit(id) { $0.unplaced?.removeAll(where: { $0.id == clip.id }) }
        if !save() { data.books = before }
    }

    func configure(_ options: SyncOptions) {
        var comparison = options
        comparison.automatic = data.sync.automatic
        if comparison != data.sync {
            scheduled.removeAll()
            data.pending = nil
            for i in data.books.indices {
                for j in data.books[i].marks.indices { data.books[i].marks[j].receipt = nil }
            }
        }
        data.sync = options
        save()
    }

    func retry() {
        guard !sending else { return }
        data.pending = nil
        scheduled = unsent.map(\.1.id)
        sendNext()
    }

    private func sendNext() {
        guard !sending, data.pending == nil, data.sync.service != .local else { return }
        var next: (Book, Mark)?
        while next == nil && !scheduled.isEmpty {
            let id = scheduled.removeFirst()
            next = unsent.first { $0.1.id == id }
        }
        guard let (book, mark) = next else { return }
        let payload = NotePayload(book, mark, data.sync)
        sending = true
        Task {
            do {
                let result = try await Task.detached {
                    try payload.options.destination.deliver(payload)
                }.value
                guard payload.options == data.sync else { sending = false; return }
                switch result {
                case .local: sending = false
                case .saved:
                    sending = false
                    acknowledge(payload.transfer)
                case .open(let url):
                    data.pending = payload.transfer
                    guard save() else { data.pending = nil; sending = false; return }
                    sending = false
                    if !(await openShortcut(url)), data.pending == payload.transfer {
                        data.pending = nil
                        scheduled.removeAll()
                        save()
                        problem = "Не удалось открыть «Команды». Проверьте настройку и повторите отправку."
                    }
                }
            } catch { sending = false; scheduled.removeAll(); problem = error.localizedDescription }
        }
    }

    private func acknowledge(_ transfer: Transfer) {
        data.pending = nil
        edit(transfer.book) { book in
            if let i = book.marks.firstIndex(where: { $0.id == transfer.mark && $0.revision == transfer.revision }) {
                book.marks[i].receipt = transfer.revision
            }
        }
        if save() { sendNext() }
    }

    func handle(_ url: URL) {
        if !ready { deferredURLs.append(url); return }
        if url.isFileURL { add([url]); return }
        if url.host == "delivery" {
            guard let transfer = data.pending, let ok = transfer.callback(url) else { return }
            if ok {
                acknowledge(transfer)
            } else {
                data.pending = nil
                scheduled.removeAll()
                save()
                problem =
                    "Нет подтверждения от «Команд». Запись осталась в очереди. Перед повтором проверьте, появилась ли она в Заметках."
            }
            return
        }
        guard let link = Anchor(url), let book = book(link.bookID) else {
            problem = "Книга не найдена. Импортируйте тот же файл и откройте ссылку снова."
            return
        }
        let mark = book.marks.first { $0.id == link.markID }
        open(book, at: Jump(location: mark?.location ?? link.location, length: mark?.range.length ?? link.length))
    }
}
