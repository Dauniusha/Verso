import Foundation

/// MS-CFB, versions 3 and 4. Only streams needed by the Word reader are loaded.
private struct CompoundFile {
    let source: Data
    let size: Int
    var fat = Data()
    var directory = Data()
    var mini = Data()
    var miniFAT = Data()

    init(_ data: Data) throws {
        source = data
        let shift = data.u16(30)
        guard data.starts(with: [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]),
            shift == 9 || shift == 12, data.u16(32) == 6
        else { throw ImportError.damaged }
        size = 1 << shift
        let count = data.u32(44)
        guard count > 0, count <= data.count / size, count * size <= 8_388_608 else { throw ImportError.damaged }
        var difat = try data.bytes(76, 109 * 4)
        var sector = data.u32(68)
        var seen = Set<Int>()
        while difat.count / 4 < count {
            guard seen.insert(sector).inserted else { throw ImportError.damaged }
            let start = (sector + 1) * size
            difat.append(try data.bytes(start, size - 4))
            sector = data.u32(start + size - 4)
        }
        for i in 0..<count {
            fat.append(try data.bytes((difat.u32(i * 4) + 1) * size, size))
        }
        directory = try chain(first: data.u32(48), length: nil)
        guard directory.count >= 128 else { throw ImportError.damaged }
        miniFAT = try chain(first: data.u32(60), length: data.u32(64) * size)
        mini = try chain(first: directory.u32(116), length: directory.u32(120))
    }

    private func chain(first: Int, length: Int?, small: Bool = false) throws -> Data {
        let block = small ? 64 : size
        let data = small ? mini : source
        let table = small ? miniFAT : fat
        var position = first
        var result = Data()
        var seen = Set<Int>()
        while position != 0xfffffffe && result.count < (length ?? Int.max) {
            guard seen.insert(position).inserted, position < table.count / 4 else { throw ImportError.damaged }
            result.append(try data.bytes((position + (small ? 0 : 1)) * block, block))
            position = table.u32(position * 4)
        }
        if let n = length { return try result.bytes(0, n) }
        return result
    }

    func stream(_ name: String) throws -> Data {
        for p in stride(from: 0, to: directory.count, by: 128) where directory.u8(p + 66) == 2 {
            let n = directory.u16(p + 64)
            if n < 2 || n > 64 { continue }
            if String(data: try directory.bytes(p, n - 2), encoding: .utf16LittleEndian) == name {
                let length = directory.u32(p + 120)
                return try chain(first: directory.u32(p + 116), length: length, small: length < 4096)
            }
        }
        throw ImportError.damaged
    }
}

/// MS-DOC 97–2003. The piece table gives text order even after incremental saves.
/// CHPX and PAPX formatting pages are indexed by file offsets, not character offsets.
struct LegacyWord {
    private let word: Data
    private let table: Data
    private let fields: Int
    private let media: Data

    init(_ data: Data) throws {
        let compound = try CompoundFile(data)
        let main = try compound.stream("WordDocument")
        guard main.u16(0) == 0xa5ec, main.u16(2) >= 0xc1 else {
            throw ImportError("Для DOC до Word 97 сохраните копию в DOCX.")
        }
        let flags = main.u16(10)
        guard flags & 0x8100 == 0 else { throw ImportError.locked }
        media = (try? compound.stream("Data")) ?? Data()
        word = main
        table = try compound.stream(flags & 0x200 == 0 ? "0Table" : "1Table")
        let lw = 34 + main.u16(32) * 2
        fields = lw + 2 + main.u16(lw) * 4 + 2
    }

    private func field(_ index: Int) throws -> Data {
        let p = fields + index * 8
        return try table.bytes(word.u32(p), word.u32(p + 4))
    }

    private func fonts() -> [String] {
        guard let data = try? field(15) else { return [] }
        var names = [String](), p = 4
        for _ in 0..<min(data.u16(0), 4096) {
            let size = data.u8(p) + 1
            guard size >= 42, let name = try? data.bytes(p + 40, size - 40) else { break }
            let text = String(data: name, encoding: .utf16LittleEndian) ?? ""
            names.append(text.components(separatedBy: "\u{0}")[0])
            p += size
        }
        return names
    }

    private struct Run {
        let start: Int
        let end: Int
        var face = Face()
        var picture: Int?
    }

    private func runs(paragraph: Bool, fonts: [String]) throws -> [Run] {
        let index = try field(paragraph ? 13 : 12)
        guard index.count >= 4 else { return [] }
        let n = (index.count - 4) / 8
        var result: [Run] = []
        guard n < 40_000 else { throw ImportError.large }
        for i in 0..<n {
            let page = (index.u32((n + 1 + i) * 4) & 0x3fffff) * 512
            let count = word.u8(page + 511)
            guard count > 0, count <= (paragraph ? 29 : 101) else { continue }
            for j in 0..<count {
                let a = word.u32(page + 4 * j), b = word.u32(page + 4 * j + 4)
                let offset = word.u8(page + (count + 1) * 4 + j * (paragraph ? 13 : 1)) * 2
                guard offset > 0, b > a, b <= word.count else { continue }
                var run = Run(start: a, end: b)
                var p = page + offset
                var size = word.u8(p)
                p += 1
                if paragraph {
                    if size == 0 { size = word.u8(p) * 2; p += 1 } else { size = size * 2 - 1 }
                    let style = word.u16(p)
                    if (1...9).contains(style) { run.face.heading = style }
                    p += 2
                    size -= 2
                }
                let end = min(page + 511, p + size)
                while p + 2 < end {
                    let sprm = word.u16(p)
                    p += 2
                    let v = word.u8(p)
                    let length = [1, 1, 2, 4, 2, 2, v + 1, 3][sprm >> 13]
                    guard p + length <= end else { break }
                    switch sprm {
                    case 0x2403, 0x2461:
                        run.face.block = v == 1 ? .centered : (v == 2 ? .right : nil)
                    case 0x6a03: run.picture = word.u32(p)
                    case 0x0835, 0x085c: run.face.bold = v == 1 || v == 129
                    case 0x0836, 0x085d: run.face.italic = v == 1 || v == 129
                    case 0x2a3e: run.face.underline = v != 0
                    case 0x4a43: run.face.scale = min(3, max(0.55, Double(word.u16(p)) / 24))
                    case 0x4a4f, 0x4a51:
                        let index = word.u16(p)
                        if fonts.indices.contains(index) { run.face.family = fonts[index] }
                    default: break
                    }
                    p += length
                }
                if run.face != Face() || run.picture != nil { result.append(run) }
                guard result.count < 400_000 else { throw ImportError.large }
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    private func at(_ offset: Int, in runs: [Run]) -> (Face, Int, Int?) {
        var lo = 0, hi = runs.count
        while lo < hi {
            let m = (lo + hi) / 2
            if runs[m].start <= offset { lo = m + 1 } else { hi = m }
        }
        if lo > 0 && offset < runs[lo - 1].end { return (runs[lo - 1].face, runs[lo - 1].end, runs[lo - 1].picture) }
        return (Face(), lo < runs.count ? runs[lo].start : Int.max, nil)
    }

    func decode(title: String, directory: URL? = nil) throws -> Manuscript {
        let clx = try field(33)
        var cursor = 0
        while clx.u8(cursor) == 1 { cursor += 3 + clx.u16(cursor + 1) }
        guard clx.u8(cursor) == 2 else { throw ImportError.damaged }
        let pieces = try clx.bytes(cursor + 5, clx.u32(cursor + 1))
        guard pieces.count >= 16 else { throw ImportError.damaged }
        let count = (pieces.count - 4) / 12
        let length = word.u32(76)
        guard length <= 20_000_000, count <= 400_000 else { throw ImportError.large }
        let characters = try runs(paragraph: false, fonts: fonts())
        let paragraphs = try runs(paragraph: true, fonts: [])
        let pictures = WordPictures(data: media, directory: directory)
        var book = PrintBook()
        var buffer: [(String, Face)] = []
        var fieldDepth = 0
        func flush() throws {
            if buffer.contains(where: { !$0.0.trimmed.isEmpty }) {
                guard book.blocks.count < 200_000 else { throw ImportError.large }
                book.blocks.append(PrintBlock(runs: buffer))
            }
            buffer = []
        }
        var processed = 0
        for i in 0..<count {
            let cp = pieces.u32(4 * i)
            if cp >= length { break }
            let n = min(pieces.u32(4 * i + 4), length) - cp
            let encoded = pieces.u32(4 * (count + 1) + 8 * i + 2)
            let compressed = encoded & 0x40000000 != 0
            let width = compressed ? 1 : 2
            var start = (encoded & 0x3fffffff) / (compressed ? 2 : 1)
            let end = start + n * width
            processed += n
            guard n >= 0, processed <= length, end <= word.count else { throw ImportError.damaged }
            while start < end {
                let (char, charEnd, picture) = at(start, in: characters)
                let (para, paraEnd, _) = at(start, in: paragraphs)
                let next = min(charEnd, paraEnd, end)
                let raw = try word.bytes(start, next - start)
                var face = char
                face.heading = para.heading
                face.block = para.block
                let str: String
                if compressed {
                    let lang = word.u16(6) & 0x3ff
                    let encoding: String.Encoding = [25, 34, 35].contains(lang) ? .windowsCP1251 : .windowsCP1252
                    str = String(data: raw, encoding: encoding) ?? String(decoding: raw, as: UTF8.self)
                } else {
                    guard raw.count % 2 == 0 else { throw ImportError.damaged }
                    str = raw.withUnsafeBytes { String(decoding: $0.bindMemory(to: UInt16.self), as: UTF16.self) }
                }
                var chunk = ""
                for u in str.unicodeScalars {
                    switch u.value {
                    case 1:
                        guard fieldDepth == 0, let picture,
                            let item = try pictures.read(picture, atStart: book.blocks.isEmpty && buffer.isEmpty)
                        else { continue }
                        if !chunk.isEmpty { buffer.append((chunk, face)); chunk = "" }
                        if item.1.image != nil { try flush() }
                        buffer.append(item)
                        if item.1.image != nil { try flush() }
                    case 19: fieldDepth += 1
                    case 20, 21: fieldDepth = max(0, fieldDepth - 1)
                    case 10...13, 7:
                        if !chunk.isEmpty { buffer.append((chunk, face)); chunk = "" }
                        try flush()
                    case 9: chunk += " "
                    case 0...31: continue
                    default: if fieldDepth == 0 { chunk.unicodeScalars.append(u) }
                    }
                }
                if !chunk.isEmpty { buffer.append((chunk, face)) }
                start = next
            }
        }
        try flush()
        var result = try book.compose(title: title)
        result.cover = pictures.cover
        return result
    }
}
