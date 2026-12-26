import SwiftUI
import PhotosUI

struct BooksImport: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var suggestions: [BooksScan.Suggestion] = []
    @State private var selected: Set<String> = []
    @State private var busy: String?
    @State private var message: String?
    @State private var query = ""
    @State private var pasted = ""
    @State private var suggested: Book?

    var body: some View {
        NavigationStack {
            Group {
                if suggestions.isEmpty { options } else { review }
            }
            .navigationTitle(suggestions.isEmpty ? "Из Apple Книг" : "Проверьте прогресс")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $suggested) { book in
                BookTransferForm(book: book, initialText: pasted).onDisappear { pasted = "" }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if suggestions.isEmpty { CloseButton() } else { Button("Назад") { suggestions = [] } }
                }
            }
            .disabled(busy != nil || library.importing != nil)
            .overlay {
                if let title = busy ?? library.importing {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text(title).multilineTextAlignment(.center).lineLimit(4)
                        if library.importing != nil { Button("Отменить") { library.cancelImport() } }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                }
            }
            .alert("Перенос", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("Готово", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                Task { await scan(items) }
            }
            .fileImporter(
                isPresented: $choosing, allowedContentTypes: LibraryFiles.types + [LibraryFiles.packageType],
                allowsMultipleSelection: true
            ) { result in
                do {
                    let urls = try result.get()
                    if urls.contains(where: { $0.pathExtension.lowercased() == "versobooks" }) { dismiss() }
                    library.add(urls)
                } catch { message = error.localizedDescription }
            }
            .errors(library)
        }
        .interactiveDismissDisabled(busy != nil || library.importing != nil)
    }

    private var options: some View {
        List {
            Section {
                Button {
                    choosing = true
                } label: {
                    Label("Выбрать книги", systemImage: "folder")
                }
            } header: {
                Text("Файлы книг")
            } footer: {
                Text(
                    "Выберите сразу все оригиналы EPUB или PDF в «Файлах». Если книги уже в «Версо», пропустите этот шаг."
                )
            }
            Section {
                PhotosPicker(selection: $photos, maxSelectionCount: 30, matching: .images) {
                    Label("Выбрать снимки", systemImage: "photo.on.rectangle.angled")
                }.disabled(library.books.isEmpty)
            } header: {
                Text("Прогресс и прочитанные книги")
            } footer: {
                Text(
                    "В «Книгах» откройте библиотеку списком. Сделайте снимки с названиями и процентами или словом «Прочитано». «Версо» найдёт совпадения на iPhone."
                )
            }
            if !library.books.isEmpty {
                Section {
                    if pasted.isEmpty {
                        HStack(spacing: 12) {
                            PasteButton(payloadType: String.self) { values in
                                let raw = values.joined(separator: "\n\n")
                                let books = library.books, files = library.files
                                busy = "Ищем книгу"
                                Task {
                                    let target = await Task.detached(priority: .userInitiated) {
                                        BooksTransfer.suggestedBook(raw, books: books, files: files)
                                    }.value
                                    busy = nil
                                    pasted = raw
                                    if let target { suggested = target }
                                }
                            }
                            Text("из «Книг»").foregroundStyle(.secondary)
                        }
                    } else {
                        HStack {
                            Text("Выберите книгу для вставки").font(.subheadline)
                            Spacer()
                            Button("Отмена") { pasted = "" }
                        }
                    }
                } header: {
                    Text("Выделения и заметки")
                } footer: {
                    Text(
                        "В «Книгах» выберите несколько выделений и нажмите «Поделиться» → «Скопировать». «Версо» попробует найти книгу по цитате."
                    )
                }
                Section {
                    if library.books.count > 6 {
                        TextField("Найти книгу", text: $query).autocorrectionDisabled()
                    }
                    ForEach(library.books.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) })
                    { book in
                        NavigationLink {
                            BookTransferForm(book: book, initialText: pasted).onDisappear { pasted = "" }
                        } label: {
                            HStack(spacing: 14) {
                                Jacket(book: book).frame(width: 32)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(book.title).font(.body.weight(.medium)).lineLimit(2)
                                    Text(book.finished ? "Прочитано" : book.byline.isEmpty ? book.format : book.byline)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.padding(.vertical, 2)
                        }.accessibilityIdentifier("transfer-\(book.id)")
                    }
                } header: {
                    Text(pasted.isEmpty ? "Выбрать книгу вручную" : "Книги")
                }
            }
        }.scrollDismissesKeyboard(.immediately)
    }

    private var review: some View {
        List {
            Section {
                ForEach(suggestions) { item in
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            Text(item.book.title).foregroundStyle(.primary).lineLimit(2)
                            Spacer()
                            Text(item.status.label).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text(
                    "Выбраны книги с более поздним прогрессом. Место по проценту будет приблизительным. Повторяющиеся названия и спорные совпадения пропущены."
                )
            }
        }.safeAreaInset(edge: .bottom) {
            Button {
                let items = suggestions.filter { selected.contains($0.id) }
                busy = "Сохраняем прогресс"
                Task {
                    defer { busy = nil }
                    do {
                        try await library.applyScans(items)
                        suggestions = []
                        message = "Книг обновлено — \(items.count)."
                    } catch { message = error.localizedDescription }
                }
            } label: {
                Text("Применить · \(selected.count)").bold().frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(selected.isEmpty).padding()
        }
    }

    private func scan(_ items: [PhotosPickerItem]) async {
        defer { busy = nil; photos = [] }
        busy = "Ищем книги"
        var found: [BooksScan.Suggestion] = []
        let books = library.books
        var failed = 0
        for (i, item) in items.enumerated() {
            busy = "Ищем книги · \(i+1) из \(items.count)"
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { failed += 1; continue }
                let matches = try await Task.detached(priority: .userInitiated) {
                    try BooksScan.matches(BooksScan.recognize(data), books: books)
                }.value
                found += matches
            } catch { failed += 1 }
        }
        suggestions = BooksScan.unique(found)
        selected = Set(suggestions.filter(\.selected).map(\.id))
        if failed == items.count {
            message = "Не удалось прочитать снимки. Проверьте, что они загружены на iPhone."
        } else if suggestions.isEmpty {
            message =
                "Совпадений нет. Проверьте, что книги добавлены в «Версо», а на снимке видны названия и прогресс в режиме списка. Можно также выбрать книгу ниже."
        } else if failed > 0 {
            message = "Не удалось обработать снимков — \(failed). Проверьте остальные совпадения."
        }
    }
}

struct BookTransferForm: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let book: Book
    @State private var mode = 0
    @State private var phrase = ""
    @State private var percent: Double
    @State private var finished: Bool
    @State private var notes = ""
    @State private var busy = false
    @State private var success = false
    @State private var message: String?

    init(book: Book, initialText: String = "") {
        self.book = book
        _notes = State(initialValue: initialText)
        _finished = State(initialValue: book.finished)
        _percent = State(initialValue: (book.fraction(book.position) * 100).rounded())
    }

    var body: some View {
        Form {
            Section {
                Toggle("Прочитано", isOn: $finished).accessibilityIdentifier("importFinished")
                Picker("Место чтения", selection: $mode) {
                    Text("Оставить").tag(0)
                    Text("По фразе").tag(1)
                    Text("По %").tag(2)
                }.pickerStyle(.segmented)
                if mode == 1 {
                    TextField("Фраза с нужной страницы", text: $phrase, axis: .vertical).lineLimit(2...5)
                    PasteButton(payloadType: String.self) { phrase = $0.joined(separator: " ") }
                } else if mode == 2 {
                    HStack {
                        Slider(value: $percent, in: 0...100, step: 1)
                        Text("\(Int(percent)) %").monospacedDigit().frame(minWidth: 55)
                    }
                }
            } header: {
                Text("Место чтения")
            } footer: {
                if mode == 1 { Text("Скопируйте несколько слов с открытой страницы в «Книгах».") }
                if mode == 2 { Text("Положение будет приблизительным, поскольку вёрстка может отличаться.") }
            }
            Section {
                TextField("Цитаты и комментарии", text: $notes, axis: .vertical)
                    .lineLimit(3...8).accessibilityIdentifier("importQuotes")
                HStack {
                    PasteButton(payloadType: String.self) { values in
                        notes += (notes.isEmpty ? "" : "\n\n") + values.joined(separator: "\n\n")
                    }
                    Spacer()
                    if !notes.trimmed.isEmpty {
                        Text("Фрагментов — \(BooksTransfer.parse(notes).count)").font(.caption).foregroundStyle(
                            .secondary)
                    }
                }
            } header: {
                Text("Выделения и заметки")
            } footer: {
                Text(
                    "В «Книгах» откройте выделения, выберите сразу несколько, нажмите «Поделиться» и «Скопировать». Вставьте их здесь. Заметки останутся в «Версо»."
                )
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(book.title).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text(busy ? "Сохраняем…" : "Перенести").bold().frame(maxWidth: .infinity)
            }.accessibilityIdentifier("applyTransfer").buttonStyle(.borderedProminent).controlSize(.large).padding()
                .disabled(
                    busy || (mode == 1 && phrase.trimmed.isEmpty)
                        || (mode == 0 && finished == book.finished && notes.trimmed.isEmpty))
        }
        .interactiveDismissDisabled(busy)
        .navigationBarBackButtonHidden(busy)
        .alert(
            success ? "Готово" : "Перенос",
            isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
        ) {
            Button("Закрыть", role: .cancel) { if success { dismiss() } }
        } message: {
            Text(message ?? "")
        }
    }
    private func save() {
        let update = BooksTransfer.Update(
            fraction: mode == 2 ? percent / 100 : nil, phrase: mode == 1 ? phrase : "", finished: finished,
            clips: BooksTransfer.parse(notes))
        busy = true
        Task {
            defer { busy = false }
            do {
                let report = try await library.transfer(update, into: book.id)
                success = true
                if update.clips.isEmpty { dismiss() } else { message = report.message }
            } catch { message = error.localizedDescription }
        }
    }
}
