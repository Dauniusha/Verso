import SwiftUI
import UniformTypeIdentifiers

struct Preferences: View {
    @Environment(Library.self) private var library
    @State private var appearance = false
    @State private var configure = false
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            PageTitle(title: "Настройки") { EmptyView() }
            Form {
                Section("Чтение") {
                    Button {
                        appearance = true
                    } label: {
                        Label("Темы и настройки", systemImage: "textformat").foregroundStyle(Color.ink)
                    }
                }
                Section {
                    Button {
                        configure = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(library.data.sync.service.rawValue).foregroundStyle(Color.ink)
                                if library.data.sync.service == .notes {
                                    Text("Команда «\(library.data.sync.shortcut)»").font(.footnote).foregroundStyle(
                                        Color.faded)
                                } else if library.data.sync.service == .markdown {
                                    Text(library.data.sync.folderName).font(.footnote).foregroundStyle(Color.faded)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.faded)
                        }
                    }.accessibilityIdentifier("configureSync")
                    if library.data.sync.service != .local {
                        LabeledContent("В очереди", value: "\(library.unsent.count)")
                        if library.sending {
                            ProgressView()
                        } else if !library.unsent.isEmpty {
                            Button(library.data.pending == nil ? "Отправить из очереди" : "Повторить отправку") {
                                if library.data.pending != nil { confirm = true } else { library.retry() }
                            }
                        }
                    }
                } header: {
                    Text("Синхронизация заметок")
                } footer: {
                    if library.data.sync.service == .local {
                        Text(
                            "Подключите Apple Заметки или выберите папку в «Файлах» для автоматической записи цитат и комментариев."
                        )
                    } else if library.data.pending != nil {
                        Text(
                            "Ждём подтверждения от «Команд». Перед повтором проверьте, не появилась ли запись в Заметках."
                        )
                    } else {
                        Text(
                            "Изменения передаются из «\(AppIdentity.name)». Удаление на iPhone не затрагивает внешние копии. Внешние правки не загружаются."
                        )
                    }
                }
                Section("Как читать") {
                    Label(
                        "Листайте свайпом или касанием края страницы. Коснитесь центра для доступа к меню. Зажмите полоску внизу и ведите пальцем, чтобы перейти на другую страницу.",
                        systemImage: "hand.tap")
                    Label(
                        "Зажмите слово. Нажмите «Выделить» для выбора цвета или «Заметка» для комментария. В разделе «Границы» можно выделить текст на двух страницах.",
                        systemImage: "highlighter")
                    Label(
                        "Коснитесь цветного фрагмента, чтобы изменить границы или выбрать папку. Для разовой отправки в Apple Заметки откройте «Куда сохранить».",
                        systemImage: "folder")
                    Label(
                        "Нажмите «…» у книги, чтобы отметить её прочитанной, добавить в избранное или открыть оригинал.",
                        systemImage: "books.vertical")
                }.font(.subheadline)
                Section("О приложении") {
                    Text(
                        "\(AppIdentity.name) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"
                    ).font(.book(20, .semibold))
                    Text(
                        "Книги и прогресс хранятся на устройстве. Стартовые рассказы созданы для этой библиотеки. Их можно удалить."
                    ).font(.footnote)
                }
            }.scrollContentBackground(.hidden)
        }
        .background(Color.canvas.ignoresSafeArea())
        .sheet(isPresented: $appearance) {
            Typography().readingBrightness(library.brightness).readingSheet()
        }
        .sheet(isPresented: $configure) { SyncEditor(initial: library.data.sync) }
        .alert("Запись может продублироваться", isPresented: $confirm) {
            Button("Отмена", role: .cancel) {}
            Button("Отправить ещё раз") { library.retry() }
        }
    }
}

struct SyncEditor: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var options: SyncOptions
    @State private var picking = false
    @State private var issue: String?
    init(initial: SyncOptions) { _options = State(initialValue: initial) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Способ", selection: $options.service) {
                        ForEach(Service.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                if options.service != .local {
                    Section {
                        Toggle("Отправлять при сохранении", isOn: $options.automatic)
                        TextField("Папка по умолчанию", text: $options.path).autocorrectionDisabled()
                    } header: {
                        Text("Путь по умолчанию")
                    } footer: {
                        Text(
                            "После смены назначения прежние заметки можно отправить из очереди. Для отдельной заметки выберите «Куда сохранить» в редакторе."
                        )
                    }
                }
                if options.service == .notes {
                    Section {
                        TextField("Имя команды", text: $options.shortcut).autocorrectionDisabled()
                        Text(
                            "1. Создайте быструю команду «\(options.shortcut)». Для iOS 26 выберите действие Заметок «Создать заметку из Markdown». В поле содержимого передайте «Ввод команды»."
                        )
                        Text(
                            "2. Выберите папку «\(options.path)» в самом действии. Можно использовать добавление Markdown в существующую заметку. Для других путей сделайте копии, например «\(options.shortcut) — Работа/Идеи»."
                        )
                        Text(
                            "3. Последним действием добавьте «Текст» со значением OK латиницей. Оно подтвердит запись. Сохраните команду."
                        )
                        Link("Создать в «Командах»", destination: URL(string: "shortcuts://create-shortcut")!)
                    } header: {
                        Text("Настройка Apple Заметок")
                    } footer: {
                        Text(
                            "На ранних iOS сначала преобразуйте Markdown в форматированный текст, затем передайте его в «Создать заметку». Отправка откроет «Команды». При правке создаётся новая версия, старая останется в Заметках."
                        )
                    }
                }
                if options.service == .markdown {
                    Section {
                        Button {
                            picking = true
                        } label: {
                            Label(
                                options.folderName.isEmpty ? "Выбрать папку" : options.folderName, systemImage: "folder"
                            )
                        }
                    } footer: {
                        Text(
                            "Выберите папку iCloud Drive или хранилище Obsidian. По умолчанию у каждой книги свой файл .md. При отправке обновляется только блок заметки между служебными комментариями."
                        )
                    }
                }
            }
            .navigationTitle("Синхронизация").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        options.path = options.path.trimmed
                        options.shortcut = options.shortcut.trimmed
                        if !options.path.isEmpty, (try? MarkdownFolder.validate(options.path)) == nil {
                            issue = "Проверьте путь. Пример — Чтение/Работа."
                            return
                        }
                        library.configure(options)
                        dismiss()
                    }
                    .disabled(
                        options.service == .notes && options.shortcut.trimmed.isEmpty
                            || options.service == .markdown && options.bookmark == nil)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                do {
                    let url = try result.get()
                    guard url.startAccessingSecurityScopedResource() else {
                        throw ImportError("К этой папке нет доступа.")
                    }
                    defer { url.stopAccessingSecurityScopedResource() }
                    options.bookmark = try url.bookmarkData(
                        options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
                    options.folderName = url.lastPathComponent
                } catch { issue = error.localizedDescription }
            }
            .alert("Синхронизация", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("Закрыть") {}
            } message: {
                Text(issue ?? "")
            }
        }
    }
}
