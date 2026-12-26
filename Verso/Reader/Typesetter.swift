import UIKit

extension NSAttributedString.Key {
    static let bookChapter = NSAttributedString.Key("Polya.Chapter")
}

extension Typeface {
    func resolve(_ face: Face, size: CGFloat, heavy: Bool) -> UIFont {
        let name: String
        switch self {
        case .georgia: name = "Georgia"
        case .charter: name = "Charter-Roman"
        case .palatino: name = "Palatino-Roman"
        case .sans: name = ""
        case .avenir: name = "AvenirNext-Regular"
        case .times: name = "TimesNewRomanPSMT"
        case .mono: name = "Menlo-Regular"
        case .original:
            let family = face.family ?? "Georgia"
            let lower = family.lowercased()
            if lower.contains("mono") || lower.contains("courier") {
                name = "Menlo-Regular"
            } else if lower.contains("sans") || lower.hasPrefix(".sf") || lower.contains("calibri")
                || lower.contains("aptos")
            {
                name = ""
            } else if lower.contains("times") {
                name = "TimesNewRomanPSMT"
            } else if lower.contains("palatino") || lower.contains("book antiqua") {
                name = "Palatino-Roman"
            } else {
                name = family
            }
        }
        let point = max(10, min(80, size * face.scale))
        let base =
            name.isEmpty
            ? UIFont.systemFont(ofSize: point)
            : (UIFont(name: name, size: point) ?? UIFont(name: "Georgia", size: point)
                ?? UIFont.systemFont(ofSize: point))
        var traits = base.fontDescriptor.symbolicTraits
        if face.bold || heavy { traits.insert(.traitBold) }
        if face.italic { traits.insert(.traitItalic) }
        if let styled = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: styled, size: point)
        }
        return base
    }
}

struct Typesetter {
    let style: Typesetting
    let size: CGSize
    let directory: URL

    func compose(_ chapter: Chapter, marks: [Mark], chapterIndex: Int = 0) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = style.spacing
        paragraph.paragraphSpacing = style.paragraph
        paragraph.alignment = style.justified ? .justified : .natural
        paragraph.hyphenationFactor = style.hyphens ? 1 : 0
        let text = NSMutableAttributedString(
            string: chapter.text,
            attributes: [
                .font: style.font.resolve(Face(), size: style.size, heavy: style.heavy),
                .foregroundColor: style.foreground, .paragraphStyle: paragraph, .kern: style.tracking,
            ])
        text.beginEditing()
        if let spacing = style.wordSpacing, spacing != 0 {
            for (offset, unit) in chapter.text.utf16.enumerated() where unit == 32 || unit == 160 {
                text.addAttribute(.kern, value: style.tracking + spacing, range: NSRange(location: offset, length: 1))
            }
        }
        var cache: [Face: UIFont] = [:]
        for span in chapter.spans where NSMaxRange(span.range) <= text.length {
            let face = span.face
            if let destination = face.destination {
                text.addAttribute(.bookChapter, value: destination, range: span.range)
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
                text.addAttribute(.underlineColor, value: style.foreground.withAlphaComponent(0.35), range: span.range)
                continue
            }
            if face.heading > 0 || face.block != nil {
                let block =
                    face.heading > 0 ? NSMutableParagraphStyle() : paragraph.mutableCopy() as! NSMutableParagraphStyle
                if face.heading > 0 {
                    block.paragraphSpacingBefore = 12
                    block.paragraphSpacing = max(16, style.paragraph)
                    block.hyphenationFactor = 0
                }
                switch face.block {
                case .centered, .caption:
                    block.alignment = .center
                    block.hyphenationFactor = 0
                case .quotation:
                    let inset = min(size.width * 0.075, style.size)
                    block.firstLineHeadIndent = inset
                    block.headIndent = inset
                    block.tailIndent = -inset
                    block.paragraphSpacingBefore = 6
                    block.paragraphSpacing = max(8, style.paragraph)
                case .right: block.alignment = .right
                case .list: block.headIndent = min(size.width * 0.1, style.size * 1.35)
                case nil: break
                }
                if face.image != nil { block.lineHeightMultiple = 1 }
                text.addAttribute(.paragraphStyle, value: block, range: span.range)
            }
            if let key = face.image {
                if let data = try? Data(contentsOf: directory.appending(path: key), options: .mappedIfSafe),
                    let image = LibraryFiles.thumbnail(data, pixels: 1250)
                {
                    let attachment = NSTextAttachment()
                    attachment.accessibilityLabel = "Иллюстрация"
                    let ratio = min((size.width - 4) / image.size.width, size.height * 0.72 / image.size.height, 1)
                    attachment.image = image
                    attachment.bounds = CGRect(
                        x: 0, y: 0, width: image.size.width * ratio, height: image.size.height * ratio)
                    text.addAttribute(.attachment, value: attachment, range: span.range)
                }
                continue
            }
            if cache[face] == nil { cache[face] = style.font.resolve(face, size: style.size, heavy: style.heavy) }
            if let font = cache[face] { text.addAttribute(.font, value: font, range: span.range) }
            if face.underline {
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
            }
            if let link = face.href { text.addAttribute(.link, value: link, range: span.range) }
        }
        for mark in marks {
            guard let range = mark.range(in: chapterIndex, length: text.length) else { continue }
            text.addAttribute(
                .backgroundColor, value: mark.color.ui.withAlphaComponent(style.dark ? 0.36 : 0.55),
                range: range)
            if !mark.note.isEmpty {
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                text.addAttribute(.underlineColor, value: mark.color.ui, range: range)
            }
        }
        text.endEditing()
        return text
    }
}

struct PageBreak: Equatable {
    let offset: Int
    let y: CGFloat
    var bottom: CGFloat
    static func pages(_ layout: NSLayoutManager, height: CGFloat) -> [PageBreak] {
        var pages = [PageBreak]()
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) {
            rect, _, _, range, _ in
            if let last = pages.last, rect.maxY - last.y <= height {
                pages[pages.count - 1].bottom = rect.maxY
            } else {
                let offset = layout.characterIndexForGlyph(at: range.location)
                pages.append(PageBreak(offset: offset, y: rect.minY, bottom: rect.maxY))
            }
        }
        return pages
    }
}
