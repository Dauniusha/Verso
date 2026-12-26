import Foundation

struct StyleSheet {
    private var rules = [String: String]()

    mutating func add(_ css: String) {
        guard css.utf8.count < 600_000 else { return }
        let source = css.replacingOccurrences(of: #"(?s)/\*.*?\*/"#, with: "", options: .regularExpression)
        for block in source.split(separator: "}") {
            let pair = block.split(separator: "{", maxSplits: 1)
            guard pair.count == 2, !pair[0].contains("@") else { continue }
            for selector in pair[0].split(separator: ",").prefix(50) {
                let key = String(selector).trimmed
                guard key.count < 120, !key.contains(" "), rules.count < 8000, pair[1].utf8.count < 4096 else {
                    continue
                }
                rules[key] = String(pair[1])
            }
        }
    }

    func apply(_ node: Element, to face: inout Face) -> Bool {
        let classes = node["class"].split(separator: " ").prefix(16)
        let keys = [node.tag] + classes.flatMap { [".\($0)", "\(node.tag).\($0)"] } + ["#" + node["id"]]
        for source in keys.compactMap({ rules[$0] }) + [node["style"]] {
            for pair in source.split(separator: ";") {
                let parts = pair.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let value = String(parts[1]).replacingOccurrences(of: "!important", with: "").trimmed
                let v = value.lowercased()
                switch String(parts[0]).trimmed.lowercased() {
                case "display" where v == "none", "visibility" where v == "hidden": return false
                case "font-weight": face.bold = v.contains("bold") || (Int(v) ?? 0) >= 600
                case "font-style": face.italic = v == "italic" || v == "oblique"
                case "text-decoration" where v.contains("underline"): face.underline = true
                case "font-family":
                    face.family = value.components(separatedBy: ",").first?.trimmed.trimmingCharacters(
                        in: CharacterSet(charactersIn: "\"'"))
                case "font-size":
                    if let n = Double(v.prefix(while: { $0.isNumber || $0 == "." })) {
                        if v.hasSuffix("rem") {
                            face.scale = n
                        } else if v.hasSuffix("em") {
                            face.scale *= n
                        } else if v.hasSuffix("%") {
                            face.scale *= n / 100
                        } else if v.hasSuffix("pt") {
                            face.scale = n / 12
                        } else if v.hasSuffix("px") {
                            face.scale = n / 16
                        }
                        face.scale = min(3, max(0.55, face.scale))
                    }
                default: break
                }
            }
        }
        return true
    }
}

final class EPUBDecoder {
    private let archive: BookArchive
    private let directory: URL
    private let composer: Composer
    private var images: [String: String] = [:]
    private var toc: [String: [String: String]] = [:]
    private var styles = [String: String]()
    private var firstLabel: String?

    init(_ data: Data, title: String, directory: URL) throws {
        archive = try BookArchive(data)
        composer = Composer(title)
        self.directory = directory
    }

    func decode(fallback: String) throws -> Manuscript {
        let container = try archive.xml("META-INF/container.xml")
        guard let opf = container.all("rootfile").first?["full-path"] else { throw ImportError.damaged }
        let pkg = try archive.xml(opf)
        if let encryption = try? archive.xml("META-INF/encryption.xml"),
            encryption.all("encryptionmethod").contains(where: {
                !$0["algorithm"].contains("embedding") && !$0["algorithm"].contains("obfuscation")
            })
        {
            throw ImportError.locked
        }
        let title = pkg.all("title").first?.text.oneLine ?? ""
        var result = Manuscript(
            title: title.isEmpty ? fallback : title,
            author: pkg.all("creator").map { $0.text.oneLine }.joined(separator: ", "))
        let items = pkg.all("item")
        var manifest = [String: String]()
        for item in items { manifest[item["id"]] = BookArchive.resolve(item["href"], against: opf) }
        let legacyCover = pkg.all("meta").first { $0["name"] == "cover" }?["content"]
        if let cover = items.first(where: { $0["properties"].contains("cover-image") || $0["id"] == legacyCover }),
            let file = manifest[cover["id"]]
        {
            result.cover = try? archive.read(file)
        }

        for item in items
        where item["properties"].split(separator: " ").contains("nav") || item["media-type"].contains("ncx") {
            guard let path = manifest[item["id"]], let nav = try? archive.xml(path, html: true) else { continue }
            let navs = nav.all("nav")
            let table = navs.first { $0["type"].contains("toc") || $0["role"] == "doc-toc" } ?? navs.first
            for a in table?.all("a") ?? [] { addTOC(a["href"], title: a.text, in: path) }
            func readPoints(_ parent: Element) {
                for point in parent.children where point.tag == "navpoint" {
                    if let src = point.child("content")?["src"], let name = point.child("navlabel")?.text {
                        addTOC(src, title: name, in: path)
                    }
                    readPoints(point)
                }
            }
            if let map = nav.all("navmap").first { readPoints(map) }
        }

        for ref in pkg.all("itemref") {
            try Task.checkCancellation()
            guard let file = manifest[ref["idref"]] else { throw ImportError.damaged }
            let root = try archive.xml(file, html: true)
            let body = root.all("body").first ?? root
            let heading = (body.all("h1").first ?? body.all("h2").first)?.text.oneLine ?? ""
            let label = toc[file]?[""] ?? (heading.isEmpty ? root.all("title").first?.text.oneLine : heading) ?? ""
            if body.text.trimmed.isEmpty, let img = (body.all("img") + body.all("image")).first {
                if result.cover == nil { result.cover = try? archive.read(imagePath(img, file)) }
                if result.cover != nil
                    && (file.lowercased().contains("cover") || ref["idref"].lowercased().contains("cover"))
                {
                    continue
                }
            }
            composer.split(label.isEmpty ? "Раздел \(composer.chapters.count + 1)" : label)
            var css = StyleSheet()
            for node in root.all("link") where node["rel"].lowercased() == "stylesheet" {
                let name = BookArchive.resolve(node["href"], against: file)
                if styles[name] == nil, let bytes = try? archive.read(name) {
                    styles[name] = String(data: bytes, encoding: .utf8)
                }
                css.add(styles[name] ?? "")
            }
            for node in root.all("style") { css.add(node.text) }
            let hasFragments = toc[file]?.keys.contains(where: { !$0.isEmpty }) ?? false
            firstLabel = toc[file]?[""]
            let headingTag = !body.all("h1").isEmpty ? "h1" : "h2"
            try walk(body, file: file, face: Face(), css: css, boundary: hasFragments ? nil : headingTag)
        }
        result.chapters = try composer.finish()
        return result
    }

    private func addTOC(_ raw: String, title: String, in file: String) {
        guard !raw.isEmpty && !title.oneLine.isEmpty else { return }
        let fragment = raw.components(separatedBy: "#").dropFirst().first ?? ""
        toc[BookArchive.resolve(raw, against: file), default: [:]][fragment.removingPercentEncoding ?? fragment] =
            title.oneLine
    }

    private func imagePath(_ node: Element, _ file: String) -> String {
        BookArchive.resolve(node["src"].isEmpty ? node["href"] : node["src"], against: file)
    }

    private func walk(_ node: Element, file: String, face: Face, css: StyleSheet, boundary: String?) throws {
        let tag = node.tag
        if tag.isEmpty { try composer.write(node.value, face); return }
        if ["head", "style", "script", "iframe", "nav", "object", "audio", "video"].contains(tag)
            || node.attributes["hidden"] != nil || node["aria-hidden"] == "true"
        {
            return
        }
        var style = face
        let block = [
            "p", "div", "address", "section", "li", "tr", "blockquote", "pre", "br", "hr", "figure", "figcaption", "dt",
            "dd",
        ].contains(tag)
        if block { composer.paragraph() }
        let heading = ["h1", "h2", "h3", "h4", "h5", "h6"].contains(tag)
        switch tag {
        case "b", "strong": style.bold = true
        case "i", "em", "cite": style.italic = true
        case "blockquote": style.italic = true; style.block = .quotation
        case "figcaption": style.block = .caption
        case "u": style.underline = true
        case "code", "pre", "tt": style.family = "Menlo"
        case "small", "sup", "sub": style.scale *= 0.8
        case "big": style.scale *= 1.2
        case "a":
            if let url = URL(string: node["href"]), ["http", "https"].contains(url.scheme) {
                style.href = url.absoluteString
            }
        case "td", "th": try composer.write(" ")
        default: break
        }
        if heading {
            style.heading = Int(tag.dropFirst()) ?? 1
            style.scale = style.heading == 1 ? 1.55 : 1.24
            style.bold = true
            composer.paragraph()
        }
        guard css.apply(node, to: &style) else { return }
        if !node["id"].isEmpty, let name = toc[file]?[node["id"]] {
            composer.split(name)
        } else if tag == boundary && !node.text.oneLine.isEmpty {
            composer.split(firstLabel ?? node.text)
            firstLabel = nil
        }
        if tag == "img" || tag == "image" {
            let resource = imagePath(node, file)
            if images[resource] == nil, let bytes = try? archive.read(resource) {
                let key = UUID().uuidString
                try bytes.write(to: directory.appendingPathComponent(key))
                images[resource] = key
            }
            if let key = images[resource] {
                style.image = key
                try composer.write("\u{fffc}", style)
            } else {
                try composer.write(node["alt"], style)
            }
        }
        if tag == "li" { try composer.write("• ") }
        for child in node.children { try walk(child, file: file, face: style, css: css, boundary: boundary) }
        if heading || block { composer.paragraph() }
    }
}
