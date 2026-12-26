import UIKit

/// A slim visible marker with a much larger touch target. Its stem may extend
/// beyond the hit box at large font sizes.
final class SelectionHandle: UIView {
    let top: Bool
    var lineHeight: CGFloat = 0 { didSet { setNeedsLayout() } }
    private let stem = CALayer()
    private let dot = CALayer()
    private let progress = CAShapeLayer()
    var anchor: CGPoint { CGPoint(x: center.x, y: center.y + (top ? 9 : -9)) }

    init(top: Bool, inline: Bool = false) {
        self.top = top
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 56))
        let color = UIColor(hex: 0xC25934).cgColor
        stem.backgroundColor = color
        dot.backgroundColor = color
        dot.cornerRadius = 5
        progress.fillColor = nil
        progress.strokeColor = color
        progress.lineWidth = 2
        progress.lineCap = .round
        progress.strokeEnd = 0
        progress.path =
            UIBezierPath(arcCenter: .zero, radius: 9, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        for item in [stem, dot, progress] { layer.addSublayer(item) }
        if inline {
            isAccessibilityElement = true
            accessibilityIdentifier = top ? "inlineStart" : "inlineEnd"
            accessibilityLabel = top ? "Начало выделения" : "Конец выделения"
            accessibilityHint = "Потяните к краю страницы и удерживайте для перехода"
        } else {
            accessibilityIdentifier = top ? "startHandle" : "endHandle"
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let y = bounds.midY - lineHeight / 2 + (top ? 9 : -9)
        stem.frame = CGRect(x: bounds.midX - 1, y: y, width: 2, height: lineHeight)
        dot.frame = CGRect(x: bounds.midX - 5, y: top ? y - 9 : y + lineHeight - 1, width: 10, height: 10)
        progress.position = dot.position
        CATransaction.commit()
    }

    func indicateHold(_ holding: Bool) {
        progress.removeAnimation(forKey: "hold")
        if holding && !UIAccessibility.isReduceMotionEnabled {
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = 0
            animation.toValue = 1
            animation.duration = EdgeHold.seconds
            progress.add(animation, forKey: "hold")
        }
    }
}
