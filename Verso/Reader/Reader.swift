import SwiftUI
import QuickLook

private enum Panel: String, Identifiable {
    case contents, search, settings
    var id: String { rawValue }
}

struct Reader: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    let opened: OpenBook
    @State private var target: Jump
    @State private var position: Location
    @State private var status = PageStatus()
    @State private var pages: BookPages?
    @State private var scrub: Jump?
    @State private var panel: Panel?
    @State private var editing: Mark?
    @State private var palette: SelectionPopup?
    @State private var adjusting: Mark?
    @State private var bar = false
    @State private var preview: URL?
    @State private var illustration: Illustration?
    @State private var showNotice = false
    @State private var completed = false
    @State private var history = BrowsingHistory()

    init(opened: OpenBook, initial: Jump) {
        self.opened = opened
        _target = State(initialValue: initial)
        _position = State(initialValue: initial.location)
    }

    private var chapter: Int { target.location.chapter }
    private var style: Typesetting { library.style.resolved(systemDark: systemScheme == .dark) }
    private var ink: Color { Color(uiColor: style.foreground) }
    private var book: Book { library.book(opened.id)! }

    private var bookmark: Location? {
        book.bookmarks.first { $0.chapter == chapter && status.page(at: $0.offset) == status.index }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 44).overlay { revealControls }
            GeometryReader { geometry in
                let key = LayoutKey(size: geometry.size, style: style)
                let shown = scrub ?? target
                ReadingSurface(
                    chapters: opened.chapters, directory: library.files.folder(opened.id),
                    style: style, slides: library.readingMode == .slide && !reduceMotion,
                    marks: book.marks,
                    target: shown,
                    report: { result in
                        guard scrub == nil, shown.id == target.id else { return }
                        update(result)
                    }, turn: turn,
                    beginScrolling: {
                        history.begin(at: position)
                        bar = false
                    },
                    edit: {
                        bar = false; editing = $0
                    },
                    tools: {
                        bar = false; palette = $0
                    },
                    selectionTurn: move,
                    showPicture: { illustration = Illustration(file: $0) },
                    followContents: { index in
                        bar = false
                        move(Jump(location: Location(chapter: index)))
                    },
                    toggle: {
                        withAnimation(.easeInOut(duration: 0.18)) { bar.toggle() }
                    }
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
                .overlay {
                    if let palette, !palette.inHeader && !palette.showsNote { tools(palette) }
                }
                .task(id: key) { await paginate(key) }
            }
            .padding(.horizontal, style.margin).padding(.top, 12)
            footer.frame(height: 58).overlay { revealControls }
        }
        .overlay {
            ZStack {
                if let palette, palette.showsNote {
                    NotePreview(request: palette, save: { library.store($0, in: opened.id) }, edit: { editing = $0 })
                        .padding(.top, 56)
                        .id(palette.mark.id)
                }
            }
            .animation(.easeOut(duration: 0.22), value: palette?.showsNote)
        }
        .background(style.background.ignoresSafeArea())
        .foregroundStyle(ink)
        .preferredColorScheme(library.style.preferredScheme)
        .statusBarHidden(!bar && panel == nil && editing == nil)
        .readingBrightness(library.brightness)
        .onChange(of: panel) { _, value in
            if value != .settings { bar = false }
        }
        .onChange(of: phase) { _, value in if value != .active { cancelScrub() } }
        .onChange(of: library.jump) { _, value in
            if let value { panel = nil; palette = nil; adjusting = nil; editing = nil; preview = nil; move(value) }
        }
        .sheet(item: $panel) { item in
            switch item {
            case .settings:
                Typography().readingSheet()
            case .contents:
                Contents(bookID: opened.id, chapters: opened.chapters, current: chapter, initialTab: 0, navigate: move)
            case .search: FindText(chapters: opened.chapters, navigate: move)
            }
        }
        .sheet(item: $editing) { mark in
            MarkEditor(bookID: opened.id, initial: mark, pages: pages)
        }
        .sheet(item: $adjusting) { mark in
            RangeEditor(bookID: opened.id, mark: mark, pages: pages) { result in
                library.store(result, in: opened.id)
            }
        }
        .quickLookPreview($preview)
        .fullScreenCover(item: $illustration) { picture in
            picture
        }
        .alert("Об этой книге", isPresented: $showNotice) {
            Button("Понятно") {}
            Button("Открыть оригинал") { preview = library.files.original(book) }
        } message: {
            Text(book.notice ?? "")
        }
        .alert("Книга прочитана", isPresented: $completed) {
            Button("В библиотеку") { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
        .errors(library)
    }

    private func tools(_ request: SelectionPopup) -> some View {
        HighlightPalette(
            request: request, save: { library.store($0, in: opened.id) },
            note: { editing = $0 }, adjust: { adjusting = $0 })
    }

    // A picture or a table of links may occupy the entire text area.
    @ViewBuilder private var revealControls: some View {
        if !bar && palette == nil {
            Color.clear.contentShape(Rectangle()).onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) { bar = true }
            }
            .accessibilityHidden(true)
        }
    }

    private var header: some View {
        ZStack {
            if let palette, palette.inHeader && !palette.showsNote {
                tools(palette)
            } else {
                Text(book.title)
                    .font(.system(size: 15, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(ink.opacity(0.50)).padding(.horizontal, 68)
                    .accessibilityIdentifier("runningTitle")
            }
            if bar {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        control("xmark")
                    }
                    .accessibilityLabel("В библиотеку")
                    Spacer()
                    Button {
                        library.toggleBookmark(opened.id, bookmark ?? position)
                    } label: {
                        control(bookmark == nil ? "bookmark" : "bookmark.fill")
                    }
                    .accessibilityLabel("Закладка")
                    .accessibilityValue(bookmark == nil ? "Не добавлена" : "Добавлена")
                }.padding(.horizontal, 14)
            }
        }
    }

    private func control(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 21, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: symbol == "ellipsis" ? 48 : 44, height: symbol == "ellipsis" ? 48 : 44)
            .readingCircle().contentShape(Circle())
    }

    private var footer: some View {
        ZStack {
            if bar {
                HStack {
                    if let origin = history.origin, origin != position {
                        Button {
                            if let original = history.takeOrigin() {
                                seek(Jump(location: original))
                                bar = false
                            }
                        } label: {
                            control("arrow.uturn.backward")
                        }
                        .accessibilityLabel("Вернуться к месту чтения")
                        .accessibilityIdentifier("returnOrigin")
                        .accessibilityValue(pages.map { "Страница \($0.index(at: origin) + 1)" } ?? "")
                    }
                    Spacer()
                    actions
                }.padding(.horizontal, 26)
                if let pages, pages.count > 1 {
                    PageRail(
                        pages: pages, current: pages.index(at: position),
                        preview: scrub.map { pages.index(at: $0.location) },
                        ink: ink, accent: style.dark ? Color(0xFFA179) : Color(0xB54124),
                        change: { index in
                            guard let index else { cancelScrub(); return }
                            let location = pages.starts[index]
                            if scrub?.location != location { scrub = Jump(location: location) }
                        },
                        commit: { index in
                            guard pages.index(at: position) != index else { cancelScrub(); return }
                            move(Jump(location: pages.starts[index]))
                        }
                    )
                    .frame(maxWidth: 178).padding(.horizontal, 84).offset(y: -9)
                }
            }
            Group {
                if let pages {
                    let number = pages.index(at: scrub?.location ?? position) + 1
                    Text(bar ? "\(number) из \(pages.count)" : "\(number)")
                } else {
                    Text("…")
                }
            }
            .font(.system(size: 15, weight: scrub == nil ? .medium : .semibold).monospacedDigit())
            .foregroundStyle(ink.opacity(scrub == nil ? 0.58 : 1))
            .offset(y: bar ? 12 : 6)
            .allowsHitTesting(false)
            .accessibilityIdentifier("pageCount")
        }
    }

    private var actions: some View {
        Menu {
            Button {
                panel = .contents
            } label: {
                Label("Оглавление", systemImage: "list.bullet")
            }
            Button {
                panel = .search
            } label: {
                Label("Поиск по книге", systemImage: "magnifyingglass")
            }
            Button {
                panel = .settings
            } label: {
                Label("Темы и настройки", systemImage: "textformat")
            }
            Section {
                Menu {
                    Button {
                        move(Jump(location: Location()))
                    } label: {
                        Label("К началу книги", systemImage: "book")
                    }
                    if book.notice != nil {
                        Button {
                            showNotice = true
                        } label: {
                            Label("Об импорте", systemImage: "info.circle")
                        }
                    }
                    Button {
                        preview = library.files.original(book)
                    } label: {
                        Label("Оригинал · \(book.format)", systemImage: "doc")
                    }
                } label: {
                    Label("Ещё", systemImage: "ellipsis.circle")
                }
            }
        } label: {
            control("ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Меню чтения")
        .accessibilityIdentifier("readerMenu")
    }

    private func cancelScrub() {
        guard scrub != nil else { return }
        scrub = nil
        // The user may have scrolled beyond the last explicit jump.
        target = Jump(location: position)
    }

    private func paginate(_ key: LayoutKey) async {
        guard key.size.width > 10, key.size.height > 10, pages?.key != key else { return }
        cancelScrub()
        let chapters = opened.chapters, directory = library.files.folder(opened.id)
        if pages != nil {
            // Coalesce rapid slider edits. The visible page reflows immediately.
            try? await Task.sleep(for: .milliseconds(180))
        }
        guard !Task.isCancelled else { return }
        let worker = Task.detached(priority: .utility) {
            try BookPages(key: key, chapters: chapters, directory: directory)
        }
        do {
            let result = try await withTaskCancellationHandler(
                operation: { try await worker.value }, onCancel: { worker.cancel() })
            if !Task.isCancelled { pages = result }
        } catch is CancellationError {} catch { library.problem = error.localizedDescription }
    }

    private func update(_ next: PageStatus) {
        status = next
        let isEnd = chapter == opened.chapters.count - 1 && next.end && (next.index > 0 || target.location.offset > 0)
        position = Location(chapter: chapter, offset: next.first)
        library.progress(opened.id, position, finished: isEnd)
    }

    private func turn(_ direction: Int) {
        guard scrub == nil else { return }
        bar = false
        let i = status.index + direction
        if !style.scrolling && status.offsets.indices.contains(i) {
            move(Jump(location: Location(chapter: chapter, offset: status.offsets[i])))
        } else if opened.chapters.indices.contains(chapter + direction) {
            let at = chapter + direction
            let offset = direction == 1 ? 0 : max(0, book.lengths[at] - 1)
            move(Jump(location: Location(chapter: at, offset: offset)))
        } else if direction == 1 && (!style.scrolling || status.end) {
            library.progress(opened.id, position, finished: true)
            completed = true
        } else if direction == 1 {
            move(Jump(location: Location(chapter: chapter, offset: book.lengths[chapter] - 1)))
        } else if position.offset > 0 {
            move(Jump(location: Location()))
        }
    }

    private func move(_ jump: Jump) {
        if jump.location != position { history.begin(at: position) }
        seek(jump)
    }

    private func seek(_ jump: Jump) {
        scrub = nil
        if jump.location.chapter != chapter { status = PageStatus() }
        target = jump
        position = jump.location
        library.progress(opened.id, jump.location, finished: false)
    }

}

struct Contents: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let bookID: String
    let chapters: [Chapter]
    let current: Int
    let initialTab: Int
    let navigate: (Jump) -> Void
    @State private var tab = 0
    @State private var editing: Mark?
    private var book: Book { library.book(bookID)! }
    private func go(_ location: Location, _ length: Int = 0) {
        navigate(Jump(location: location, length: length))
        dismiss()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                Picker("Раздел", selection: $tab) {
                    Text("Главы").tag(0)
                    Text("Заметки").tag(1)
                    Text("Закладки").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal, 18)
                if tab == 0 {
                    ScrollViewReader { reader in
                        List(chapters.indices, id: \.self) { i in
                            Button {
                                go(Location(chapter: i))
                            } label: {
                                HStack(spacing: 14) {
                                    if book.format != "PDF" && book.format != "DOC" {
                                        Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Text(chapters[i].title).font(.book(19)).foregroundStyle(Color.ink)
                                    Spacer()
                                    if current == i { Image(systemName: "book.fill") }
                                }.padding(.vertical, 8)
                            }.accessibilityIdentifier("chapter-\(i)").id(i)
                        }.listStyle(.plain).onAppear { reader.scrollTo(current, anchor: .center) }
                    }
                } else if tab == 1 {
                    if book.marks.isEmpty {
                        ContentUnavailableView(
                            "Здесь будут заметки", systemImage: "highlighter",
                            description: Text("Зажмите слово и нажмите на маркер или значок заметки."))
                    } else {
                        List(book.marks.sorted(by: { $0.location < $1.location })) { mark in
                            AnnotationRow(
                                book: book, mark: mark, open: { go(mark.location, mark.range.length) },
                                edit: { editing = mark })
                        }.listStyle(.plain)
                    }
                } else if book.bookmarks.isEmpty {
                    ContentUnavailableView("Нет закладок", systemImage: "bookmark")
                } else {
                    List(book.bookmarks, id: \.self) { loc in
                        Button {
                            go(loc)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(chapters[loc.chapter].title).font(.headline)
                                Text((chapters[loc.chapter].text as NSString).substring(from: loc.offset))
                                    .font(.book(16)).foregroundStyle(Color.ink).lineLimit(2)
                            }
                        }.swipeActions { Button("Удалить", role: .destructive) { library.toggleBookmark(bookID, loc) } }
                    }.listStyle(.plain)
                }
            }
            .navigationTitle(book.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton() }
            .onAppear { tab = initialTab }
            .sheet(item: $editing) { MarkEditor(bookID: bookID, initial: $0) }
        }
    }
}

struct FindText: View {
    struct Result: Identifiable {
        let id: Location
        let length: Int
        let excerpt: String
    }
    let chapters: [Chapter]
    let navigate: (Jump) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results = [Result]()

    var body: some View {
        NavigationStack {
            List(results) { match in
                Button {
                    navigate(Jump(location: match.id, length: match.length))
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(chapters[match.id.chapter].title).font(.caption)
                        Text(match.excerpt).foregroundStyle(Color.ink).font(.book(17))
                    }
                }
            }
            .overlay {
                if results.isEmpty && !query.trimmed.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("Поиск по книге").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Слово или фраза")
            .toolbar { CloseButton() }
            .task(id: query) {
                let term = query.trimmed
                guard !term.isEmpty else { results = []; return }
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
                let found = await Task.detached { Self.search(term, chapters: chapters) }.value
                if !Task.isCancelled { results = found }
            }
        }
    }

    nonisolated static func search(_ term: String, chapters: [Chapter]) -> [Result] {
        var found: [Result] = []
        guard !term.isEmpty else { return [] }
        for (i, chapter) in chapters.enumerated() {
            let s = chapter.text as NSString
            var start = 0
            while start < s.length {
                let range = s.range(
                    of: term, options: [.caseInsensitive, .diacriticInsensitive],
                    range: NSRange(location: start, length: s.length - start))
                guard range.location != NSNotFound, range.length > 0 else { break }
                let begin = max(0, range.location - 45)
                let end = min(s.length, NSMaxRange(range) + 60)
                let text = s.substring(
                    with: s.rangeOfComposedCharacterSequences(for: NSRange(location: begin, length: end - begin)))
                found.append(
                    Result(
                        id: Location(chapter: i, offset: range.location), length: range.length, excerpt: text.oneLine))
                if found.count == 500 { return found }
                start = NSMaxRange(range)
            }
        }
        return found
    }
}
