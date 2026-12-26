import SwiftUI

@main
struct VersoApp: App {
    @State private var library: Library
    @Environment(\.scenePhase) private var phase

    init() {
        var files = LibraryFiles()
        #if DEBUG
            if let scope = ProcessInfo.processInfo.environment["VERSO_UI_TEST"], let id = UUID(uuidString: scope) {
                files = LibraryFiles(root: URL.temporaryDirectory.appending(path: id.uuidString))
            }
        #endif
        _library = State(initialValue: Library(files: files))
    }

    var body: some Scene {
        WindowGroup {
            Home()
                .tint(.vermilion)
                .environment(library)
                .task { await library.bootstrap() }
                .onOpenURL { library.handle($0) }
                .onChange(of: phase) { _, value in
                    if value != .active { library.save() }
                }
        }
    }
}

struct Home: View {
    @Environment(Library.self) private var library
    @State private var tab = 0

    var body: some View {
        @Bindable var library = library
        TabView(selection: $tab) {
            Shelf()
                .tabItem { Label("Книги", systemImage: "books.vertical.fill") }.tag(0)
            Notebooks()
                .tabItem { Label("Заметки", systemImage: "quote.bubble.fill") }.tag(1)
            Preferences()
                .tabItem { Label("Настройки", systemImage: "gearshape.fill") }.tag(2)
        }
        .overlay {
            if library.loading || library.importing != nil {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                        if let file = library.importing {
                            Text(file).font(.subheadline).multilineTextAlignment(.center).lineLimit(4)
                            if file != "Готовим библиотеку" { Button("Отменить") { library.cancelImport() } }
                        }
                    }
                    .padding(26).frame(maxWidth: 250).background(
                        .regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                }
            }
        }
        .fullScreenCover(
            item: $library.reading,
            onDismiss: {
                library.jump = nil; library.save()
            }
        ) { opened in
            if let book = library.book(opened.id) {
                Reader(opened: opened, initial: library.jump ?? Jump(location: book.position))
                    .id(opened.id).environment(library).tint(.vermilion)
            }
        }
        .alert(
            "Перенос из Apple Книг",
            isPresented: Binding(
                get: { library.transferReport != nil }, set: { if !$0 { library.transferReport = nil } })
        ) {
            Button("Готово", role: .cancel) {}
        } message: {
            Text(library.transferReport ?? "")
        }
        .errors(library)
    }
}
