import XCTest
import PDFKit
@testable import Verso

final class VersoTests: XCTestCase {
    let files = LibraryFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: files.root)
    }

    func fixture(_ name: String, _ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext))
    }

    func sample() throws -> Book {
        try files.importBook(XCTUnwrap(Bundle.main.url(forResource: "Beacon", withExtension: "epub")), known: [])
    }

    func testVersoNameAndExistingLinks() throws {
        let book = try sample()
        XCTAssertEqual(AppIdentity.name, "Версо")
        XCTAssertEqual(book.byline, "Редакция «Версо»")
        XCTAssertEqual(SyncOptions().shortcut, "Версо")
        var old = SyncOptions()
        old.shortcut = "Поля"
        let saved = try JSONDecoder().decode(SyncOptions.self, from: JSONEncoder().encode(old))
        let mark = Mark(location: Location(), quote: "Маяк")
        let payload = NotePayload(book, mark, saved)
        XCTAssertEqual(payload.command, "Поля")
        XCTAssertTrue(payload.markdown.contains("[Открыть в Версо](polya-reader://read/"))
        XCTAssertEqual(Anchor(mark.link(in: book))?.bookID, book.id)
    }

    @MainActor func testReadStatusIsIndependentOfPosition() async throws {
        let b = try sample()
        try files.save(Catalog(books: [b]))
        let library = Library(files: files)
        await library.bootstrap()
        let place = Location(chapter: 1, offset: 12)
        library.progress(b.id, place, finished: false)
        library.toggleBookmark(b.id, place)
        let marked = try XCTUnwrap(library.book(b.id))
        XCTAssertTrue(library.setFinished(b.id, true))
        XCTAssertEqual(library.book(b.id)?.progress, 1)
        XCTAssertEqual(library.book(b.id)?.lastRead, marked.lastRead)
        let reopened = Library(files: files)
        await reopened.bootstrap()
        XCTAssertEqual(reopened.book(b.id)?.finished, true)
        XCTAssertEqual(reopened.book(b.id)?.position, place)
        XCTAssertEqual(reopened.book(b.id)?.bookmarks, [place])
        reopened.progress(b.id, place, finished: false)
        XCTAssertEqual(reopened.book(b.id)?.finished, true)
        XCTAssertTrue(reopened.setFinished(b.id, false))
        let unmarked = Library(files: files)
        await unmarked.bootstrap()
        XCTAssertEqual(unmarked.book(b.id)?.progress, marked.progress)
        XCTAssertEqual(unmarked.book(b.id)?.position, place)
        unmarked.progress(b.id, place, finished: true)
        XCTAssertEqual(unmarked.book(b.id)?.finished, true)
    }

    func testCharter() throws {
        let face = Typeface.charter.resolve(Face(), size: 20, heavy: false)
        XCTAssertEqual(face.familyName, "Charter")
        XCTAssertTrue(
            Typeface.charter.resolve(Face(italic: true), size: 22, heavy: true).fontDescriptor.symbolicTraits.contains([
                .traitBold, .traitItalic,
            ]))
        let letters = Array("Книга".utf16)
        var glyphs = Array(repeating: CGGlyph(0), count: letters.count)
        XCTAssertTrue(CTFontGetGlyphsForCharacters(face, letters, &glyphs, letters.count))
    }

    func testRangeAcrossChaptersAndUnicode() throws {
        let chapters = [
            Chapter(title: "1", text: "Лёд 🌊"), Chapter(title: "2", text: "🚣🏽 Медленно"),
            Chapter(title: "3", text: "Дом"),
        ]
        let mark = Mark(location: Location(chapter: 0, offset: 4), quote: "🌊", note: "Вода", path: "Путь")
        let selection = try QuoteSelection(chapters: chapters, mark: mark)
        let next = selection.step(.end, in: selection.initial, forward: true)
        XCTAssertEqual(selection.tapped(8, in: selection.initial), next)
        let result = try XCTUnwrap(selection.updated(next, color: .sky))
        XCTAssertEqual(result.id, mark.id)
        XCTAssertEqual(result.note, mark.note)
        XCTAssertEqual(result.path, mark.path)
        XCTAssertEqual(result.quote, "🌊\n\n🚣🏽")
        XCTAssertEqual(result.end, Location(chapter: 1, offset: 4))
        XCTAssertEqual(result.range(in: 0, length: 6), NSRange(location: 4, length: 2))
        XCTAssertEqual(result.range(in: 1, length: 13), NSRange(location: 0, length: 4))
        XCTAssertNil(result.range(in: 2, length: 3))
        let restored = try QuoteSelection(chapters: chapters, mark: result)
        XCTAssertEqual(restored.initial, next)
        let shift = restored.moving(.start, in: next, to: 5)
        XCTAssertEqual(shift.location, 4)
        let first = restored.step(.end, in: next, forward: false)
        XCTAssertEqual(restored.updated(first, color: .mint)?.quote, "🌊")
        XCTAssertNil(restored.updated(first, color: .mint)?.end)
        let typesetter = Typesetter(style: Typesetting(), size: CGSize(width: 350, height: 650), directory: files.root)
        for i in [0, 1] {
            let layout = typesetter.compose(chapters[i], marks: [result], chapterIndex: i)
            XCTAssertNotNil(layout.attribute(.backgroundColor, at: i == 0 ? 4 : 0, effectiveRange: nil))
            XCTAssertNil(layout.attribute(.backgroundColor, at: i == 0 ? 0 : 5, effectiveRange: nil))
        }
    }

    func testPageDragFlickDistanceAndReversal() {
        for sign: CGFloat in [-1, 1] {
            let drag = PageDrag(distance: sign * 115, velocity: 0, width: 440)
            XCTAssertEqual(drag.direction, sign < 0 ? 1 : -1)
            XCTAssertTrue(drag.commits)
            XCTAssertFalse(PageDrag(distance: sign * 42, velocity: 0, width: 375).commits)
            XCTAssertTrue(PageDrag(distance: sign * 42, velocity: sign * 640, width: 440).commits)
            XCTAssertFalse(PageDrag(distance: sign * 142, velocity: -sign * 600, width: 375).commits)
        }
    }

    @MainActor func testReadingModesSurviveThemeAndRelaunch() async throws {
        var old = Catalog()
        old.style.scrolling = true
        try files.save(old)
        let library = Library(files: files)
        await library.bootstrap()
        XCTAssertEqual(library.readingMode, .scroll)
        for mode in [ReadingMode.instant, .slide, .scroll] {
            let before = LayoutKey(size: CGSize(width: 350, height: 610), style: library.style)
            library.readingMode = mode
            XCTAssertEqual(before, LayoutKey(size: before.size, style: library.style))
            library.selectTheme(library.style.page == .sand ? .cream : .sand)
            XCTAssertEqual(library.readingMode, mode)
            XCTAssertTrue(library.save())
            let reload = Library(files: files)
            await reload.bootstrap()
            XCTAssertEqual(reload.readingMode, mode)
        }
    }

    func testHoldNeedsRearmingAfterEachTurn() {
        var hold = EdgeHold()
        XCTAssertEqual(EdgeHold.seconds, 0.6)
        hold.update(y: 596, height: 600)
        XCTAssertEqual(hold.direction, 1)
        hold.update(y: 565, height: 600)
        XCTAssertNil(hold.direction)
        hold.update(y: 2, height: 600)
        XCTAssertEqual(hold.direction, -1)
        hold.consume()
        hold.update(y: -5, height: 600)
        XCTAssertTrue(hold.consumed)
        XCTAssertNil(hold.direction)
        hold.update(y: 200, height: 600)
        XCTAssertFalse(hold.consumed)
        hold.update(y: 620, height: 600)
        XCTAssertEqual(hold.direction, 1)
    }

    func testInlineQuoteCrossesAndRetractsAcrossChapters() throws {
        let chapters = [Chapter(title: "1", text: "У моря."), Chapter(title: "2", text: "— 🚣🏽 Уже рядом!")]
        let old = Mark(location: Location(offset: 2), quote: "моря", note: "Вода", color: .mint, path: "Идеи")
        var quote = InlineQuote(chapter: 0, word: old.range, existing: old)
        let second = chapters[1].text
        let words = QuoteWords.ranges(in: second, range: NSRange(location: 0, length: second.utf16.count))
        let page = Location()..<Location(offset: 7)
        XCTAssertFalse(quote.canTurn(-1, moving: .end, page: page))
        XCTAssertFalse(quote.canTurn(1, moving: .start, page: page))
        quote.move(.end, chapter: 1, word: try XCTUnwrap(words.first))
        let extended = try XCTUnwrap(quote.mark(in: chapters))
        XCTAssertEqual(extended.id, old.id)
        XCTAssertEqual(extended.note, old.note)
        XCTAssertEqual(extended.color, old.color)
        XCTAssertEqual(extended.path, old.path)
        XCTAssertEqual(extended.quote, "моря.\n\n— 🚣🏽")
        XCTAssertEqual(extended.upperBound, Location(chapter: 1, offset: 6))
        XCTAssertTrue(quote.canTurn(1, moving: .start, page: page))
        quote.move(.start, chapter: 1, word: try XCTUnwrap(words.last))
        XCTAssertEqual(quote.mark(in: chapters), extended)
        quote.move(.end, chapter: 0, word: old.range)
        XCTAssertEqual(quote.mark(in: chapters), old)
    }

    @MainActor func testRangeEditMovesAnchorAndKeepsOneNote() async throws {
        var book = try sample()
        var mark = Mark(
            location: Location(chapter: 0, offset: 10), quote: "паром", note: "Комментирую", path: "Чтение/Маяк")
        mark.receipt = mark.revision
        book.marks = [mark]
        try files.save(Catalog(books: [book]))
        let oldLink = mark.link(in: book)
        let library = Library(files: files)
        await library.bootstrap()
        let selection = try QuoteSelection(chapters: files.read(book.id), mark: mark)
        let expanded = selection.step(.start, in: selection.initial, forward: false)
        let result = try XCTUnwrap(selection.updated(expanded, color: mark.color))
        XCTAssertEqual(result.quote, "Последний паром")
        library.store(result, in: book.id)
        let reload = Library(files: files)
        await reload.bootstrap()
        XCTAssertEqual(reload.annotations.count, 1)
        XCTAssertEqual(reload.unsent.count, 1)
        XCTAssertNotEqual(reload.annotations.first?.1.revision, mark.revision)
        reload.handle(oldLink)
        for _ in 0..<100 where reload.reading == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(reload.jump?.location, Location())
        XCTAssertEqual(reload.jump?.length, 15)
    }

    func testNoteDirectoryListsOnlySafeDestinations() throws {
        let folder = files.root.appending(path: "Идеи")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["Мысли.md", "Список.MD", "Пример.txt", ".скрытый.md"] {
            try "Запись".write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(
            at: folder.appending(path: "Копия.md"), withDestinationURL: folder.appending(path: "Мысли.md"))
        try fm.createSymbolicLink(at: files.root.appending(path: "Алиас"), withDestinationURL: folder)
        XCTAssertEqual(try NoteDirectory.read(root: files.root, folder: "").folders, ["Идеи"])
        let listing = try NoteDirectory.read(root: files.root, folder: "Идеи")
        XCTAssertEqual(Set(listing.files), ["Мысли.md", "Список.MD"])
        XCTAssertTrue(listing.folders.isEmpty)
        XCTAssertThrowsError(try NoteDirectory.read(root: files.root, folder: "../Идеи"))
        XCTAssertThrowsError(try NoteDirectory.read(root: files.root, folder: "Алиас"))
        let picked = NoteDirectory.path("Идеи", "Мысли.md")
        let recent = NoteDirectory.recent([picked, "Идеи/Позже/1", picked], in: "Идеи")
        XCTAssertEqual(recent.files, ["Мысли.md"])
        XCTAssertEqual(recent.folders, ["Позже"])
        let book = try sample()
        let mark = Mark(location: Location(), quote: "Последний", path: picked)
        try MarkdownFolder().write(NotePayload(book, mark, .init()), to: files.root)
        let saved = try String(contentsOf: folder.appending(path: "Мысли.md"), encoding: .utf8)
        XCTAssertTrue(saved.hasPrefix("Запись"))
        XCTAssertTrue(saved.contains(mark.link(in: book).absoluteString))
    }

    @MainActor func testManualSharingIncludesAnchorWithoutAutomaticDuplicate() async throws {
        let book = try sample()
        let mark = Mark(location: Location(), quote: "Последний", note: "Мой текст", shareManually: true)
        let content = ShareNote.content(book, mark)
        XCTAssertTrue(content.string.contains(mark.note))
        XCTAssertTrue(content.string.contains(mark.link(in: book).absoluteString))
        XCTAssertEqual(
            content.attribute(.link, at: content.length - 1, effectiveRange: nil) as? URL, mark.link(in: book))
        try files.save(Catalog(books: [book], sync: SyncOptions(service: .notes)))
        let library = Library(files: files) { _ in
            XCTFail("Unexpected automatic sync"); return false
        }
        await library.bootstrap()
        library.store(mark, in: book.id)
        library.retry()
        XCTAssertTrue(library.unsent.isEmpty)
        XCTAssertFalse(library.sending)
        XCTAssertNil(library.data.pending)
    }

    @MainActor func testThemeSwitchAndMigration() async throws {
        let book = try sample()
        var old = Catalog(books: [book])
        old.style.tracking = 1.25
        let legacy = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("themeStyles"))
        try legacy.write(to: files.catalog)
        let lib = Library(files: files)
        await lib.bootstrap()
        XCTAssertEqual(lib.style.tracking, 1.25)
        lib.selectTheme(.green)
        lib.style.margin = 32
        lib.style.wordSpacing = 3.5
        lib.style.font = .palatino
        lib.style.appearance = .system
        lib.style.size = 23
        lib.selectTheme(.cream)
        XCTAssertEqual(lib.style.tracking, 1.25)
        XCTAssertEqual(lib.style.size, 23)
        XCTAssertNil(lib.style.wordSpacing)
        XCTAssertTrue(lib.style.resolved(systemDark: true).dark)
        XCTAssertFalse(lib.style.resolved(systemDark: false).dark)
        XCTAssertTrue(lib.save())
        let reload = Library(files: files)
        await reload.bootstrap()
        reload.selectTheme(.green)
        XCTAssertEqual(reload.style.font, .palatino)
        XCTAssertEqual(reload.style.margin, 32)
        XCTAssertEqual(reload.style.wordSpacing, 3.5)
        XCTAssertEqual(reload.style.size, 23)
        XCTAssertEqual(reload.theme(.green, defaults: true).font, .avenir)
        XCTAssertEqual(reload.books.count, 1)
    }

    func testAbsolutePagesAndChapterMarks() throws {
        let book = try sample()
        let directory = files.folder(book.id)
        let chapters = try files.read(book.id)
        let size = CGSize(width: 336, height: 610)
        let key = LayoutKey(size: size, style: Typesetting())
        let pages = try BookPages(key: key, chapters: chapters, directory: directory)
        XCTAssertEqual(pages.starts.first, Location())
        XCTAssertEqual(pages.boundaries.count, chapters.count - 1)
        for (i, start) in pages.starts.enumerated() {
            XCTAssertTrue(book.contains(start))
            XCTAssertEqual(pages.index(at: start), i)
            XCTAssertEqual(pages.index(at: pages.fraction(at: i)), i)
        }
        for (i, boundary) in pages.boundaries.enumerated() {
            XCTAssertEqual(pages.starts[boundary], Location(chapter: i + 1, offset: 0))
        }
        XCTAssertEqual(pages.index(at: -0.5), 0)
        XCTAssertEqual(pages.index(at: 1.2), pages.count - 1)
        var changed = Typesetting()
        changed.appearance = .dark
        XCTAssertEqual(key, LayoutKey(size: size, style: changed))
        changed.size = 32
        let large = try BookPages(key: LayoutKey(size: size, style: changed), chapters: chapters, directory: directory)
        XCTAssertGreaterThan(large.count, pages.count)
        XCTAssertEqual(large.index(at: Location(chapter: 1)), large.boundaries[0])
    }

    func testBrowsingRemembersFirstForwardTurn() {
        var history = BrowsingHistory()
        let initial = Location(chapter: 3, offset: 458)
        history.begin(at: initial)
        for i in 1...250 { history.begin(at: Location(chapter: i + 3, offset: 200)) }
        XCTAssertEqual(history.takeOrigin(), initial)
        XCTAssertNil(history.takeOrigin())
        history.begin(at: Location(chapter: 7))
        XCTAssertEqual(history.origin, Location(chapter: 7))
    }

    @MainActor func testFileRequestsDuringLaunch() async throws {
        try files.save(Catalog())
        let lib = Library(files: files)
        lib.handle(try fixture("Anchors", "epub"))
        lib.handle(try fixture("Russian", "doc"))
        lib.handle(try fixture("Word", "docx"))
        await lib.bootstrap()
        for _ in 0..<100 where lib.importing != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(lib.problem)
        XCTAssertEqual(lib.books.map(\.format).sorted(), ["DOC", "DOCX", "EPUB"])
    }

    func testEPUBResourceAndDuplicate() throws {
        let b = try sample()
        XCTAssertEqual(b.title, "Северный маяк")
        XCTAssertEqual(b.chapterTitles, ["Последний паром", "Мастерская", "Список"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.cover(b.id).path))
        let copy = files.root.appending(path: "rename.epub")
        try FileManager.default.copyItem(at: files.original(b), to: copy)
        XCTAssertThrowsError(try files.importBook(copy, known: [b.id]))
        XCTAssertEqual(try files.read(b.id).count, 3)
    }

    func testEPUBAnchorsAndUnicode() throws {
        let b = try files.importBook(fixture("Anchors", "epub"), known: [])
        let c = try files.read(b.id)
        XCTAssertEqual(b.chapterTitles, ["Берег", "Волны"])
        XCTAssertEqual(c.map(\.text), ["Тихий прилив.", "🌊 Море"])
        XCTAssertTrue(c[0].spans.contains { $0.face.bold })
        let run = try XCTUnwrap(c.last?.spans.last)
        XCTAssertTrue(run.face.italic)
        XCTAssertEqual(run.face.scale, 0.8, accuracy: 0.01)
        XCTAssertEqual((c[1].text as NSString).substring(with: run.range), "Море")
        let found = try XCTUnwrap(FindText.search("море", chapters: c).first)
        XCTAssertEqual(found.id, Location(chapter: 1, offset: 3))
    }

    func testWord97AndOpenXML() throws {
        for ext in ["doc", "docx"] {
            let b = try files.importBook(fixture("Word", ext), known: [])
            let chapters = try files.read(b.id)
            XCTAssertEqual(chapters.map(\.title), ["Chapter 1", "Chapter 2"], ext)
            let first = try XCTUnwrap(chapters.first)
            XCTAssertTrue(first.text.contains("Ordinary text. Bold word. Test. Fixed."), first.text)
            XCTAssertTrue(first.spans.contains { $0.face.bold && $0.face.heading == 0 }, ext)
            XCTAssertTrue(first.spans.contains { $0.face.italic }, ext)
            XCTAssertTrue(first.spans.contains { $0.face.family?.hasPrefix("Courier") == true }, ext)
        }
        let ru = try files.importBook(fixture("Russian", "doc"), known: [])
        XCTAssertEqual(ru.chapterTitles, ["Глава 1", "Глава 2"])
        XCTAssertTrue(try files.read(ru.id)[1].text.contains("Река, поезд, платформа."))
    }

    func testPDFTextFontsAndOutline() throws {
        let dest = files.root.appending(path: "original.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600))
        let data = renderer.pdfData { context in
            for i in 1...2 {
                context.beginPage()
                ("Title \(i)" as NSString).draw(
                    at: CGPoint(x: 20, y: 30), withAttributes: [.font: UIFont(name: "Georgia-Bold", size: 26)!])
                ("The brown fox jumps over the lazy dog." as NSString).draw(
                    at: CGPoint(x: 20, y: 80), withAttributes: [.font: UIFont(name: "Georgia", size: 12)!])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let outline = PDFOutline()
        for i in 0...1 {
            let item = PDFOutline()
            item.label = "Section \(i+1)"
            item.destination = PDFDestination(page: try XCTUnwrap(document.page(at: i)), at: CGPoint(x: 0, y: 500))
            outline.insertChild(item, at: i)
        }
        document.outlineRoot = outline
        XCTAssertTrue(document.write(to: dest))
        let b = try files.importBook(dest, known: [])
        XCTAssertEqual(b.chapterTitles, ["Section 1", "Section 2"])
        let first = try XCTUnwrap(files.read(b.id).first)
        XCTAssertTrue(first.text.contains("brown fox"))
        XCTAssertTrue(first.spans.contains { $0.face.scale > 1.2 })
        XCTAssertNotNil(b.notice)
    }

    func testScanIsRecognized() throws {
        let rect = CGRect(x: 0, y: 0, width: 580, height: 800)
        let page = UIGraphicsImageRenderer(bounds: rect).image { context in
            UIColor.white.setFill()
            context.fill(rect)
            let words = "Reading across the ocean\nA boat at the lighthouse"
            (words as NSString).draw(
                at: CGPoint(x: 50, y: 120),
                withAttributes: [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black])
        }
        let doc = UIGraphicsPDFRenderer(bounds: rect).pdfData { context in
            context.beginPage()
            page.draw(in: rect)
        }
        let file = files.root.appending(path: "Scan.pdf")
        try doc.write(to: file)
        XCTAssertTrue(PDFDocument(data: doc)?.page(at: 0)?.string?.trimmed.isEmpty ?? true)
        let book = try files.importBook(file, known: [])
        XCTAssertTrue(try files.read(book.id)[0].text.lowercased().contains("ocean"))
        XCTAssertTrue(book.notice?.contains("распознавание") == true)
    }

    @MainActor func testLateCallbackCannotAcknowledgeAnEdit() async throws {
        var book = try sample()
        var mark = Mark(location: Location(), quote: "Последний паром", note: "До")
        book.marks = [mark]
        let options = SyncOptions(service: .notes, automatic: false)
        let delivery = NotePayload(book, mark, options).transfer
        try files.save(Catalog(books: [book], sync: options, pending: delivery))
        let library = Library(files: files)
        await library.bootstrap()
        let callback = try XCTUnwrap(URL(string: "polya-reader://delivery/\(delivery.token)/success?result=OK"))
        mark.note = "После"
        library.store(mark, in: book.id)
        library.handle(callback)
        XCTAssertNil(library.data.pending)
        XCTAssertEqual(library.unsent.first?.1.note, "После")
        let reload = Library(files: files)
        await reload.bootstrap()
        XCTAssertEqual(reload.unsent.count, 1)
        XCTAssertNil(reload.data.pending)
    }

    func testMalformedFilesAndBounds() throws {
        XCTAssertThrowsError(try BookArchive(Data(repeating: 0, count: 260)))
        XCTAssertThrowsError(try LegacyWord(Data(repeating: 0, count: 42)))
        let data = try Data(contentsOf: fixture("Word", "doc"))
        for size in [0, 1, 16, 71, 512, 1023, 5000] {
            XCTAssertThrowsError(try LegacyWord(Data(data.prefix(size))).decode(title: "x"))
        }
        let b = try sample()
        XCTAssertEqual(b.location(at: 0), Location())
        XCTAssertEqual(b.location(at: 1), Location(chapter: 2, offset: b.lengths[2] - 1))
        XCTAssertFalse(b.contains(Location(chapter: Int.max, offset: 0)))
        XCTAssertFalse(b.contains(Location(chapter: 0, offset: Int.max)))
    }

    func testMarkdownInsertionAndUpdate() throws {
        let b = try sample()
        var mark = Mark(
            location: Location(chapter: 1, offset: 0), quote: "Мастерская", note: "Первая версия", path: "Эссе/Образы")
        let other = Mark(location: Location(), quote: "Последний", path: "Эссе/Образы")
        let service = MarkdownFolder()
        let url = files.root.appending(path: "Эссе/Образы.md")
        try service.write(NotePayload(b, mark, .init()), to: files.root)
        try service.write(NotePayload(b, other, .init()), to: files.root)
        var contents = try String(contentsOf: url, encoding: .utf8)
        contents += "\nСвободная запись"
        try contents.write(to: url, atomically: true, encoding: .utf8)
        mark.note = "Вторая версия"
        try service.write(NotePayload(b, mark, .init()), to: files.root)
        let result = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(result.components(separatedBy: "Открыть в Версо").count, 3)
        XCTAssertTrue(result.contains(mark.link(in: b).absoluteString))
        XCTAssertTrue(result.contains(other.link(in: b).absoluteString))
        XCTAssertTrue(result.contains("Свободная запись"))
        XCTAssertTrue(result.contains(mark.note))
        XCTAssertFalse(result.contains("Первая версия"))
        for bad in ["../escape", "/absolute", "a/../x", "a//x", "~/../foo"] {
            XCTAssertThrowsError(try MarkdownFolder.validate(bad))
        }
        try FileManager.default.createSymbolicLink(
            at: files.root.appending(path: "outside"), withDestinationURL: files.root.deletingLastPathComponent())
        mark.path = "outside/link"
        XCTAssertThrowsError(try service.write(NotePayload(b, mark, .init()), to: files.root))
    }

    func testShortcutsProtocol() throws {
        let b = try sample()
        let mark = Mark(location: Location(), quote: "Время", note: "c++ & мир ?#", path: "Наука/Тезисы")
        let job = NotePayload(b, mark, .init())
        guard case .open(let url) = try AppleNotes().deliver(job) else { return XCTFail() }
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let params = Dictionary(uniqueKeysWithValues: parts.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(params["name"], "Версо — Наука/Тезисы")
        XCTAssertEqual(params["text"], job.markdown)
        let receipt = try XCTUnwrap(params["x-success"])
        XCTAssertEqual(job.transfer.callback(URL(string: receipt + "?result=OK")!), true)
        XCTAssertEqual(job.transfer.callback(URL(string: receipt)!), false)
        XCTAssertEqual(job.transfer.callback(URL(string: params["x-cancel"]!)!), false)
        XCTAssertEqual(job.transfer.callback(URL(string: params["x-error"]!)!), false)
        XCTAssertNil(job.transfer.callback(URL(string: "polya-reader://delivery/invalid/success?result=OK")!))
    }

    @MainActor func testAutomaticSyncAndRetryWithSimulatedShortcut() async throws {
        let book = try sample()
        try files.save(Catalog(books: [book]))
        var calls: [URL] = []
        let library = Library(
            files: files,
            openShortcut: {
                calls.append($0); return true
            })
        await library.bootstrap()
        let old = Mark(location: Location(), quote: "Последний", note: "Локальная")
        library.store(old, in: book.id)
        library.configure(SyncOptions(service: .notes))
        let current = Mark(location: Location(chapter: 1), quote: "Мастерская", path: "Работа/Идеи")
        library.store(current, in: book.id)

        func respond(_ index: Int, success: Bool) async throws {
            for _ in 0..<50 where calls.count <= index { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(calls.count, index + 1)
            let url = try XCTUnwrap(calls.last)
            let fields = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let callback = try XCTUnwrap(fields.first { $0.name == (success ? "x-success" : "x-cancel") }?.value)
            library.handle(try XCTUnwrap(URL(string: callback + (success ? "?result=OK" : ""))))
        }
        try await respond(0, success: true)
        XCTAssertEqual(library.unsent.map(\.1.id), [old.id])
        library.store(current, in: book.id)
        XCTAssertEqual(calls.count, 1)
        library.retry()
        try await respond(1, success: false)
        XCTAssertEqual(library.unsent.count, 1)
        library.retry()
        try await respond(2, success: true)
        XCTAssertTrue(library.unsent.isEmpty)
        let reload = Library(files: files)
        await reload.bootstrap()
        XCTAssertTrue(reload.unsent.isEmpty)
        XCTAssertNil(reload.data.pending)
    }

    @MainActor func testColdStartProgressAndAnchor() async throws {
        let b = try sample()
        try files.save(Catalog(books: [b]))
        let lib = Library(files: files)
        await lib.bootstrap()
        let mark = Mark(location: Location(chapter: 1, offset: 0), quote: "Мастерская", note: "Идея")
        lib.store(mark, in: b.id)
        lib.toggleBookmark(b.id, mark.location)
        lib.style.size = 29
        lib.progress(b.id, Location(chapter: 2, offset: 10), finished: false)
        lib.save()
        let next = Library(files: files)
        next.handle(mark.link(in: b))
        await next.bootstrap()
        XCTAssertEqual(next.book(b.id)?.position, Location(chapter: 2, offset: 10))
        XCTAssertEqual(next.book(b.id)?.bookmarks, [mark.location])
        XCTAssertEqual(next.style.size, 29)
        for _ in 0..<50 where next.reading == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(next.reading?.id, b.id)
        XCTAssertEqual(next.jump?.location, mark.location)
        XCTAssertEqual(next.jump?.length, mark.range.length)
        XCTAssertEqual(next.unsent.count, 1)
    }
}
