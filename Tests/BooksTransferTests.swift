import XCTest
import PDFKit
@testable import Verso

extension VersoTests {
    func testAppleAutomaticBookSuggestion() throws {
        let b = try sample()
        let second = try files.importBook(
            XCTUnwrap(Bundle.main.url(forResource: "Orchard", withExtension: "epub")), known: [])
        let library = [b, second]
        XCTAssertEqual(
            BooksTransfer.suggestedBook("«Человек за верстаком был похож на отца»", books: library, files: files)?.id,
            b.id)
        XCTAssertEqual(
            BooksTransfer.suggestedBook(
                "«Моя цитата»\n\nОтрывок из\nГранатовый сад\nАвтор", books: library, files: files)?.id, second.id)
        XCTAssertNil(
            BooksTransfer.suggestedBook(
                "«Моя цитата»\n\nОтрывок из\nГранатовый сад\nАвтор", books: [second, second], files: files))
        XCTAssertNil(BooksTransfer.suggestedBook("Слишком мало", books: library, files: files))
    }

    @MainActor func testAppleNotesRemainLocalAndUnique() async throws {
        let book = try sample()
        try files.save(Catalog(books: [book]))
        let library = Library(files: files) { _ in
            XCTFail("Should not send imported annotations"); return false
        }
        await library.bootstrap()
        library.configure(SyncOptions(service: .notes))
        let phrase = "Человек за верстаком был похож на отца"
        let clips = BooksTransfer.parse(
            "«\(phrase)»\nКомментарий: Встреча\n\n“Ненайденная цитата”\nNote: My note\n\nОтрывок из\nСеверный маяк")
        XCTAssertEqual(clips.count, 2)
        let update = BooksTransfer.Update(phrase: "«\(phrase)»\n\nОтрывок из\nНазвание", finished: true, clips: clips)
        let report = try await library.transfer(update, into: book.id)
        XCTAssertEqual(report.placed, 1)
        XCTAssertEqual(report.unplaced, 1)
        let current = try XCTUnwrap(library.book(book.id))
        XCTAssertEqual(current.position.chapter, 1)
        var mark = try XCTUnwrap(current.marks.first)
        XCTAssertEqual(mark.location, current.position)
        XCTAssertEqual(mark.note, "Встреча")
        XCTAssertEqual(mark.quote, phrase)
        XCTAssertEqual(current.unplaced?.first?.note, "My note")
        XCTAssertTrue(current.finished)
        XCTAssertEqual(Anchor(mark.link(in: current))?.location, mark.location)
        mark.color = .lilac
        mark.note = "Свой текст"
        library.store(mark, in: book.id)
        library.retry()
        XCTAssertTrue(library.unsent.isEmpty)
        let repeatReport = try await library.transfer(update, into: book.id)
        XCTAssertEqual(repeatReport.placed, 0)
        XCTAssertEqual(repeatReport.unplaced, 0)
        let reopened = Library(files: files)
        await reopened.bootstrap()
        XCTAssertEqual(reopened.book(book.id)?.marks.first?.note, "Свой текст")
        XCTAssertEqual(reopened.book(book.id)?.unplaced?.count, 1)
        XCTAssertTrue(reopened.unsent.isEmpty)
        XCTAssertNil(reopened.data.pending)
    }

    func testAppleQuoteSpansAndAmbiguity() throws {
        let chapters = [Chapter(title: "A", text: "Слово 👩‍👩‍👦 тут"), Chapter(title: "B", text: "было слово")]
        let index = BooksTransfer.TextIndex(chapters)
        XCTAssertNil(index.match("слово"))
        let match = try XCTUnwrap(index.match("👩‍👩‍👦 тут было"))
        XCTAssertEqual(match.location, Location(chapter: 0, offset: 6))
        XCTAssertEqual(match.upperBound, Location(chapter: 1, offset: 4))
        XCTAssertEqual(match.quote, "👩‍👩‍👦 тут\n\nбыло")
        let book = Book(
            id: "x", title: "A", author: "", format: "EPUB", chapterTitles: ["A", "B"],
            lengths: chapters.map { $0.text.utf16.count }, imported: Date())
        XCTAssertThrowsError(
            try BooksTransfer.apply(.init(phrase: "Слово", finished: true), to: book, chapters: chapters))
        let position = BooksTransfer.position(0.35, book: book, chapters: chapters)
        XCTAssertEqual(position.offset, 6)
    }

    @MainActor func testAppleMapsListAndProtectsLaterProgress() async throws {
        var b = try sample()
        b.position = b.location(at: 0.73)
        try files.save(Catalog(books: [b]))
        let library = Library(files: files)
        await library.bootstrap()
        func line(_ value: String, _ y: CGFloat) -> BooksScan.Line {
            .init(text: value, box: CGRect(x: 0.2, y: y, width: 0.35, height: 0.018))
        }
        let rows = [line("Северный маяк", 0.17), line("Редакция", 0.19), line("EPUB · 37 %", 0.21)]
        let result = try XCTUnwrap(BooksScan.matches(rows, books: [b]).first)
        XCTAssertFalse(result.selected)
        XCTAssertTrue(BooksScan.matches(rows, books: [b, b]).isEmpty)
        let finish = try XCTUnwrap(BooksScan.matches([rows[0], line("Прочитано", 0.21)], books: [b]).first)
        XCTAssertTrue(BooksScan.unique([result, finish]).isEmpty)
        XCTAssertEqual(BooksScan.unique([result, result]).count, 1)
        try await library.applyScans([result])
        let updated = try XCTUnwrap(library.book(b.id))
        XCTAssertEqual(updated.progress, 0.37, accuracy: 0.002)
        try await library.applyScans([.init(book: updated, status: .finished)])
        let restored = Library(files: files)
        await restored.bootstrap()
        XCTAssertTrue(restored.books[0].finished)
        XCTAssertEqual(restored.books[0].position, updated.position)
        XCTAssertNil(BooksScan.status("Не прочитано"))
        XCTAssertNil(BooksScan.status("101%"))
    }

    func testAppleVisionRussianList() throws {
        let second = try files.importBook(
            XCTUnwrap(Bundle.main.url(forResource: "Orchard", withExtension: "epub")), known: [])
        let books = try [sample(), second]
        let image = UIGraphicsImageRenderer(size: CGSize(width: 393, height: 852)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 393, height: 852))
            for (i, b) in books.enumerated() {
                let y = CGFloat(180 + i * 120)
                UIColor.darkGray.setFill()
                ctx.fill(CGRect(x: 20, y: y - 12, width: 65, height: 96))
                (b.title as NSString).draw(
                    at: CGPoint(x: 100, y: y),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: UIColor.black])
                ("Редакция" as NSString).draw(
                    at: CGPoint(x: 100, y: y + 23),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.darkGray])
                ((i == 0 ? "37%" : "Прочитано") as NSString).draw(
                    at: CGPoint(x: 100, y: y + 43),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.darkGray])
            }
        }
        let lines = try BooksScan.recognize(XCTUnwrap(image.pngData()))
        let results = BooksScan.matches(lines, books: books)
        XCTAssertEqual(results.map(\.status), [.percent(37), .finished], "\(lines)")
    }

    func testEmbeddedPDFNotes() throws {
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 450, height: 600)).pdfData { context in
            context.beginPage()
            ("A sentence from the first page." as NSString).draw(
                at: CGPoint(x: 15, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        }
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let page = try XCTUnwrap(document.page(at: 0))
        let bounds = try XCTUnwrap(document.findString("the first page", withOptions: []).first).bounds(for: page)
        let highlight = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        highlight.contents = "Comment"
        page.addAnnotation(highlight)
        let sticky = PDFAnnotation(
            bounds: CGRect(x: 15, y: 300, width: 20, height: 30), forType: .text, withProperties: nil)
        sticky.contents = "Reminder"
        page.addAnnotation(sticky)
        let dest = files.root.appending(path: "with-notes.pdf")
        XCTAssertTrue(document.write(to: dest))
        let book = try files.importBook(dest, known: [])
        XCTAssertEqual(book.marks.first?.note, "Comment")
        XCTAssertEqual(book.marks.first?.localOnly, true)
        XCTAssertEqual(book.unplaced?.first?.note, "Reminder")
    }

    @MainActor func testApplePackageEndToEnd() async throws {
        let src = try XCTUnwrap(Bundle.main.url(forResource: "Beacon", withExtension: "epub"))
        let item = BooksPackage.Item(
            asset: "sample", title: "Title", format: "epub", bytes: try Data(contentsOf: src).count, progress: 0.45,
            finished: true, opened: Date(timeIntervalSince1970: 1_000_000_000),
            clips: [.init(id: "a", quote: "Человек за верстаком", note: "Comment")])
        let file = files.root.appending(path: "One.versobooks")
        try BooksPackage(books: [item]).write(to: file, sources: [src])
        try files.save(Catalog())
        let library = Library(files: files)
        await library.bootstrap()
        library.handle(file)
        for _ in 0..<200 where library.importing != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(library.problem)
        XCTAssertNotNil(library.transferReport)
        let book = try XCTUnwrap(library.books.first)
        XCTAssertTrue(book.finished)
        XCTAssertEqual(book.position, book.location(at: 0.45))
        XCTAssertEqual(book.marks.first?.note, "Comment")
        XCTAssertTrue(library.unsent.isEmpty)
        XCTAssertTrue(library.setFinished(book.id, false))
        library.progress(book.id, book.location(at: 0.60), finished: false)
        library.handle(file)
        for _ in 0..<200 where library.importing != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(library.books.count, 1)
        XCTAssertEqual(library.books.first?.marks.count, 1)
        XCTAssertFalse(library.books[0].finished)
        XCTAssertEqual(library.books[0].position, book.location(at: 0.60))
        try Data(contentsOf: file).dropLast().write(to: file)
        XCTAssertThrowsError(try BooksTransfer.read(file, files: files, current: []) { _, _ in })
        let malicious = BooksPackage.Item(asset: "test", title: "x", format: "../pdf", bytes: item.bytes)
        XCTAssertThrowsError(
            try BooksPackage(books: [malicious]).write(to: files.root.appending(path: "bad.versobooks"), sources: [src])
        )
    }
}
