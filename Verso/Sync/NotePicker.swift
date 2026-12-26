import SwiftUI

struct NoteDirectory {
    var folders: [String] = []
    var files: [String] = []

    /// List one level of the user-granted tree. Never follow aliases or symlinks.
    static func read(root: URL, folder: String) throws -> Self {
        var url = root.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .isPackageKey,
        ]
        if !folder.isEmpty {
            try MarkdownFolder.validate(folder)
            for part in folder.components(separatedBy: "/") {
                url.appendPathComponent(part, isDirectory: true)
                let values = try url.resourceValues(forKeys: keys)
                guard values.isDirectory == true, values.isSymbolicLink != true, values.isAliasFile != true,
                    values.isPackage != true
                else { throw ImportError("Откройте папку внутри выбранного каталога.") }
            }
        }
        let items = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles])
        var directory = NoteDirectory()
        for item in items {
            let name = item.lastPathComponent
            guard let values = try? item.resourceValues(forKeys: keys), values.isSymbolicLink != true,
                values.isAliasFile != true, values.isPackage != true, (try? MarkdownFolder.validate(name)) != nil
            else { continue }
            if values.isDirectory == true {
                directory.folders.append(name)
            } else if values.isRegularFile == true, item.pathExtension.lowercased() == "md" {
                directory.files.append(name)
            }
        }
        directory.folders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        directory.files.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return directory
    }

    static func recent(_ paths: [String], in folder: String) -> Self {
        var folders = Set<String>(), files = Set<String>()
        let prefix = folder.isEmpty ? "" : folder + "/"
        for path in paths where path.hasPrefix(prefix) && (try? MarkdownFolder.validate(path)) != nil {
            let suffix = path.dropFirst(prefix.count)
            guard !suffix.isEmpty else { continue }
            if let slash = suffix.firstIndex(of: "/") {
                folders.insert(String(suffix[..<slash]))
            } else {
                files.insert(String(suffix))
            }
        }
        return NoteDirectory(folders: folders.sorted(), files: files.sorted())
    }

    static func path(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : "\(folder)/\(name)"
    }
}

struct NotePicker: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @Binding var mark: Mark

    var body: some View {
        NavigationStack {
            directory("")
                .navigationDestination(for: String.self) { directory($0) }
                .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton() } }
        }
        .tint(.vermilion)
    }

    private func directory(_ folder: String) -> some View {
        var seen = Set<String>()
        let recent = library.annotations.map(\.1.path).filter { !$0.isEmpty && seen.insert($0).inserted }
        return DestinationList(
            folder: folder, title: NotePayload.title(for: book), config: library.data.sync,
            recent: recent, selected: mark.path, manual: mark.shareManually == true,
            localOnly: mark.localOnly == true,
            keepLocal: {
                mark.localOnly = true
                mark.shareManually = nil
                mark.path = ""
                dismiss()
            }
        ) { path, manual in
            mark.localOnly = nil
            mark.path = path
            mark.shareManually = manual ? true : nil
            dismiss()
        }
    }
}

private struct DestinationList: View {
    let folder: String
    let title: String
    let config: SyncOptions
    let recent: [String]
    let selected: String
    let manual: Bool
    let localOnly: Bool
    let keepLocal: () -> Void
    let choose: (String, Bool) -> Void
    @State private var directory: NoteDirectory?
    @State private var issue: String?
    @State private var query = ""
    @State private var entry: Entry?
    @State private var name = ""

    private enum Entry: String, Identifiable {
        case folder = "Новая папка", note = "Новая заметка", path = "Свой путь"
        var id: String { rawValue }
    }
    private var root: Bool { folder.isEmpty }
    private var inFiles: Bool { config.service == .markdown }
    private var isShortcut: Bool { config.service == .notes }
    private var visibleFiles: [String] { (directory?.files ?? []).filter(matches) }
    private var visibleFolders: [String] { (directory?.folders ?? []).filter(matches) }
    private func matches(_ name: String) -> Bool { query.isEmpty || name.localizedCaseInsensitiveContains(query) }
    private func join(_ name: String) -> String { NoteDirectory.path(folder, name) }

    @ViewBuilder private var presets: some View {
        if root, query.isEmpty {
            Section {
                if localOnly || config.service != .local {
                    item("Только в Версо", icon: "iphone", checked: localOnly) { keepLocal() }
                }
                item("По умолчанию", icon: "arrow.uturn.backward", checked: selected.isEmpty && !manual && !localOnly) {
                    choose("", false)
                }
                item("Выбрать в Apple Заметках", icon: "square.and.arrow.up", checked: manual) {
                    choose("", true)
                }
            } footer: {
                Text(
                    "Для разовой отправки при сохранении выберите «Заметки» в меню «Поделиться», затем новую или существующую заметку."
                )
            }
        }
        if root && !recent.filter(matches).isEmpty {
            Section("Недавние") {
                ForEach(Array(recent.filter(matches).prefix(4)), id: \.self) { path in
                    item(path, icon: "clock", checked: path == selected && !manual) { choose(path, false) }
                }
            }
        }
    }
    @ViewBuilder private var folderAction: some View {
        if !isShortcut, query.isEmpty {
            Section {
                item("В эту папку", icon: "folder.badge.plus", checked: selected == join(title) && !manual) {
                    select(join(title))
                }
            } header: {
                Text(root ? (inFiles ? config.folderName : "На iPhone") : folder)
            } footer: {
                Text(
                    inFiles
                        ? "Файл «\(title).md» в этой папке будет создан при первой записи."
                        : "Цитаты этой книги будут направлены в «\(title)» после подключения папки Markdown.")
            }
        }
    }
    @ViewBuilder private var entries: some View {
        if let directory = directory, !isShortcut {
            if !visibleFolders.isEmpty {
                Section("Папки") {
                    ForEach(visibleFolders, id: \.self) { name in
                        NavigationLink(value: join(name)) { Label(name, systemImage: "folder") }
                    }
                }
            }
            if !visibleFiles.isEmpty {
                Section(inFiles ? "Заметки" : "Сохранённые назначения") {
                    ForEach(visibleFiles, id: \.self) { name in
                        let path = join(name)
                        item(name, icon: "doc.text", checked: selected == path && !manual) { select(path) }
                    }
                }
            }
            if noResults {
                Text("Ничего не найдено").foregroundStyle(.secondary)
            }
            if query.isEmpty {
                Section {
                    Button {
                        entry = .note
                    } label: {
                        Label("Новая заметка", systemImage: "square.and.pencil")
                    }
                    Button {
                        entry = .folder
                    } label: {
                        Label("Новая папка", systemImage: "folder.badge.plus")
                    }
                } footer: {
                    if directory.files.isEmpty && directory.folders.isEmpty { Text("Здесь ещё нет заметок.") }
                }
            }
        } else if !isShortcut && issue == nil {
            ProgressView()
        }
    }
    private var noResults: Bool { !query.isEmpty && visibleFiles.isEmpty && visibleFolders.isEmpty }
    @ViewBuilder private var custom: some View {
        if root, query.isEmpty {
            Section {
                Button {
                    name = selected; entry = .path
                } label: {
                    Label("Ввести путь вручную", systemImage: "keyboard")
                }
            } footer: {
                if isShortcut {
                    Text(
                        "Автоотправка идёт через команду «\(config.shortcut)». Для другого пути нужна одноимённая команда с этим суффиксом."
                    )
                }
            }
        }
    }

    private func load() async {
        do {
            let folder = folder, options = config
            if inFiles {
                directory = try await Task.detached {
                    try MarkdownFolder.withFolder(options) { try NoteDirectory.read(root: $0, folder: folder) }
                }.value
            } else {
                let defaults = NoteDirectory.path(options.path, title)
                directory = NoteDirectory.recent(recent + [defaults], in: folder)
            }
        } catch { issue = error.localizedDescription }
    }

    private var list: some View {
        List {
            presets
            folderAction
            entries
            custom
        }
        .navigationTitle(root ? "Куда сохранить" : String(folder.split(separator: "/").last ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Папка или заметка")
        .task { await load() }
    }

    var body: some View {
        list
            .alert(
                entry?.rawValue ?? "", isPresented: Binding(get: { entry != nil }, set: { if !$0 { entry = nil } }),
                presenting: entry
            ) { mode in
                TextField(mode == .path ? "Чтение/Идеи" : "Название", text: $name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("notePath")
                Button("Отмена", role: .cancel) { name = "" }
                Button("Выбрать") {
                    let value = name.trimmed
                    name = ""
                    if mode != .path && value.contains("/") { issue = "Укажите только название."; return }
                    switch mode {
                    case .folder: select(NoteDirectory.path(join(value), title))
                    case .note: select(join(value))
                    case .path: select(value)
                    }
                }.disabled(name.trimmed.isEmpty)
            } message: { mode in
                if mode == .folder { Text("При записи в папке появится заметка «\(title)».") }
            }
            .alert("Выбор назначения", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("Закрыть") {}
            } message: {
                Text(issue ?? "")
            }
    }

    private func select(_ path: String) {
        do { try MarkdownFolder.validate(path); choose(path, false) } catch { issue = error.localizedDescription }
    }

    private func item(_ label: String, icon: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(label, systemImage: icon).foregroundStyle(.primary)
                Spacer()
                if checked { Image(systemName: "checkmark").bold() }
            }
        }.accessibilityLabel(label)
    }
}

/// Notes presents its own account, folder and note picker inside the system share sheet.
struct ShareNote: UIViewControllerRepresentable {
    let book: Book
    let mark: Mark
    let complete: (Bool) -> Void

    static func content(_ book: Book, _ mark: Mark) -> NSAttributedString {
        let link = mark.link(in: book)
        let header = [book.title, book.byline, book.chapterTitles[mark.location.chapter]].filter { !$0.isEmpty }
            .joined(separator: " · ")
        let parts = [header, "«\(mark.quote)»", mark.note.trimmed, AppIdentity.openLabel]
        let result = NSMutableAttributedString(string: parts.filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n")
        // Keep the address even if the receiving extension strips rich text.
        result.append(NSAttributedString(string: link.absoluteString, attributes: [.link: link]))
        return result
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [Self.content(book, mark)], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, finished, _, error in
            DispatchQueue.main.async { complete(finished && error == nil) }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
