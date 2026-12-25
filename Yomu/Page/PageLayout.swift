import CoreGraphics

/// A box in image pixels (origin top-left), named relative to the reading direction:
/// `topLeft → topRight` runs along the text. For vertical text that points *down* the page and
/// the "top" edge is the right-hand side, which is where furigana belongs in both cases.
struct Quad: Equatable, Sendable {
    var topLeft, topRight, bottomRight, bottomLeft: CGPoint

    var length: CGFloat { topLeft.distance(to: topRight) }
    var thickness: CGFloat { topLeft.distance(to: bottomLeft) }
    var angle: CGFloat { atan2(topRight.y - topLeft.y, topRight.x - topLeft.x) }
    var isVertical: Bool { abs(topRight.y - topLeft.y) > abs(topRight.x - topLeft.x) }
    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    var center: CGPoint {
        CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
    }

    /// Offset split into the reading direction and the furigana side (right of columns, above rows).
    func offset(from a: CGPoint, to b: CGPoint) -> (along: CGFloat, across: CGFloat) {
        let dx = b.x - a.x, dy = b.y - a.y
        return (dx * cos(angle) + dy * sin(angle), dx * sin(angle) - dy * cos(angle))
    }

    /// Box covering a run of characters on one line.
    static func spanning(_ first: Quad, _ last: Quad) -> Quad {
        Quad(topLeft: first.topLeft, topRight: last.topRight,
             bottomRight: last.bottomRight, bottomLeft: first.bottomLeft)
    }

    var bounds: CGRect {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(p.x - x, p.y - y) }
}

struct TextLine: Equatable, Sendable {
    let characters: [Character]
    let quads: [Quad]

    var text: String { String(characters) }
    var box: Quad { .spanning(quads.first!, quads.last!) }
    var isVertical: Bool { box.isVertical }
    /// Distance from one full-width character to the next: a better font size than Vision's padded
    /// boxes. Latin letters and digits are about half as wide, so they are left out.
    var pitch: CGFloat {
        let widths = zip(characters, quads).filter { !$0.0.isHalfWidth }.map(\.1.length)
        guard !widths.isEmpty else { return box.thickness * 0.8 }
        return min(widths.reduce(0, +) / CGFloat(widths.count), box.thickness)
    }
}

struct PageWord: Identifiable, Equatable, Sendable {
    struct Ruby: Equatable, Sendable {
        let text: String
        let quad: Quad
        /// Size of the printed characters, in image pixels like everything here.
        var em: CGFloat
        /// Space toward the neighbouring line.
        var room = CGFloat.infinity
        /// Space to the readings before and after on the same line.
        var spaceBefore = CGFloat.infinity
        var spaceAfter = CGFloat.infinity
        /// Lean of the print here; see `InkAligner.slant`.
        var slant: CGFloat = 0
    }
    let id: Int
    let surface: String
    let lemma: String
    let reading: String
    var wordClass = WordClass.other
    /// The sentence the word was found in.
    let sentence: String
    /// One box per line the word touches; words often wrap across lines in books.
    let boxes: [Quad]
    var ruby: [Ruby]
}

enum PageLayout {
    /// Removes furigana already printed on the page: small, kana-only lines beside the text.
    static func removingPrintedRuby(_ lines: [TextLine]) -> [TextLine] {
        let sizes = lines.filter { $0.text.containsKanji }.map(\.box.thickness).sorted()
        guard !sizes.isEmpty else { return lines }
        let body = sizes[sizes.count / 2]
        return lines.filter { $0.box.thickness > body * 0.62 || !$0.characters.allSatisfy(\.isKana) }
    }

    /// Groups consecutive lines into paragraphs so wrapped words and sentences are analyzed whole.
    static func paragraphs(_ lines: [TextLine]) -> [[TextLine]] {
        var result: [[TextLine]] = []
        for line in lines {
            if let previous = result.last?.last, continues(previous, line) {
                result[result.count - 1].append(line)
            } else {
                result.append([line])
            }
        }
        return result
    }

    private static func continues(_ a: TextLine, _ b: TextLine) -> Bool {
        guard a.isVertical == b.isVertical else { return false }
        let size = max(a.pitch, b.pitch)
        guard size < 1.35 * min(a.pitch, b.pitch) else { return false }

        // Coordinates along the text (u) and across lines (v), in a's own rotated frame.
        let angle = a.box.angle
        func u(_ p: CGPoint) -> CGFloat { p.x * cos(angle) + p.y * sin(angle) }
        func v(_ p: CGPoint) -> CGFloat { -p.x * sin(angle) + p.y * cos(angle) }
        let gap = v(b.box.topLeft) - v(a.box.topLeft)
        guard gap > 0, gap < size * 4 else { return false }
        let indent = u(b.box.topLeft) - u(a.box.topLeft)
        let endsSentence = a.characters.last.map { "。！？」』".contains($0) } ?? false
        // Japanese paragraphs start one character in.
        if endsSentence, indent > size * 0.6 { return false }
        // A sentence that stops well short of the next line's end closed its paragraph.
        if endsSentence, u(b.box.topRight) - u(a.box.topRight) > size * 2.5 { return false }
        return abs(indent) < size * 3
    }

    static func words(paragraph lines: [TextLine], analyzed: [AnalyzedWord], firstID: Int) -> [PageWord] {
        let characters = lines.flatMap(\.characters)
        let positions = lines.indices.flatMap { l in lines[l].quads.indices.map { (line: l, index: $0) } }

        /// Splits a character range at line breaks.
        func pieces(_ range: Range<Int>) -> [(range: Range<Int>, line: TextLine, quad: Quad)] {
            var result: [(Range<Int>, TextLine, Quad)] = []
            var start = range.lowerBound
            while start < range.upperBound {
                let line = positions[start].line
                var end = start + 1
                while end < range.upperBound, positions[end].line == line { end += 1 }
                let quads = lines[line].quads
                result.append((start..<end, lines[line],
                               .spanning(quads[positions[start].index], quads[positions[end - 1].index])))
                start = end
            }
            return result
        }

        return analyzed.enumerated().map { n, word in
            let segments = FuriganaAligner.align(surface: word.surface, reading: word.reading)
            let ruby = segments.flatMap { segment -> [PageWord.Ruby] in
                let lower = word.range.lowerBound + segment.range.lowerBound
                let range = lower..<(lower + segment.range.count)
                let kana = Array(segment.reading)
                return pieces(range).compactMap { piece in
                    // If the kanji wrap onto a new line, share the reading out proportionally.
                    let from = (piece.range.lowerBound - lower) * kana.count / range.count
                    let to = (piece.range.upperBound - lower) * kana.count / range.count
                    guard from < to else { return nil }
                    return .init(text: String(kana[from..<to]), quad: piece.quad, em: piece.line.pitch)
                }
            }
            return PageWord(id: firstID + n, surface: word.surface, lemma: word.lemma, reading: word.reading,
                            wordClass: word.wordClass,
                            sentence: sentence(in: characters, around: word.range),
                            boxes: pieces(word.range).map(\.quad), ruby: ruby)
        }
    }

    /// Measures how far each reading may grow before it touches the next line or the next reading.
    static func measureRoom(_ words: inout [PageWord], lines: [TextLine]) {
        let slots = words.indices.flatMap { w in words[w].ruby.indices.map { (w, $0) } }

        let rooms = slots.map { room(for: words[$0.0].ruby[$0.1], lines: lines) }
        // One shared limit keeps sizes even across the page; tighter spots still get less.
        let known = rooms.compactMap { $0 }.sorted()
        let typical = known.isEmpty ? nil : known[known.count / 4]
        for (slot, own) in zip(slots, rooms) {
            let em = words[slot.0].ruby[slot.1].em
            words[slot.0].ruby[slot.1].room = min(own ?? .infinity, typical ?? .infinity, em)
        }

        for (a, b) in zip(slots, slots.dropFirst()) {
            let left = words[a.0].ruby[a.1], right = words[b.0].ruby[b.1]
            let d = left.quad.offset(from: left.quad.topRight, to: right.quad.topLeft)
            guard abs(d.across) < left.em * 0.6, d.along > -left.em * 0.5 else { continue }   // same line
            words[a.0].ruby[a.1].spaceAfter = max(0, d.along)
            words[b.0].ruby[b.1].spaceBefore = max(0, d.along)
        }
    }

    /// Live mode reads the same page again and again, and each reading measures it slightly differently.
    /// Keeps the sizes from the last one, so furigana already on screen doesn't change size.
    /// - Parameter place: where a point of the old image is in the new one.
    static func keepSizes(of old: [PageWord], in words: inout [PageWord], place: (CGPoint) -> CGPoint) {
        let earlier = Dictionary(grouping: old.flatMap(\.ruby), by: \.text)
        var unmatched: [(Int, Int)] = [], shares: [CGFloat] = []
        for w in words.indices {
            for r in words[w].ruby.indices {
                let now = words[w].ruby[r]
                guard let before = earlier[now.text]?.first(where: { place($0.quad.center).distance(to: now.quad.center) < now.em * 0.5 }),
                      before.quad.length > 0 else {
                    unmatched.append((w, r))
                    continue
                }
                let scale = place(before.quad.topLeft).distance(to: place(before.quad.topRight)) / before.quad.length
                // A clearly different measurement means the earlier one was wrong; print must stay uncovered.
                guard abs(before.em * scale / now.em - 1) < 0.15, now.room > before.room * scale * 0.8 else {
                    unmatched.append((w, r))
                    continue
                }
                words[w].ruby[r].em = before.em * scale
                words[w].ruby[r].room = before.room * scale
                words[w].ruby[r].spaceBefore = before.spaceBefore * scale
                words[w].ruby[r].spaceAfter = before.spaceAfter * scale
                shares.append(before.room / before.em)
            }
        }
        // Words that just came into view match the ones beside them.
        guard !shares.isEmpty else { return }
        let typical = shares.sorted()[shares.count / 2]
        for (w, r) in unmatched {
            words[w].ruby[r].room = min(words[w].ruby[r].room, words[w].ruby[r].em * typical)
        }
    }

    /// Blank space between this text and the line on its furigana side; nil if there is none.
    private static func room(for ruby: PageWord.Ruby, lines: [TextLine]) -> CGFloat? {
        let q = ruby.quad
        return lines.compactMap { line -> CGFloat? in
            guard line.isVertical == q.isVertical else { return nil }
            // The nearest character, not the whole line, so tilted and curved pages measure true.
            let offsets = line.quads.map { q.offset(from: q.center, to: $0.center) }
            guard let near = offsets.min(by: { abs($0.along) < abs($1.along) }),
                  abs(near.along) < q.length / 2 + line.pitch, near.across > ruby.em * 0.6 else { return nil }
            return max(0, near.across - (ruby.em + line.pitch) / 2)
        }.min()
    }

    static func sentence(in text: [Character], around range: Range<Int>) -> String {
        let enders: Set<Character> = ["。", "！", "？", "!", "?"]
        let start = text[..<range.lowerBound].lastIndex(where: enders.contains).map { $0 + 1 } ?? 0
        let end = text[range.upperBound...].firstIndex(where: enders.contains).map { $0 + 1 } ?? text.count
        var slice = text[start..<end]
        while let c = slice.first, c.isWhitespace || "」』）".contains(c) { slice.removeFirst() }
        return String(slice)
    }
}
