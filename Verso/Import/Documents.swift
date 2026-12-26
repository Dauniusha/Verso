import UIKit
import PDFKit
import Vision

enum Documents {
    static func docx(_ data: Data, title: String, directory: URL) throws -> Manuscript {
        let zip = try BookArchive(data)
        let main = "word/document.xml"
        let doc = try zip.xml(main)
        let meta = try? zip.xml("docProps/core.xml")
        let name = meta?.all("title").first?.text.trimmed ?? ""
        let writer = Composer(title)
        let styles = try? zip.xml("word/styles.xml")
        var named: [String: Element] = [:]
        for style in styles?.all("style") ?? [] { named[style["styleId"]] = style }
        var media = [String: String]()
        let rels = try? zip.xml("word/_rels/document.xml.rels")
        for r in rels?.all("relationship") ?? [] where r["targetMode"] != "External" {
            media[r["id"]] = BookArchive.resolve(r["target"], against: main)
        }
        let base = max(8, Double(styles?.all("rprdefault").first?.all("sz").first?["val"] ?? "") ?? 24)
        func apply(_ props: Element?, to face: inout Face) {
            guard let props else { return }
            if let b = props.child("b") { face.bold = !["0", "false"].contains(b["val"]) }
            if let i = props.child("i") { face.italic = !["0", "false"].contains(i["val"]) }
            if let u = props.child("u") { face.underline = !["0", "none"].contains(u["val"]) }
            if let size = Double(props.child("sz")?["val"] ?? "") { face.scale = min(3, max(0.55, size / base)) }
            if let f = props.child("rfonts") {
                let font = f["ascii"].isEmpty ? f["hAnsi"] : f["ascii"]
                if !font.isEmpty { face.family = font }
            }
        }
        var images = [String: String]()
        for p in doc.all("p") {
            try Task.checkCancellation()
            writer.paragraph()
            let props = p.child("ppr")
            let key = props?.child("pstyle")?["val"] ?? ""
            let style = named[key]
            let stylename = style?.child("name")?["val"] ?? key
            let title = p.all("t").map(\.text).joined().trimmed
            let outline = props?.child("outlinelvl") ?? style?.child("ppr")?.child("outlinelvl")
            let heading = stylename.lowercased().hasPrefix("heading") || stylename.lowercased().hasPrefix("заголовок")
            var face = Face()
            apply(named["Normal"]?.child("rpr"), to: &face)
            apply(style?.child("rpr"), to: &face)
            if let lvl = Int(outline?["val"] ?? ""), (0...8).contains(lvl) {
                face.heading = lvl + 1
            } else if heading {
                face.heading = Int(stylename.suffix(1)) ?? 1
            } else if title.looksLikeHeading || title.isRomanNumeral {
                face.heading = 1
            }
            if face.heading > 0 && !title.isEmpty {
                if face.heading <= 2 { writer.split(title) }
                face.bold = true
                face.scale = max(face.scale, face.heading == 1 ? 1.55 : 1.2)
            }
            if props?.child("numpr") != nil { try writer.write("• ") }
            for run in p.all("r") {
                let attributes = run.child("rpr")
                if attributes?.child("vanish") != nil { continue }
                var span = face
                apply(named[attributes?.child("rstyle")?["val"] ?? ""]?.child("rpr"), to: &span)
                apply(attributes, to: &span)
                for child in run.children {
                    switch child.tag {
                    case "t": try writer.write(child.text, span)
                    case "tab": try writer.write(" ")
                    case "br", "cr": writer.paragraph()
                    case "drawing":
                        for image in child.all("blip") {
                            guard let path = media[image["embed"]] else { continue }
                            if images[path] == nil, let bytes = try? zip.read(path) {
                                let key = UUID().uuidString
                                try bytes.write(to: directory.appendingPathComponent(key))
                                images[path] = key
                            }
                            if let key = images[path] { try writer.write("\u{fffc}", Face(image: key)) }
                        }
                    default: break
                    }
                }
            }
        }
        return Manuscript(
            title: name.isEmpty ? title : name, author: meta?.all("creator").first?.text.trimmed ?? "",
            chapters: try writer.finish())
    }

    static func plain(_ data: Data, title: String) throws -> Manuscript {
        let rtf = data.starts(with: "{\\rtf".utf8)
        let value: NSAttributedString
        if rtf {
            value = try NSAttributedString(
                data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        } else {
            let utf16 = data.starts(with: [255, 254]) || data.starts(with: [254, 255])
            guard !data.prefix(1000).contains(0) || utf16,
                let string = String(data: data, encoding: utf16 ? .utf16 : .utf8)
                    ?? String(data: data, encoding: .windowsCP1251)
            else { throw ImportError.damaged }
            value = NSAttributedString(string: string)
        }
        let composer = Composer(title)
        try blocks(value, into: composer, base: commonSize([value]))
        return Manuscript(title: title, chapters: try composer.finish())
    }

    static func pdf(_ url: URL, title: String, directory: URL, onPage: (Int, Int) -> Void) throws -> Manuscript {
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { throw ImportError.damaged }
        guard !pdf.isLocked, pdf.allowsCopying else { throw ImportError.locked }
        let meta = pdf.documentAttributes
        let name = (meta?[PDFDocumentAttribute.titleAttribute] as? String)?.oneLine ?? ""
        let author = (meta?[PDFDocumentAttribute.authorAttribute] as? String)?.oneLine ?? ""
        var chapters: [Int: String] = [:]
        func visit(_ entry: PDFOutline, depth: Int) {
            guard depth < 10 else { return }
            if let page = (entry.destination ?? (entry.action as? PDFActionGoTo)?.destination)?.page,
                let title = entry.label?.oneLine, !title.isEmpty
            {
                let i = pdf.index(for: page)
                if chapters[i] == nil { chapters[i] = title }
            }
            for idx in 0..<entry.numberOfChildren {
                if let child = entry.child(at: idx) { visit(child, depth: depth + 1) }
            }
        }
        if let root = pdf.outlineRoot { visit(root, depth: 0) }
        let base = commonSize((0..<min(16, pdf.pageCount)).compactMap { pdf.page(at: $0)?.attributedString })
        var flow = PDFText(base: base, directory: directory)
        var usedOCR = false, missed = 0
        for i in 0..<pdf.pageCount {
            try Task.checkCancellation()
            onPage(i + 1, pdf.pageCount)
            try autoreleasepool {
                guard let page = pdf.page(at: i) else { throw ImportError.damaged }
                if let content = page.attributedString, !content.string.trimmed.isEmpty {
                    try flow.add(page, value: content, number: i + 1, outline: chapters[i])
                } else {
                    usedOCR = true
                    if let text = try? recognize(page), !text.trimmed.isEmpty {
                        flow.recognized(text, number: i + 1, outline: chapters[i])
                    } else {
                        missed += 1
                    }
                }
            }
        }
        let cover = pdf.page(at: 0)?.thumbnail(of: CGSize(width: 420, height: 610), for: .cropBox).jpegData(
            compressionQuality: 0.8)
        var info = "PDF адаптирован для чтения. Сложные схемы, таблицы и колонки можно сверить с оригиналом."
        if usedOCR { info += " Использовано распознавание текста, возможны ошибки." }
        if missed > 0 { info += " Страниц без распознанного текста — \(missed)." }
        let generic = name.isEmpty || name.lowercased().hasPrefix("microsoft word -")
        var result = try flow.book.compose(title: generic ? title : name, author: generic ? "" : author)
        result.cover = cover
        result.notice = info
        return result
    }

    private static func recognize(_ page: PDFPage) throws -> String {
        guard let image = page.thumbnail(of: CGSize(width: 1560, height: 2100), for: .cropBox).cgImage else {
            throw ImportError.noText
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let languages = try request.supportedRecognitionLanguages()
        let selected = ["ru-RU", "en-US"].filter { languages.contains($0) }
        if !selected.isEmpty { request.recognitionLanguages = selected }
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func commonSize(_ values: [NSAttributedString]) -> CGFloat {
        var histogram: [CGFloat: Int] = [:]
        for value in values {
            value.enumerateAttribute(.font, in: NSRange(location: 0, length: value.length)) { attr, range, _ in
                if let font = attr as? UIFont, font.pointSize > 1 {
                    histogram[font.pointSize.rounded(), default: 0] += range.length
                }
            }
        }
        return histogram.max(by: { $0.value < $1.value })?.key ?? 12
    }

    private static func blocks(_ value: NSAttributedString, into writer: Composer, base: CGFloat) throws {
        let text = value.string as NSString
        var i = 0
        writer.paragraph()
        while i < text.length {
            var end = 0, contents = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contents, for: NSRange(location: i, length: 0))
            guard end > i else { break }
            let range = NSRange(location: i, length: contents - i)
            i = end
            let line = text.substring(with: range).trimmed
            guard !line.isEmpty else { writer.paragraph(); continue }
            let font = value.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
            let scale = (font?.pointSize ?? base) / base
            let isHeader = line.looksLikeHeading || line.isRomanNumeral || (line.count < 90 && scale > 1.36)
            if isHeader {
                let face = Face(
                    italic: font?.fontDescriptor.symbolicTraits.contains(.traitItalic) == true,
                    scale: min(2.4, scale), family: font?.familyName)
                try writer.heading(line, newChapter: true, source: face)
                continue
            }
            var parts: [(String, Face)] = []
            value.enumerateAttributes(in: range) { attributes, r, _ in
                let font = attributes[.font] as? UIFont
                let traits = font?.fontDescriptor.symbolicTraits ?? []
                let face = Face(
                    bold: traits.contains(.traitBold), italic: traits.contains(.traitItalic),
                    underline: (attributes[.underlineStyle] as? Int ?? 0) > 0,
                    scale: min(2.4, max(0.65, (font?.pointSize ?? base) / base)), family: font?.familyName)
                parts.append((text.substring(with: r), face))
            }
            for (s, face) in parts { try writer.write(s, face) }
            writer.paragraph()
        }
    }
}
