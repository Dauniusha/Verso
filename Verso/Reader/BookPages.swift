import UIKit

/// Only properties affecting line breaks invalidate pagination.
struct LayoutKey: Equatable {
    let size: CGSize
    let typography: Typesetting

    init(size: CGSize, style: Typesetting) {
        self.size = size
        var style = style
        style.appearance = nil
        style.page = .cream
        style.scrolling = false
        typography = style
    }
}

/// Absolute page positions use the same TextKit 1 line fragments as TextSurface.
/// The worker owns its entire text system. No layout managers are shared with UIKit.
struct BookPages {
    let key: LayoutKey
    private(set) var starts: [Location] = []
    private(set) var boundaries: [Int] = []

    init(key: LayoutKey, chapters: [Chapter], directory: URL) throws {
        self.key = key
        let typesetter = Typesetter(style: key.typography, size: key.size, directory: directory)
        for (i, chapter) in chapters.enumerated() {
            try Task.checkCancellation()
            let offsets: [Int] = autoreleasepool {
                let storage = NSTextStorage(attributedString: typesetter.compose(chapter, marks: []))
                let manager = NSLayoutManager()
                let container = NSTextContainer(size: CGSize(width: key.size.width, height: .greatestFiniteMagnitude))
                container.lineFragmentPadding = 0
                manager.addTextContainer(container)
                storage.addLayoutManager(manager)
                manager.ensureLayout(for: container)
                return PageBreak.pages(manager, height: key.size.height - 1).map(\.offset)
            }
            if i > 0 { boundaries.append(starts.count) }
            starts += (offsets.isEmpty ? [0] : offsets).map { Location(chapter: i, offset: $0) }
        }
    }

    var count: Int { starts.count }

    func index(at location: Location) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= location { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }

    func fraction(at index: Int) -> Double { Double(index) / Double(max(1, count - 1)) }

    func index(at fraction: Double) -> Int {
        Int((max(0, min(1, fraction)) * Double(max(0, count - 1))).rounded())
    }
}

/// A browsing session has one origin regardless of the number of subsequent turns.
struct BrowsingHistory {
    private(set) var origin: Location?

    mutating func begin(at current: Location) {
        if origin == nil { origin = current }
    }

    mutating func takeOrigin() -> Location? {
        defer { origin = nil }
        return origin
    }
}
