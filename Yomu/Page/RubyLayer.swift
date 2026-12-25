import CoreText
import UIKit

/// One furigana run. Drawn along +x and rotated into place, so vertical text needs only
/// Core Text's vertical glyph forms plus the ~90° rotation of its line.
final class RubyLayer: CALayer {
    private var line: CTLine?
    private var halo: CTLine?
    private var textWidth: CGFloat = 0
    private var squeeze: CGFloat = 1
    private var isVertical = false
    private var fontSize: CGFloat = 0
    private static let ink = UIColor(red: 0.13, green: 0.16, blue: 0.42, alpha: 1)

    convenience init(_ ruby: PageWord.Ruby, size: Double, scale: CGFloat, minimum: CGFloat = 14, legible: CGFloat = 0,
                     allowsOverlap: Bool = false) {
        self.init()
        let geometry = RubyGeometry(ruby, size: size, scale: scale, minimum: minimum, legible: legible, allowsOverlap: allowsOverlap)
        fontSize = max(geometry.fontSize, 1)
        isVertical = ruby.quad.isVertical

        func makeLine(_ extra: [NSAttributedString.Key: Any]) -> CTLine {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont(name: "HiraginoSans-W6", size: fontSize) ?? .boldSystemFont(ofSize: fontSize)
            ]
            if isVertical { attributes[NSAttributedString.Key(kCTVerticalFormsAttributeName as String)] = true }
            attributes.merge(extra) { $1 }
            return CTLineCreateWithAttributedString(NSAttributedString(string: ruby.text, attributes: attributes))
        }
        line = makeLine([NSAttributedString.Key(kCTForegroundColorAttributeName as String): Self.ink.cgColor])
        halo = makeLine([
            NSAttributedString.Key(kCTStrokeWidthAttributeName as String): 28,
            NSAttributedString.Key(kCTStrokeColorAttributeName as String): UIColor(white: 1, alpha: 0.85).cgColor,
        ])
        textWidth = CTLineGetTypographicBounds(line!, nil, nil, nil)

        squeeze = geometry.width / max(textWidth, 1)
        let pad = fontSize * 0.2
        bounds = CGRect(x: 0, y: 0, width: geometry.width + pad * 2, height: fontSize * 1.3)
        position = geometry.center
        setAffineTransform(geometry.transform)
        needsDisplayOnBoundsChange = true
    }

    override func draw(in context: CGContext) {
        guard let line, let halo else { return }
        context.textMatrix = .identity
        context.translateBy(x: (bounds.width - textWidth * squeeze) / 2, y: bounds.midY)
        context.scaleBy(x: squeeze, y: -1)
        // Vertical glyphs are centred on the baseline; horizontal ones sit on it.
        let baseline = isVertical ? 0 : -fontSize * 0.38
        for l in [halo, line] {
            context.textPosition = CGPoint(x: 0, y: baseline)
            CTLineDraw(l, context)
        }
    }

    override func action(forKey event: String) -> (any CAAction)? { nil }
}
