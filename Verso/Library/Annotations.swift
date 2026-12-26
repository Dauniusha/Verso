import SwiftUI

extension View {
    func noteStripe(_ color: Ink) -> some View {
        padding(.leading, 14)
            .overlay(alignment: .leading) {
                Capsule().fill(color.tint).frame(width: 4).accessibilityHidden(true)
            }
    }
}

struct AnnotationRow: View {
    @Environment(Library.self) private var library
    let book: Book
    let mark: Mark
    let open: () -> Void
    let edit: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if mark.localOnly == true {
                    Image(systemName: "iphone").accessibilityLabel("Только в Версо")
                } else if mark.shareManually == true {
                    Image(systemName: "square.and.arrow.up").accessibilityLabel("Ручная отправка")
                } else if library.data.sync.service != .local {
                    Image(systemName: mark.needsSync ? "clock" : "checkmark.icloud")
                        .accessibilityLabel(mark.needsSync ? "В очереди" : "Отправлено")
                }
                Spacer()
                Menu {
                    Button(action: edit) { Label("Изменить", systemImage: "square.and.pencil") }
                    Button {
                        UIPasteboard.general.url = mark.link(in: book)
                    } label: {
                        Label("Скопировать ссылку", systemImage: "link")
                    }
                    ShareLink(item: NotePayload(book, mark, library.data.sync).markdown) {
                        Label("Поделиться", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body).frame(width: 40, height: 32)
                }.accessibilityLabel("Действия с заметкой")
            }.font(.caption).foregroundStyle(Color.faded)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(mark.quote).font(.book(18)).lineSpacing(3).lineLimit(5).noteStripe(mark.color)
                    if !mark.note.isEmpty { Text(mark.note).font(.body).lineLimit(5) }
                    Text(book.chapterTitles[mark.location.chapter]).font(.caption).foregroundStyle(Color.faded)
                        .lineLimit(1)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Color.ink).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 12)
        .swipeActions { Button("Изменить", action: edit).tint(.vermilion) }
    }
}

struct Notebooks: View {
    @Environment(Library.self) private var library
    @State private var filter = ""
    @State private var notesOnly = false
    @State private var editing: Mark?
    @State private var selectedID = ""
    @State private var confirm = false
    private struct Unplaced: Identifiable {
        let book: Book
        let clip: BooksPackage.Clip
        var id: String { book.id + clip.id }
    }

    private var unmatched: [Unplaced] {
        library.books.flatMap { book in
            (book.unplaced ?? []).compactMap { clip -> Unplaced? in
                guard
                    (!notesOnly || !clip.note.isEmpty)
                        && (filter.isEmpty
                            || [book.title, clip.note, clip.quote].contains(where: {
                                $0.localizedCaseInsensitiveContains(filter)
                            }))
                else { return nil }
                return Unplaced(book: book, clip: clip)
            }
        }
    }

    var body: some View {
        let loose = unmatched
        let items = library.annotations.filter { book, mark in
            (!notesOnly || !mark.note.isEmpty)
                && (filter.isEmpty
                    || [book.title, mark.quote, mark.note, mark.path].contains {
                        $0.localizedCaseInsensitiveContains(filter)
                    })
        }
        VStack(spacing: 0) {
            PageTitle(title: "Заметки") {
                if library.data.sync.service != .local && !library.unsent.isEmpty {
                    RoundButton(icon: "arrow.triangle.2.circlepath", label: "Отправить из очереди") { confirm = true }
                        .disabled(library.sending)
                }
            }
            if library.annotations.isEmpty && !library.books.contains(where: { $0.unplaced?.isEmpty == false }) {
                ContentUnavailableView(
                    "Здесь будут ваши цитаты", systemImage: "quote.opening",
                    description: Text("Зажмите слово в книге и нажмите на маркер или значок заметки."))
            } else {
                VStack(spacing: 12) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.faded)
                        TextField("Книга, цитата или заметка", text: $filter)
                        if !filter.isEmpty {
                            Button {
                                filter = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                        }
                    }.padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
                    Picker("Фильтр", selection: $notesOnly) {
                        Text("Все заметки").tag(false)
                        Text("С комментарием").tag(true)
                    }.pickerStyle(.segmented)
                }.padding(.horizontal, 22).padding(.bottom, 8)
                if items.isEmpty && loose.isEmpty {
                    ContentUnavailableView.search(text: filter)
                } else {
                    List {
                        ForEach(items, id: \.1.id) { book, mark in
                            AnnotationRow(
                                book: book, mark: mark,
                                open: {
                                    library.open(book, at: Jump(location: mark.location, length: mark.range.length))
                                },
                                edit: {
                                    selectedID = book.id; editing = mark
                                }
                            )
                            .listRowBackground(Color.clear).listRowInsets(
                                EdgeInsets(top: 12, leading: 22, bottom: 8, trailing: 22))
                        }
                        ForEach(loose) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item.book.title).font(.subheadline.weight(.semibold))
                                if !item.clip.quote.isEmpty { Text(item.clip.quote).font(.book(18)).noteStripe(.honey) }
                                if !item.clip.note.isEmpty { Text(item.clip.note) }
                                Label("Без точного места", systemImage: "text.magnifyingglass").font(.caption)
                                    .foregroundStyle(Color.faded)
                            }.textSelection(.enabled).padding(.vertical, 8).listRowBackground(Color.clear)
                                .swipeActions {
                                    Button("Удалить", role: .destructive) {
                                        library.removeClip(item.clip, in: item.book.id)
                                    }
                                }
                        }
                    }.listStyle(.plain).scrollDismissesKeyboard(.immediately)
                }
            }
        }.background(Color.canvas.ignoresSafeArea())
            .sheet(item: $editing) { mark in MarkEditor(bookID: selectedID, initial: mark) }
            .confirmationDialog(
                "Отправить заметки в «\(library.data.sync.service.rawValue)»? В очереди — \(library.unsent.count).",
                isPresented: $confirm, titleVisibility: .visible
            ) {
                Button("Отправить") { library.retry() }
            } message: {
                if library.data.pending != nil {
                    Text(
                        "Для последней отправки нет подтверждения. Сначала проверьте, не появилась ли запись в Заметках."
                    )
                }
            }
    }
}

private struct QuotePreview: View {
    let quote: String
    let color: Ink
    let style: Typesetting
    let height: CGFloat
    @State private var layout: Layout?

    private struct Layout: Equatable {
        let height: CGFloat
        let continuesAbove: Bool
        let continuesBelow: Bool
    }

    var body: some View {
        let inset = min(12, height * 0.08)
        let limit = max(1, height - 2 * inset)
        let edge = min(38, limit * 0.16)
        let continues = layout?.continuesBelow == true
        ScrollView {
            TextSample(style: style, text: quote)
                .equatable()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(quote)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("noteQuote")
                .onGeometryChange(for: Layout.self) { proxy in
                    let rect = proxy.frame(in: .scrollView)
                    return Layout(
                        height: rect.height, continuesAbove: rect.minY < -1, continuesBelow: rect.maxY > limit + 1)
                } action: {
                    layout = $0
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(layout?.height ?? limit, limit))
        .overlay(alignment: .bottom) {
            if continues {
                Rectangle().fill(.ultraThinMaterial)
                    .frame(height: edge)
                    .mask(LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .mask {
            VStack(spacing: 0) {
                if layout?.continuesAbove == true {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: edge)
                }
                Color.black
                if continues {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: edge)
                }
            }
        }
        .accessibilityIdentifier("quotePreview")
        .noteStripe(color)
        .padding(.horizontal, style.margin)
        .padding(.vertical, inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height, alignment: .top)
        .background(style.background)
    }
}

struct MarkEditor: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var heightClass
    let bookID: String
    let pages: BookPages?
    @State private var mark: Mark
    @State private var deleting = false
    @State private var error: String?
    @FocusState private var focused: Bool
    @State private var choosing = false
    @State private var adjusting = false
    @State private var sharing = false
    @State private var shared = false
    @State private var fieldsHeight: CGFloat = 306
    init(bookID: String, initial: Mark, pages: BookPages? = nil) {
        self.bookID = bookID
        self.pages = pages
        _mark = State(initialValue: initial)
    }
    private var existing: Bool { library.book(bookID)?.marks.contains(where: { $0.id == mark.id }) == true }
    private var manual: Bool { mark.shareManually == true }

    private func persist() {
        library.store(mark, in: bookID)
        dismiss()
    }

    private var palette: some View {
        HStack(spacing: 0) {
            InkChoices(selected: mark.color, hitHeight: 48) { mark.color = $0 }
            Divider().frame(height: 22)
            Button {
                focused = false
                adjusting = true
            } label: {
                Image(systemName: "selection.pin.in.out")
                    .font(.system(size: 17, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Изменить границы")
            .accessibilityIdentifier("editBounds")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).padding(.bottom, 4)
    }

    private func actions(for book: Book) -> some View {
        HStack(spacing: 0) {
            Button {
                UIPasteboard.general.url = mark.link(in: book)
            } label: {
                Label("Скопировать ссылку", systemImage: "link")
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityIdentifier("copyNoteLink")
            ShareLink(item: NotePayload(book, mark, library.data.sync).markdown) {
                Label("Поделиться", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityIdentifier("shareNote")
            Button(role: .destructive) {
                deleting = true
            } label: {
                Label("Удалить заметку", systemImage: "trash")
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityIdentifier("deleteNote")
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .font(.body)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16).padding(.vertical, 2)
        .overlay(alignment: .top) { Divider() }
    }

    private var fields: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Комментарий").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary).padding(.horizontal, 16)
                VStack(spacing: 0) {
                    TextField("О чём вы подумали?", text: $mark.note, axis: .vertical)
                        .font(.title3)
                        .focused($focused)
                        .lineLimit(heightClass == .compact ? 3 : 4, reservesSpace: true)
                        .accessibilityIdentifier("noteInput")
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider().padding(.horizontal, 16)
                    palette
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
                Button {
                    focused = false; choosing = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: manual ? "square.and.arrow.up" : "folder")
                        Text("Куда сохранить")
                        Spacer(minLength: 0)
                        Text(
                            mark.localOnly == true
                                ? "В Версо" : manual ? "Apple Заметки" : mark.path.isEmpty ? "По умолчанию" : mark.path
                        )
                        .lineLimit(2).truncationMode(.middle)
                        .foregroundStyle(Color.primary).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.right").font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 16).padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .font(.subheadline).foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
                .accessibilityIdentifier("noteDestination")
                destinationHelp.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
                if let error { Text(error).foregroundStyle(.red).padding(.horizontal, 16) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                fieldsHeight = ceil($0)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder private var destinationHelp: some View {
        let config = library.data.sync
        if mark.localOnly == true {
            Text("Перенесённая заметка остаётся в «Версо», пока вы сами не выберете другое место.")
        } else if manual {
            Text("Нажмите «Поделиться», затем «Заметки» и выберите заметку. Для этой цитаты автоотправка отключена.")
        } else if config.service == .notes {
            Text("Команда «\(config.command(for: mark.path))»")
        } else if config.service == .local {
            Text("Сохраняется на этом iPhone.")
        } else if let book = library.book(bookID) {
            Text("\(config.folderName) / \(NotePayload(book, mark, config).path)")
        }
    }

    var body: some View {
        let style = library.style.resolved(systemDark: scheme == .dark)
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { area in
                    // The quote absorbs spare height, even for a single word.
                    // Only the fields scroll when the keyboard leaves little room.
                    let form = min(fieldsHeight, area.size.height * 0.72)
                    VStack(spacing: 0) {
                        QuotePreview(
                            quote: mark.quote, color: mark.color, style: style, height: area.size.height - form
                        )
                        .id(mark.quote)
                        fields.frame(height: form)
                    }
                }
                if existing, let book = library.book(bookID) { actions(for: book) }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(existing ? "Заметка" : "Новая заметка").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(style.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button(manual ? "Поделиться" : "Готово") {
                        do {
                            if !mark.path.trimmed.isEmpty { try MarkdownFolder.validate(mark.path.trimmed) }
                            if manual { focused = false; shared = false; sharing = true } else { persist() }
                        } catch { self.error = error.localizedDescription; focused = false }
                    }.bold().accessibilityIdentifier("saveNote")
                }
            }
            .sheet(isPresented: $choosing) {
                if let book = library.book(bookID) { NotePicker(book: book, mark: $mark) }
            }
            .sheet(isPresented: $adjusting) {
                RangeEditor(bookID: bookID, mark: mark, pages: pages) { mark = $0 }
            }
            .sheet(isPresented: $sharing, onDismiss: { if shared { persist() } }) {
                if let book = library.book(bookID) {
                    ShareNote(book: book, mark: mark) { success in
                        shared = success; sharing = false
                    }
                }
            }
            .confirmationDialog(
                "Удалить выделение и комментарий только с iPhone?", isPresented: $deleting,
                titleVisibility: .visible
            ) {
                Button("Удалить", role: .destructive) {
                    library.delete(mark, in: bookID); dismiss()
                }
            }
        }
        .tint(.vermilion)
        .preferredColorScheme(library.style.preferredScheme)
        // Fractions are relative to the available sheet height, excluding the top inset.
        // With sheet margins this leaves about a fifth of the screen above the editor.
        .presentationDetents(heightClass == .compact ? [.large] : [.fraction(0.88), .large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
    }
}
