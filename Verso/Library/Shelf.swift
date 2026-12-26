import SwiftUI
import QuickLook

private extension Color {
    static let completion = Color(0x176B58, 0x7FD5B9)
}

private struct FinishedRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: rect.width, y: 0))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.height * 0.81))
        path.addLine(to: CGPoint(x: 0, y: rect.height))
        path.closeSubpath()
        return path
    }
}

struct Jacket: View {
    @Environment(Library.self) private var library
    let book: Book
    @State private var art: UIImage?

    var body: some View {
        Color.clear.aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let art {
                    if book.format == "PDF" {
                        Color.white.overlay { Image(uiImage: art).resizable().scaledToFit() }
                    } else {
                        Image(uiImage: art).resizable().scaledToFill()
                    }
                } else {
                    let colors = [0x254942, 0x874936, 0x2F4256, 0x674457, 0x78572C]
                    Color(colors[(Int(book.id.prefix(2), radix: 16) ?? 0) % colors.count])
                        .overlay {
                            VStack(spacing: 6) {
                                Spacer()
                                Text(book.title).font(.book(18, .semibold)).lineLimit(6).minimumScaleFactor(0.5)
                                Spacer()
                                Text(book.format).font(.caption2.weight(.semibold)).tracking(1.5)
                            }
                            .padding(10).multilineTextAlignment(.center).foregroundStyle(.white)
                            .overlay(Rectangle().stroke(.white.opacity(0.4))).padding(6)
                        }
                }
            }
            .overlay(alignment: .leading) {
                LinearGradient(
                    colors: [.black.opacity(0.30), .white.opacity(0.16), .black.opacity(0.2), .clear],
                    startPoint: .leading, endPoint: .trailing
                ).frame(width: 8)
            }
            .overlay(alignment: .topTrailing) {
                if book.finished {
                    GeometryReader { proxy in
                        let width = min(22, max(15, proxy.size.width * 0.21))
                        let ribbon = FinishedRibbon()
                        ribbon.fill(
                            LinearGradient(
                                colors: [Color(0x135845), Color(0x269077), Color(0x137160)],
                                startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .overlay { ribbon.stroke(.white.opacity(0.4), lineWidth: 0.65) }
                        .frame(width: width, height: width * 1.32)
                        .overlay {
                            Image(systemName: "checkmark").font(.system(size: width * 0.56, weight: .heavy))
                                .foregroundStyle(.white).offset(y: -width * 0.12)
                        }
                        .shadow(color: .black.opacity(0.27), radius: 2, y: 2)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, width * 0.36)
                    }.transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.18), radius: 5, x: 2, y: 5)
            .accessibilityHidden(true)
            .task(id: book.id) {
                let url = library.files.cover(book.id)
                art = await Task.detached { UIImage(contentsOfFile: url.path) }.value
            }
    }
}

enum ShelfSort: String, CaseIterable {
    case recent = "По дате", title = "По названию", author = "По автору"
}

struct Shelf: View {
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completions = 0
    @State private var picker = false
    @State private var appleBooks = false
    @State private var transfer: Book?
    @State private var query = ""
    @State private var searching = false
    @FocusState private var focused: Bool
    @State private var remove: Book?
    @State private var source: URL?
    @State private var favorites = false
    @AppStorage("shelfList") private var list = false
    @AppStorage("sort") private var sort = ShelfSort.recent

    private var featured: Book? {
        guard !searching, !favorites, library.books.count > 1 || library.books.first?.lastRead != nil else {
            return nil
        }
        return library.books.filter { $0.lastRead != nil }.max(by: { $0.lastRead! < $1.lastRead! })
            ?? library.books.first
    }
    private var books: [Book] {
        let currentID = featured?.id
        let results = library.books.filter { book in
            book.id != currentID && (!favorites || book.favorite)
                && (query.isEmpty || (book.title + " " + book.byline).localizedCaseInsensitiveContains(query))
        }
        switch sort {
        case .recent: return results
        case .title: return results.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author: return results.sorted { $0.byline.localizedStandardCompare($1.byline) == .orderedAscending }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageTitle(title: "Библиотека") {
                RoundButton(icon: searching ? "xmark" : "magnifyingglass", label: searching ? "Закрыть поиск" : "Поиск")
                {
                    withAnimation {
                        searching.toggle(); query = ""; focused = searching
                    }
                }
                Menu {
                    Button {
                        picker = true
                    } label: {
                        Label("Из файлов", systemImage: "folder")
                    }
                    Button {
                        appleBooks = true
                    } label: {
                        Label("Из Apple Книг", systemImage: "books.vertical")
                    }
                } label: {
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                        .frame(width: 42, height: 42).foregroundStyle(.white).background(Color(0xB34326), in: Circle())
                }.accessibilityLabel("Импорт книги")
            }
            if searching {
                TextField("Название или автор", text: $query).focused($focused)
                    .padding(13).background(Color.panel, in: RoundedRectangle(cornerRadius: 14)).padding(
                        .horizontal, 22)
            }
            if library.books.isEmpty {
                ContentUnavailableView {
                    Label("На полке пока пусто", systemImage: "books.vertical")
                } description: {
                    Text("EPUB, PDF, DOC, DOCX, RTF и TXT")
                } actions: {
                    Button("Добавить книгу") { picker = true }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let current = featured { hero(current).padding(.top, 6).padding(.bottom, 14) }
                        if !books.isEmpty || searching || favorites {
                            controls
                            if books.isEmpty {
                                ContentUnavailableView(
                                    favorites ? "В избранном пока пусто" : "Книг не найдено",
                                    systemImage: favorites ? "heart" : "magnifyingglass")
                            } else if list {
                                LazyVStack(spacing: 16) {
                                    ForEach(books) { item in row(item) }
                                }
                            } else {
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 94), spacing: 18, alignment: .top)],
                                    alignment: .leading, spacing: 24
                                ) {
                                    ForEach(books) { item in tile(item) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22).padding(.bottom, 44)
                }.scrollDismissesKeyboard(.immediately)
            }
        }
        .foregroundStyle(Color.ink).background(Color.canvas.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: completions)
        .sheet(isPresented: $appleBooks) { BooksImport() }
        .sheet(item: $transfer) { book in
            NavigationStack {
                BookTransferForm(book: book)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton() } }
            }
        }
        .fileImporter(
            isPresented: $picker, allowedContentTypes: LibraryFiles.types + [LibraryFiles.packageType],
            allowsMultipleSelection: true
        ) {
            result in
            switch result {
            case .success(let files): library.add(files)
            case .failure(let error): library.problem = error.localizedDescription
            }
        }
        .quickLookPreview($source)
        .alert(
            "Удалить книгу?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
            presenting: remove
        ) { book in
            Button("Удалить", role: .destructive) { library.remove(book) }
            Button("Отмена", role: .cancel) {}
        } message: { book in
            Text(
                "«\(book.title)», её прогресс и заметки будут удалены с этого iPhone. Исходный файл в «Файлах» и внешние заметки сохранятся."
            )
        }
    }

    private func tile(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                library.open(book)
            } label: {
                Jacket(book: book).overlay(alignment: .topLeading) {
                    if book.favorite {
                        Image(systemName: "heart.fill").foregroundStyle(.white).shadow(radius: 3).padding(7)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(book.title)
            .accessibilityValue(book.finished ? "Прочитано" : "")
            .overlay(alignment: .bottomTrailing) { bookMenu(book, onCover: true) }
            VStack(alignment: .leading, spacing: 5) {
                Text(book.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                if book.progress > 0 { progress(book) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .onTapGesture { library.open(book) }
            .accessibilityHidden(true)
        }
        .contextMenu { actions(book) }
    }

    private func bookMenu(_ book: Book, onCover: Bool = false) -> some View {
        Menu {
            actions(book)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: onCover ? 15 : 18, weight: .bold))
                .foregroundStyle(onCover ? .white : Color.ink)
                .frame(width: 28, height: 28)
                .background(onCover ? Color.black.opacity(0.46) : Color.clear, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Действия с книгой «\(book.title)»")
        .accessibilityIdentifier("bookMenu-\(book.id)")
    }

    private func hero(_ book: Book) -> some View {
        HStack(spacing: 20) {
            Button {
                library.open(book)
            } label: {
                Jacket(book: book)
            }
            .frame(maxWidth: 134).accessibilityLabel(book.title).buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 8) {
                Text(book.finished ? "ПРОЧИТАНО" : book.lastRead == nil ? "ПЕРВАЯ КНИГА" : "СЕЙЧАС ЧИТАЮ")
                    .font(.system(size: 10, weight: .bold)).tracking(1.1)
                    .foregroundStyle(book.finished ? Color.completion : Color.vermilion)
                    .lineLimit(1).minimumScaleFactor(0.78).padding(.trailing, 24)
                Text(book.title).font(.book(25, .semibold)).lineLimit(3).minimumScaleFactor(0.7)
                if !book.byline.isEmpty {
                    Text(book.byline).font(.subheadline).foregroundStyle(Color.faded).lineLimit(2)
                }
                if book.lastRead != nil && !book.finished { progress(book) }
                Button {
                    library.open(book, at: book.finished ? Jump(location: Location()) : nil)
                } label: {
                    HStack(spacing: 8) {
                        Text(book.finished ? "Заново" : book.lastRead == nil ? "Читать" : "Продолжить")
                            .font(.system(size: 15, weight: .semibold)).minimumScaleFactor(0.8).lineLimit(1)
                        Image(systemName: book.finished ? "arrow.counterclockwise" : "arrow.right").font(
                            .footnote.weight(.bold))
                    }.foregroundStyle(Color.canvas).padding(.horizontal, 17).frame(height: 41).background(
                        Color.ink, in: Capsule())
                }
                .padding(.top, 6).accessibilityIdentifier("resume")
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18).background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
        .overlay(alignment: .topTrailing) { bookMenu(book).padding(3) }
        .contextMenu { actions(book) }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Text(favorites ? "Избранное" : searching ? "Поиск" : "На полке").font(.book(25, .semibold))
            Text("\(books.count)").font(.subheadline.weight(.medium)).foregroundStyle(Color.faded).padding(.leading, 3)
            Spacer()
            Menu {
                Picker("Сортировка", selection: $sort) {
                    ForEach(ShelfSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Button {
                    favorites.toggle()
                } label: {
                    Label(favorites ? "Все книги" : "Избранное", systemImage: favorites ? "books.vertical" : "heart")
                }
            } label: {
                Image(systemName: favorites ? "heart.fill" : "arrow.up.arrow.down").frame(width: 38, height: 44)
            }.accessibilityLabel("Фильтр и сортировка")
            Button {
                list.toggle()
            } label: {
                Image(systemName: list ? "square.grid.2x2" : "list.bullet").frame(width: 34, height: 44)
            }.accessibilityLabel(list ? "Сетка" : "Список")
        }.padding(.top, 8).padding(.bottom, 8)
    }

    private func row(_ book: Book) -> some View {
        HStack(spacing: 4) {
            Button {
                library.open(book)
            } label: {
                HStack(spacing: 16) {
                    Jacket(book: book).frame(width: 58)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(book.title).font(.book(20, .semibold))
                        Text([book.byline, book.format].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Color.faded)
                        progress(book)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).contextMenu { actions(book) }
            bookMenu(book)
        }
    }

    @ViewBuilder private func progress(_ book: Book) -> some View {
        if book.finished {
            HStack(spacing: 3) {
                Image(systemName: "laurel.leading")
                Text("Прочитано")
                Image(systemName: "laurel.trailing")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.completion)
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .ignore).accessibilityLabel("Прочитано")
        } else {
            HStack(spacing: 6) {
                ProgressView(value: book.progress).frame(maxWidth: 120)
                Text(book.progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption).foregroundStyle(Color.faded)
            }
        }
    }

    @ViewBuilder private func actions(_ book: Book) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.44, bounce: 0.24)) {
                if library.setFinished(book.id, !book.finished), !book.finished { completions += 1 }
            }
        } label: {
            Label(
                book.finished ? "Снять отметку «Прочитано»" : "Пометить прочитанным",
                systemImage: book.finished ? "arrow.uturn.backward" : "checkmark.circle")
        }.accessibilityIdentifier("toggleFinished")
        Button {
            library.favorite(book.id)
        } label: {
            Label(
                book.favorite ? "Убрать из избранного" : "В избранное",
                systemImage: book.favorite ? "heart.slash" : "heart")
        }
        Button {
            transfer = book
        } label: {
            Label("Перенести из Apple Книг", systemImage: "book.pages")
        }
        Button {
            source = library.files.original(book)
        } label: {
            Label("Оригинал · \(book.format)", systemImage: "doc")
        }
        ShareLink(item: library.files.original(book)) { Label("Поделиться", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) {
            remove = book
        } label: {
            Label("Удалить книгу", systemImage: "trash")
        }
    }
}
