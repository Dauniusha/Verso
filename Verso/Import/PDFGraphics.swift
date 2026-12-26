import PDFKit
import UIKit

/// PDFKit provides Unicode in reading order. Its fallback font can lose both
/// weight and slant. Match painted text to that Unicode only when the baseline
/// and lengths agree. XObject placements are recorded in the same page space.
final class PDFGraphics {
    struct Weight: Equatable {
        var bold = false
        var italic = false

        init(_ dictionary: CGPDFDictionaryRef) {
            var name: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(dictionary, "BaseFont", &name), let name {
                let font = String(cString: name).lowercased()
                bold = font.contains("bold")
                italic = font.contains("italic") || font.contains("oblique")
            }
            var descriptor: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(dictionary, "FontDescriptor", &descriptor), let descriptor else {
                return
            }
            var flags = 0, angle: CGFloat = 0
            CGPDFDictionaryGetInteger(descriptor, "Flags", &flags)
            CGPDFDictionaryGetNumber(descriptor, "ItalicAngle", &angle)
            bold = bold || flags & (1 << 18) != 0
            italic = italic || angle != 0 || flags & 64 != 0
            var file: CGPDFStreamRef?
            var format = CGPDFDataFormat.raw
            var length = 0
            guard CGPDFDictionaryGetStream(descriptor, "FontFile2", &file), let file,
                let info = CGPDFStreamGetDictionary(file),
                CGPDFDictionaryGetInteger(info, "Length1", &length), (54...8_388_608).contains(length),
                let bytes = CGPDFStreamCopyData(file, &format) as Data?
            else { return }
            // TrueType head.macStyle survives even when the subset name is opaque.
            func be16(_ p: Int) -> Int { bytes.u8(p) << 8 | bytes.u8(p + 1) }
            for i in 0..<min(256, be16(4)) {
                let pos = 12 + i * 16
                if bytes.u32(pos) != 0x64616568 { continue }
                let offset = (be16(pos + 8) << 16) | be16(pos + 10)
                guard offset + 46 <= bytes.count else { return }
                let style = be16(offset + 44)
                bold = bold || style & 1 != 0
                italic = italic || style & 2 != 0
                break
            }
        }
    }

    private struct State {
        var transform = CGAffineTransform.identity
        var font: Weight?
        var leading: CGFloat = 0
    }

    private var state = State()
    private var saved = [State]()
    private var line = CGAffineTransform.identity
    private var fonts = [String: Weight]()
    private var rows = [Int: [(Int, Weight)]]()
    private(set) var figures = [CGRect]()
    private let crop: CGRect
    private var events = 0

    init(_ page: CGPDFPage) {
        crop = page.getBoxRect(.cropBox)
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        guard let ops = CGPDFOperatorTableCreate() else { return }
        defer { CGPDFOperatorTableRelease(ops) }
        CGPDFOperatorTableSetCallback(ops, "q") { _, raw in
            guard let g = PDFGraphics.owner(raw), g.saved.count < 256 else { return }
            g.saved.append(g.state)
        }
        CGPDFOperatorTableSetCallback(ops, "Q") { _, raw in
            if let g = PDFGraphics.owner(raw), let state = g.saved.popLast() { g.state = state }
        }
        CGPDFOperatorTableSetCallback(ops, "cm") { s, raw in
            guard let g = PDFGraphics.owner(raw), let matrix = PDFGraphics.matrix(s) else { return }
            g.state.transform = matrix.concatenating(g.state.transform)
        }
        CGPDFOperatorTableSetCallback(ops, "BT") { _, raw in PDFGraphics.owner(raw)?.line = .identity }
        CGPDFOperatorTableSetCallback(ops, "Tm") { s, raw in
            if let matrix = PDFGraphics.matrix(s) { PDFGraphics.owner(raw)?.line = matrix }
        }
        CGPDFOperatorTableSetCallback(ops, "Td") { s, raw in PDFGraphics.owner(raw)?.move(s, leading: false) }
        CGPDFOperatorTableSetCallback(ops, "TD") { s, raw in PDFGraphics.owner(raw)?.move(s, leading: true) }
        CGPDFOperatorTableSetCallback(ops, "TL") { s, raw in
            var n: CGFloat = 0
            if CGPDFScannerPopNumber(s, &n) { PDFGraphics.owner(raw)?.state.leading = n }
        }
        CGPDFOperatorTableSetCallback(ops, "T*") { _, raw in
            if let g = PDFGraphics.owner(raw) { g.line = g.line.translatedBy(x: 0, y: -g.state.leading) }
        }
        CGPDFOperatorTableSetCallback(ops, "Tf") { s, raw in PDFGraphics.owner(raw)?.font(s) }
        CGPDFOperatorTableSetCallback(ops, "Tj") { s, raw in
            var str: CGPDFStringRef?
            if CGPDFScannerPopString(s, &str), let str { PDFGraphics.owner(raw)?.record(CGPDFStringGetLength(str)) }
        }
        CGPDFOperatorTableSetCallback(ops, "TJ") { s, raw in
            var values: CGPDFArrayRef?
            guard CGPDFScannerPopArray(s, &values), let values else { return }
            var count = 0
            for i in 0..<min(65536, CGPDFArrayGetCount(values)) {
                var str: CGPDFStringRef?
                if CGPDFArrayGetString(values, i, &str), let str { count += CGPDFStringGetLength(str) }
            }
            PDFGraphics.owner(raw)?.record(count)
        }
        CGPDFOperatorTableSetCallback(ops, "Do") { s, raw in PDFGraphics.owner(raw)?.figure(s) }
        let scanner = CGPDFScannerCreate(stream, ops, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        CGPDFScannerScan(scanner)
    }

    private static func owner(_ raw: UnsafeMutableRawPointer?) -> PDFGraphics? {
        raw.map { Unmanaged<PDFGraphics>.fromOpaque($0).takeUnretainedValue() }
    }

    private static func matrix(_ s: CGPDFScannerRef) -> CGAffineTransform? {
        var result = CGAffineTransform.identity
        guard CGPDFScannerPopNumber(s, &result.ty), CGPDFScannerPopNumber(s, &result.tx),
            CGPDFScannerPopNumber(s, &result.d), CGPDFScannerPopNumber(s, &result.c),
            CGPDFScannerPopNumber(s, &result.b), CGPDFScannerPopNumber(s, &result.a)
        else { return nil }
        return result
    }

    private func move(_ s: CGPDFScannerRef, leading: Bool) {
        var dx: CGFloat = 0, dy: CGFloat = 0
        guard CGPDFScannerPopNumber(s, &dy), CGPDFScannerPopNumber(s, &dx) else { return }
        if leading { state.leading = -dy }
        line = line.translatedBy(x: dx, y: dy)
    }

    private func font(_ s: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        state.font = nil
        guard CGPDFScannerPopNumber(s, nil), CGPDFScannerPopName(s, &name), let name else { return }
        let id = String(cString: name)
        if let font = fonts[id] { state.font = font; return }
        var ref: CGPDFDictionaryRef?
        guard fonts.count < 128,
            let obj = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Font", name),
            CGPDFObjectGetValue(obj, .dictionary, &ref), let ref
        else { return }
        let weight = Weight(ref)
        fonts[id] = weight
        state.font = weight
    }

    private func record(_ count: Int) {
        guard count > 0, let font = state.font, events < 50000 else { return }
        let y = line.concatenating(state.transform).ty
        guard abs(y) < 1_000_000 else { return }
        events += 1
        rows[Int(y.rounded()), default: []].append((count, font))
    }

    func styles(at bounds: CGRect, length: Int) -> [(Int, Weight)] {
        guard !bounds.isEmpty, abs(bounds.minY) < 1_000_000, bounds.height < 500 else { return [] }
        let y = bounds.minY + bounds.height * 0.18
        let key = Int(y.rounded())
        for delta in [0, -1, 1, -2, 2, -3, 3] {
            guard let pieces = rows[key + delta], let first = pieces.first else { continue }
            let count = pieces.reduce(0) { $0 + $1.0 }
            guard abs(count - length) <= 2 else { continue }
            if pieces.allSatisfy({ $0.1 == first.1 }) { return [(length, first.1)] }
            if count >= length { return pieces }
        }
        return []
    }

    private func figure(_ s: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?, kind: UnsafePointer<CChar>?
        var ref: CGPDFStreamRef?
        guard figures.count < 64, CGPDFScannerPopName(s, &name), let name,
            let obj = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "XObject", name),
            CGPDFObjectGetValue(obj, .stream, &ref), let ref, let dict = CGPDFStreamGetDictionary(ref),
            CGPDFDictionaryGetName(dict, "Subtype", &kind), let kind, String(cString: kind) == "Image"
        else { return }
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.transform).intersection(crop)
        guard rect.width >= 12, rect.height >= 12, rect.width * rect.height < crop.width * crop.height * 0.88,
            !figures.contains(rect)
        else { return }
        figures.append(rect)
    }

    /// Render the painted region so PDF masks, indexed colours and overlaid
    /// labels use the document's own renderer. Never rasterise a whole chapter.
    static func render(_ rect: CGRect, page: CGPDFPage) -> Data? {
        let scale = min(3, 1800 / max(rect.width, rect.height))
        let size = CGSize(width: ceil(rect.width * scale), height: ceil(rect.height * scale))
        guard size.width >= 1, size.height >= 1, size.width <= 1801, size.height <= 1801 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { drawing in
            let ctx = drawing.cgContext
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: -rect.minX, y: -rect.minY)
            ctx.drawPDFPage(page)
        }
    }
}
