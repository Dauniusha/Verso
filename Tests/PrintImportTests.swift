import XCTest
import PDFKit
@testable import Verso

final class PrintImportTests: XCTestCase {
    let files = LibraryFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: files.root) }

    func testTitleAndPrintedContents() throws {
        var flow = PrintBook()
        func add(_ text: String, _ face: Face = Face()) { flow.blocks.append(PrintBlock(runs: [(text, face)])) }
        add("Ирина Белая", Face(bold: true))
        add("ОСТРОВ НА СЕВЕРЕ", Face(bold: true, scale: 1.55))
        add("СОДЕРЖАНИЕ")
        add("Введение………5")
        add("1. ДОРОГА…………6")
        add("2. МОСТ........12")
        add("Введение")
        add("Книга поможет лучше понять природу острова.")
        add("ГЛАВА 1")
        add("ДОРОГА")
        add("Глава была короткой и заканчивалась на полуслове.")
        add("«Достаточно длинная цитата с самостоятельным оформлением» (с. 72).")
        add("ГЛАВА 2")
        add("МОСТ")
        add("C")
        add("Dm")
        add("ПРИЛОЖЕНИЕ 1")
        add("КАРТА")
        let book = try flow.compose(title: "scan01")
        XCTAssertEqual(book.title, "Остров на севере")
        XCTAssertEqual(book.author, "Ирина Белая")
        XCTAssertEqual(
            book.chapters.map(\.title),
            ["Титульный лист", "Содержание", "Введение", "Глава 1. Дорога", "Глава 2. Мост", "Приложение 1. Карта"])
        let contents = book.chapters[1]
        XCTAssertEqual(contents.spans.compactMap(\.face.destination), [2, 3, 4])
        XCTAssertFalse(contents.text.contains("………"))
        let quote = try XCTUnwrap(book.chapters[3].spans.first { $0.face.block == .quotation })
        for paper in [Paper.sand, .grey] {
            var setting = Typesetting.preset(paper)
            setting.font = .charter
            let system = Typesetter(style: setting, size: CGSize(width: 344, height: 610), directory: files.root)
            let value = system.compose(book.chapters[3], marks: [])
            let body = try XCTUnwrap(value.attribute(.font, at: quote.offset, effectiveRange: nil) as? UIFont)
            let title = try XCTUnwrap(value.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(title.fontDescriptor.symbolicTraits.contains(.traitBold))
            XCTAssertGreaterThan(title.pointSize, body.pointSize)
            XCTAssertEqual(body.familyName, "Charter")
            let style = try XCTUnwrap(
                value.attribute(.paragraphStyle, at: quote.offset, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertGreaterThan(style.headIndent, 0)
            XCTAssertEqual(
                value.attribute(.foregroundColor, at: quote.offset, effectiveRange: nil) as? UIColor, setting.foreground
            )
            let index = system.compose(contents, marks: [])
            XCTAssertEqual(index.attribute(.bookChapter, at: index.length - 1, effectiveRange: nil) as? Int, 4)
        }
    }

    func testWrappedPDFAndListKeepReadingOrder() throws {
        let url = files.root.appending(path: "questions.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 440, height: 540))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            let font = UIFont(name: "Georgia", size: 16)!
            func draw(_ s: String, _ x: CGFloat, _ y: CGFloat) {
                (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font])
            }
            draw("Read the entire para-", 32, 42)
            draw("graph across lines.", 32, 66)
            draw("1.", 32, 130)
            draw("2.", 32, 154)
            draw("Where did we go?", 64, 130)
            draw("Where did we stop?", 64, 154)
        }
        let book = try files.importBook(url, known: [])
        let sections = try files.read(book.id)
        let body = sections.map(\.text).joined(separator: "\n")
        XCTAssertTrue(body.contains("Read the entire paragraph across lines."), body)
        XCTAssertTrue(body.contains("1. Where did we go?\n2. Where did we stop?"), body)
        XCTAssertEqual(sections.flatMap(\.spans).filter { $0.face.block == .list }.count, 2)
    }

    private func samplePicture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 220, height: 270), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 220, height: 135))
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 135, width: 220, height: 135))
        }
    }

    func testPDFKeepsImageBetweenParagraphsAcrossThemes() throws {
        let source = files.root.appending(path: "illustrated.pdf")
        let picture = samplePicture()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 460, height: 620))
        try renderer.writePDF(to: source) { context in
            context.beginPage()
            let face = UIFont.systemFont(ofSize: 16)
            ("Before the illustration" as NSString).draw(at: CGPoint(x: 38, y: 36), withAttributes: [.font: face])
            picture.draw(in: CGRect(x: 120, y: 130, width: 220, height: 270))
            ("After the illustration" as NSString).draw(at: CGPoint(x: 38, y: 468), withAttributes: [.font: face])
        }
        let book = try files.importBook(source, known: [])
        let chapter = try XCTUnwrap(files.read(book.id).first)
        XCTAssertEqual(chapter.text, "Before the illustration\n\u{fffc}\nAfter the illustration")
        XCTAssertNotNil(UIImage(contentsOfFile: files.cover(book.id).path))
        let span = try XCTUnwrap(chapter.spans.first { $0.face.image != nil })
        for paper in [Paper.sand, .black] {
            let size = CGSize(width: 315, height: 560)
            let engine = Typesetter(style: .preset(paper), size: size, directory: files.folder(book.id))
            let value = engine.compose(chapter, marks: [])
            let attachment = try XCTUnwrap(
                value.attribute(.attachment, at: span.offset, effectiveRange: nil) as? NSTextAttachment)
            XCTAssertNotNil(attachment.image)
            XCTAssertLessThanOrEqual(attachment.bounds.width, size.width)
            XCTAssertLessThanOrEqual(attachment.bounds.height, size.height * 0.72)
            XCTAssertEqual(attachment.bounds.width / attachment.bounds.height, 220.0 / 270, accuracy: 0.01)
        }
    }

    func testPICFUsesOnlyReferencedRecordAndSkipsBrokenObjects() throws {
        let bytes = try XCTUnwrap(samplePicture().pngData())
        var data = Data(repeating: 0, count: 68)
        data[4] = 68
        data.append(bytes)
        let size = UInt32(data.count).littleEndian
        data.replaceSubrange(0..<4, with: withUnsafeBytes(of: size) { Data($0) })
        let pictures = WordPictures(data: data, directory: files.root)
        let item = try XCTUnwrap(pictures.read(0, atStart: true))
        let name = try XCTUnwrap(item.1.image)
        XCTAssertEqual(item.0, "\u{fffc}")
        XCTAssertEqual(try pictures.read(0, atStart: false)?.1.image, name)
        XCTAssertEqual(try Data(contentsOf: files.root.appending(path: name)), bytes)
        XCTAssertEqual(pictures.cover, bytes)
        XCTAssertNil(try pictures.read(data.count + 1, atStart: false))
        let truncated = WordPictures(data: Data(data.dropLast()), directory: files.root)
        XCTAssertNil(try truncated.read(0, atStart: true))
    }
}
