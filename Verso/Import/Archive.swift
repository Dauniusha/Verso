import Foundation
import zlib
import libxml2

extension Data {
    func u8(_ i: Int) -> Int { indices.contains(i) ? Int(self[i]) : 0 }
    func u16(_ i: Int) -> Int { u8(i) | (u8(i + 1) << 8) }
    func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
    func bytes(_ i: Int, _ n: Int) throws -> Data {
        guard i >= 0, n >= 0, i <= count, n <= count - i else { throw ImportError.damaged }
        return subdata(in: i..<(i + n))
    }
}

/// Read only named, bounded ZIP entries. Archive paths are never used as disk paths.
final class BookArchive {
    private let data: Data
    private var entries = [String: Int]()
    private var remaining = 320 * 1024 * 1024

    init(_ data: Data) throws {
        self.data = data
        guard data.count >= 22,
            let end = stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1).first(where: {
                data.u32($0) == 0x06054b50 && $0 + 22 + data.u16($0 + 20) == data.count
            })
        else { throw ImportError.damaged }
        var p = data.u32(end + 16)
        for _ in 0..<data.u16(end + 10) {
            guard data.u32(p) == 0x02014b50 else { throw ImportError.damaged }
            let n = data.u16(p + 28)
            let name = String(decoding: try data.bytes(p + 46, n), as: UTF8.self)
            entries[name] = p
            p += 46 + n + data.u16(p + 30) + data.u16(p + 32)
        }
    }

    func has(_ name: String) -> Bool { entries[name] != nil }

    func read(_ name: String) throws -> Data {
        guard let p = entries[name] else { throw ImportError("В архиве отсутствует \(name).") }
        guard data.u16(p + 8) & 1 == 0 else { throw ImportError.locked }
        let size = data.u32(p + 24), packed = data.u32(p + 20)
        guard size <= min(remaining, 48 * 1024 * 1024) else { throw ImportError.large }
        remaining -= size
        let header = data.u32(p + 42)
        guard data.u32(header) == 0x04034b50 else { throw ImportError.damaged }
        let start = header + 30 + data.u16(header + 26) + data.u16(header + 28)
        guard start + packed <= data.count else { throw ImportError.damaged }
        let output: Data
        switch data.u16(p + 10) {
        case 0:
            guard size == packed else { throw ImportError.damaged }
            output = try data.bytes(start, size)
        case 8:
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw ImportError.damaged
            }
            defer { inflateEnd(&stream) }
            var buffer = Data(count: size + 1)
            let status = data.withUnsafeBytes { source in
                buffer.withUnsafeMutableBytes { destination in
                    stream.next_in = UnsafeMutablePointer(
                        mutating: source.bindMemory(to: UInt8.self).baseAddress! + start)
                    stream.avail_in = uInt(packed)
                    stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress
                    stream.avail_out = uInt(size + 1)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END && stream.total_out == size else { throw ImportError.damaged }
            buffer.removeLast()
            output = buffer
        default: throw ImportError("Неизвестный метод сжатия книги.")
        }
        let check = output.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(size)) }
        guard check == data.u32(p + 16) else { throw ImportError.damaged }
        return output
    }

    func xml(_ name: String, html: Bool = false) throws -> Element {
        try Element.parse(read(name), html: html)
    }

    static func resolve(_ path: String, against file: String) -> String {
        let path = path.components(separatedBy: "#")[0]
        if path.isEmpty { return file }
        var components = path.hasPrefix("/") ? [] : Array(file.split(separator: "/").dropLast())
        for part in (path.removingPercentEncoding ?? path).split(separator: "/") {
            if part == ".." {
                if !components.isEmpty { components.removeLast() }
            } else if part != "." {
                components.append(part)
            }
        }
        return components.joined(separator: "/")
    }
}

/// Local names only. Do not fetch resources, resolve DTDs or expand custom entities.
final class Element {
    var tag = ""
    var attributes: [String: String] = [:]
    var children = [Element]()
    var value = ""
    var text: String { children.isEmpty ? value : children.map(\.text).joined() }
    subscript(_ name: String) -> String { attributes[name.lowercased()] ?? "" }
    func child(_ tag: String) -> Element? { children.first { $0.tag == tag } }
    func all(_ tag: String) -> [Element] {
        if self.tag == tag { return [self] }
        return children.flatMap { $0.all(tag) }
    }

    static func parse(_ data: Data, html: Bool = false) throws -> Element {
        guard !data.isEmpty, data.count < 25_000_000 else { throw ImportError.damaged }
        let options = Int32(
            XML_PARSE_NONET.rawValue | XML_PARSE_NOERROR.rawValue | XML_PARSE_NOWARNING.rawValue
                | XML_PARSE_COMPACT.rawValue)
        let doc = data.withUnsafeBytes { raw -> xmlDocPtr? in
            let bytes = raw.bindMemory(to: CChar.self).baseAddress
            // Prefer XHTML. libxml's HTML parser also handles non-XML named entities.
            if let xml = xmlReadMemory(bytes, Int32(data.count), nil, nil, options) { return xml }
            if html { return htmlReadMemory(bytes, Int32(data.count), nil, "UTF-8", options | 1) }
            return nil
        }
        guard let doc else { throw ImportError.damaged }
        defer { xmlFreeDoc(doc) }
        guard let root = xmlDocGetRootElement(doc) else { throw ImportError.damaged }
        var budget = 550_000
        return try convert(root, depth: 0, budget: &budget)
    }

    private static func convert(_ ptr: xmlNodePtr, depth: Int, budget: inout Int) throws -> Element {
        budget -= 1
        guard depth < 128, budget > 0 else { throw ImportError.large }
        let node = ptr.pointee
        let result = Element()
        guard node.type == XML_ELEMENT_NODE else {
            if let content = node.content { result.value = String(cString: content) }
            return result
        }
        result.tag = String(cString: node.name).lowercased()
        var a = node.properties
        while let attr = a?.pointee {
            if let text = attr.children?.pointee, text.type == XML_TEXT_NODE, let value = text.content {
                result.attributes[String(cString: attr.name).lowercased()] = String(cString: value)
            }
            a = attr.next
        }
        var item = node.children
        while let child = item {
            let type = child.pointee.type
            if type == XML_ELEMENT_NODE || type == XML_TEXT_NODE || type == XML_CDATA_SECTION_NODE {
                result.children.append(try convert(child, depth: depth + 1, budget: &budget))
            }
            item = child.pointee.next
        }
        return result
    }
}
