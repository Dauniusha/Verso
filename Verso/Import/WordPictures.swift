import UIKit
import zlib

/// An inline object in a binary Word file points to a PICF record in the Data
/// stream. Read only that record, not all pictures in storage order (fast saves
/// can leave unused images behind). Never launch embedded OLE objects.
final class WordPictures {
    let data: Data
    let directory: URL?
    var cover: Data?
    private var cache = [Int: (String, Face)]()
    private var remaining = 120 * 1024 * 1024

    init(data: Data, directory: URL?) {
        self.data = data
        self.directory = directory
    }

    func read(_ p: Int, atStart: Bool) throws -> (String, Face)? {
        if let item = cache[p] { return item }
        let length = data.u32(p), header = data.u16(p + 4)
        guard header >= 46, length > header, length <= 32 * 1024 * 1024, p + length <= data.count else { return nil }
        let range = p + header..<p + length
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let jpeg = Data([255, 216, 255])
        let signature = [png, jpeg].compactMap { data.range(of: $0, in: range)?.lowerBound }.min()
        if let from = signature, let directory {
            let bytes = data.subdata(in: from..<range.upperBound)
            guard bytes.count <= remaining else { throw ImportError.large }
            if let img = LibraryFiles.thumbnail(bytes, pixels: 1800) {
                if atStart && cover == nil && img.size.height >= img.size.width && img.size.height >= 200 {
                    cover = bytes
                }
                let key = UUID().uuidString
                try bytes.write(to: directory.appending(path: key))
                remaining -= bytes.count
                let item = ("\u{fffc}", Face(image: key, block: .centered))
                cache[p] = item
                return item
            }
        }
        if let text = fraction(in: range) {
            let item = (text, Face(italic: true))
            cache[p] = item
            return item
        }
        return nil
    }

    /// Simple stacked chord symbols in old Equation Editor files are two
    /// WMF text records. Keep them searchable even when iOS cannot draw WMF.
    private func fraction(in range: Range<Int>) -> String? {
        guard range.count < 65536,
            let tag = data.range(of: Data([0x1b, 0xf0]), in: range)?.lowerBound
        else { return nil }
        let header = tag + 6 + 16
        let size = data.u32(header), compressed = data.u32(header + 28)
        let start = header + 34
        guard (18...65536).contains(size), compressed > 0, start + compressed <= range.upperBound,
            data.u8(header + 32) == 0
        else { return nil }
        var records = Data(count: size), count = uLong(size)
        let status = records.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { bytes in
                uncompress(
                    out.bindMemory(to: UInt8.self).baseAddress, &count,
                    bytes.bindMemory(to: UInt8.self).baseAddress! + start, uLong(compressed))
            }
        }
        guard status == Z_OK, count == size, records.u16(2) == 9 else { return nil }
        var parts = [(y: Int, x: Int, text: String)]()
        var i = 18
        while i + 6 <= size {
            let n = 2 * records.u32(i)
            guard n >= 6, i + n <= size else { return nil }
            if records.u16(i + 4) == 0x0a32 {
                let length = records.u16(i + 10)
                guard length > 0, 14 + length <= n, records.u16(i + 12) == 0,
                    let s = String(data: records.subdata(in: i + 14..<i + 14 + length), encoding: .windowsCP1251),
                    s.allSatisfy({ $0.isLetter || $0.isNumber })
                else { return nil }
                parts.append((records.u16(i + 6), records.u16(i + 8), s))
            }
            i += n
        }
        guard parts.count == 2, abs(parts[0].y - parts[1].y) > abs(parts[0].x - parts[1].x) else { return nil }
        return parts.sorted { $0.y < $1.y }.map(\.text).joined(separator: "⁄")
    }
}
