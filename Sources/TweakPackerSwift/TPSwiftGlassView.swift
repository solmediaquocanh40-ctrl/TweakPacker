import UIKit

@objc(TPSwiftGlassView)
public final class TPSwiftGlassView: UIView {
    @objc public var progress: CGFloat = 0.72 { didSet { setNeedsDisplay() } }
    @objc public var titleText: String = "TweakPacker" { didSet { setNeedsDisplay() } }
    public override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    public required init?(coder: NSCoder) { super.init(coder: coder); backgroundColor = .clear; isOpaque = false }
    public override func draw(_ rect: CGRect) {
        let card = UIBezierPath(roundedRect: rect.insetBy(dx: 16, dy: 8), cornerRadius: 22)
        UIColor(red: 0.05, green: 0.65, blue: 0.55, alpha: 0.22).setFill(); card.fill()
        UIColor(red: 0.4, green: 1.0, blue: 0.85, alpha: 0.55).setStroke(); card.lineWidth = 1; card.stroke()
        let center = CGPoint(x: rect.maxX - 58, y: rect.midY)
        let ring = UIBezierPath(arcCenter: center, radius: 30, startAngle: -CGFloat.pi / 2,
                                endAngle: -CGFloat.pi / 2 + CGFloat.pi * 2 * min(max(progress, 0), 1), clockwise: true)
        UIColor(red: 0.1, green: 0.95, blue: 0.7, alpha: 1).setStroke(); ring.lineWidth = 7; ring.lineCapStyle = .round; ring.stroke()
        let title = titleText as NSString
        title.draw(at: CGPoint(x: 32, y: rect.midY - 22),
                   withAttributes: [.font: UIFont.systemFont(ofSize: 19, weight: .bold), .foregroundColor: UIColor.label])
        let sub = "Swift + UIKit + Objective-C + C++" as NSString
        sub.draw(at: CGPoint(x: 32, y: rect.midY + 4),
                 withAttributes: [.font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: UIColor.secondaryLabel])
    }
}
