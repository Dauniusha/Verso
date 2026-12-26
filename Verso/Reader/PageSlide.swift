import UIKit

/// A quick flick commits the turn, but a deliberate reversal always cancels it.
struct PageDrag {
    let distance: CGFloat
    let velocity: CGFloat
    let width: CGFloat

    var direction: Int { distance < 0 ? 1 : -1 }
    var commits: Bool {
        guard width > 0, abs(distance) >= 10 else { return false }
        let speed = -CGFloat(direction) * velocity
        if speed < -300 { return false }
        return abs(distance) >= width * 0.25 || speed > 420
    }
}

/// Both pages travel on a single strip. The real text view stays in place
/// underneath so a cancelled drag never changes its selection or reading position.
@MainActor final class PageSlide: UIView {
    let direction: Int
    private let strip = UIView()
    private(set) var settling = false

    init?(surface: TextSurface, direction: Int) {
        guard let input = surface.input, let index = surface.lastStatus?.index,
            let incoming = Self.neighbor(surface, input, index + direction),
            let outgoing = surface.text.snapshotView(afterScreenUpdates: false)
        else { return nil }
        self.direction = direction
        let margin = input.style.margin
        super.init(frame: surface.bounds.insetBy(dx: -margin, dy: 0))
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        backgroundColor = UIColor(input.style.background)
        strip.frame = bounds
        addSubview(strip)
        outgoing.frame = surface.text.frame.offsetBy(dx: margin, dy: 0)
        let next = UIImageView(image: incoming)
        next.frame = surface.bounds.offsetBy(dx: margin + CGFloat(direction) * bounds.width, dy: 0)
        strip.addSubview(outgoing)
        strip.addSubview(next)
    }

    required init?(coder: NSCoder) { nil }

    func follow(_ distance: CGFloat) {
        strip.transform = CGAffineTransform(translationX: max(-bounds.width, min(bounds.width, distance)), y: 0)
    }

    func settle(commit: Bool, velocity: CGFloat, completion: @escaping () -> Void) {
        settling = true
        let end = commit ? -CGFloat(direction) * bounds.width : 0
        let remaining = abs(end - strip.transform.tx)
        let speed = max(abs(velocity), bounds.width / 0.29)
        let duration = max(0.1, min(0.29, remaining / speed))
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.follow(end)
        } completion: { _ in
            completion()
        }
    }

    private static func neighbor(_ surface: TextSurface, _ input: ReadingSurface, _ index: Int) -> UIImage? {
        let size = surface.bounds.size
        if surface.pages.indices.contains(index) {
            return render(surface.text.layoutManager, page: surface.pages[index], size: size)
        }
        let chapter = input.target.location.chapter + (index < 0 ? -1 : 1)
        guard input.chapters.indices.contains(chapter) else { return nil }
        // Only a chapter boundary needs a second layout. Use the same breaks,
        // images and highlight ranges as the page that will replace the preview.
        let typesetter = Typesetter(style: input.style, size: size, directory: input.directory)
        let storage = NSTextStorage(
            attributedString: typesetter.compose(input.chapters[chapter], marks: input.marks, chapterIndex: chapter))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: size.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        let pages = PageBreak.pages(layout, height: size.height - 1)
        guard let page = index < 0 ? pages.last : pages.first else { return nil }
        return withExtendedLifetime(storage) { render(layout, page: page, size: size) }
    }

    private static func render(_ layout: NSLayoutManager, page: PageBreak, size: CGSize) -> UIImage {
        let box = CGRect(x: 0, y: page.y, width: size.width, height: page.bottom - page.y)
        let glyphs = layout.glyphRange(forBoundingRect: box, in: layout.textContainers[0])
        let origin = CGPoint(x: 0, y: -page.y)
        return UIGraphicsImageRenderer(size: size).image { context in
            context.cgContext.clip(to: CGRect(origin: .zero, size: box.size))
            layout.drawBackground(forGlyphRange: glyphs, at: origin)
            layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
        }
    }
}
