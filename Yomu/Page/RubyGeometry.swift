import CoreGraphics

/// Size and place of one furigana run, in page-view points. Pure, so the "never touches the next
/// line" rule can be tested without drawing anything.
struct RubyGeometry: Equatable {
    static let sizes = 0.4...1.0
    static let defaultSize = 0.8
    /// Smallest comfortable furigana on screen, in points.
    static let legible: CGFloat = 10

    let fontSize: CGFloat
    /// Condensing along the text, 1 = natural width.
    let squeeze: CGFloat
    let width: CGFloat
    let center: CGPoint
    /// Turns the run along its line and leans it like the print.
    let transform: CGAffineTransform

    /// - Parameters:
    ///   - size: the reader's setting, as a fraction of the printed character size.
    ///   - scale: points per image pixel.
    ///   - minimum: print smaller than this on screen still gets furigana sized for it.
    ///   - legible: never smaller than this for lack of space between lines, as long as that covers only
    ///     the edge of the next line. The rest of the print stays clear.
    ///   - allowsOverlap: use the size asked for even if it covers part of the next line.
    init(_ ruby: PageWord.Ruby, size: Double, scale: CGFloat, minimum: CGFloat = 14, legible: CGFloat = 0, allowsOverlap: Bool = false) {
        let em = ruby.em * scale, length = ruby.quad.length * scale
        // Small print gets a minimum size on screen, but the free space between lines wins
        // unless the reader chose otherwise.
        let wanted = max(em, minimum) * size
        let room = ruby.room * scale
        let fitting = max(room * 0.95, min(legible, room + em * 0.12))
        var font = max(allowsOverlap ? wanted : min(wanted, fitting), em * 0.25)

        // A long reading may lean over neighbouring kana, up to halfway to the next reading.
        let before = min(ruby.spaceBefore * scale / 2 - font * 0.06, font * 0.75)
        let after = min(ruby.spaceAfter * scale / 2 - font * 0.06, font * 0.75)
        let available = max(length + before + after, 1)
        let count = CGFloat(ruby.text.count)
        // Condense first; past a point smaller letters read better than squashed ones.
        if available < count * font * 0.65 { font = available / (count * 0.65) }
        squeeze = min(1, available / (count * font))
        fontSize = font
        width = count * font * squeeze

        let start = min(max((length - width) / 2, -before), length + after - width)
        let q = ruby.quad, across = em / 2 + font / 2 + em * 0.03
        let along = start + width / 2 + ruby.slant * across
        let edge = CGPoint(x: (q.topLeft.x + q.bottomLeft.x) / 2 * scale, y: (q.topLeft.y + q.bottomLeft.y) / 2 * scale)
        center = CGPoint(x: edge.x + cos(q.angle) * along + sin(q.angle) * across,
                         y: edge.y + sin(q.angle) * along - cos(q.angle) * across)
        let (c, s) = (cos(q.angle), sin(q.angle))
        transform = CGAffineTransform(a: c, b: s, c: -s - ruby.slant * c, d: c - ruby.slant * s, tx: 0, ty: 0)
    }
}
