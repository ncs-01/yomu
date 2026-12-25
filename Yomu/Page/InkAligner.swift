import CoreGraphics

/// Vision's boxes are padded unevenly, sitting up to a fifth of a character off the print. That is
/// enough to push furigana into the text, so each box is re-centred on the ink itself.
struct InkAligner {
    private let pixels: [UInt8]
    private let width: Int, height: Int

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        var buffer = [UInt8](repeating: 255, count: width * height)
        let drawn = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { return nil }
        pixels = buffer
    }

    /// Repeated because on a curved page the straight boxes start too far off to settle in one go.
    func aligned(_ line: TextLine) -> TextLine {
        (0..<3).reduce(line) { line, _ in alignedOnce(line) }
    }

    private func alignedOnce(_ line: TextLine) -> TextLine {
        // Darkness across the line in steps of em/40, from -0.8 to +0.8 em, for every character.
        let em = line.pitch, step = em / 40, reach = 32, maxShift = 12, half = 19
        let profiles = line.quads.map { profile($0, step: step, reach: reach) }

        let quads = line.quads.indices.map { i -> Quad in
            // A few neighbours steady the estimate (一 alone says little) yet still follow a curve.
            let nearby = profiles[max(0, i - 3)...min(profiles.count - 1, i + 3)]
            let sums = (-maxShift...maxShift).map { shift in
                nearby.reduce(0) { total, p in
                    total + p[(reach + shift - half)...(reach + shift + half)].reduce(0, +)
                }
            }
            guard let best = sums.max(), best > 0 else { return line.quads[i] }
            // Any window holding all the ink scores the same; take the middle of those.
            let good = sums.indices.filter { sums[$0] >= best * 0.995 }
            let shift = CGFloat(good.first! + good.last!) / 2 - CGFloat(maxShift)
            return line.quads[i].moved(across: shift * step)
        }
        return TextLine(characters: line.characters, quads: Self.smoothed(quads))
    }

    /// Lets each character follow the direction of its neighbours: steadier than a single box, and
    /// it bends with a curved page.
    private static func smoothed(_ quads: [Quad]) -> [Quad] {
        guard quads.count >= 4 else { return quads }
        return quads.indices.map { i in
            let q = quads[i], near = quads[max(0, i - 4)...min(quads.count - 1, i + 4)]
            // Least-squares line through the nearby centres, in this box's own frame.
            let points = near.map { q.offset(from: q.center, to: $0.center) }
            let n = CGFloat(points.count)
            let mu = points.map(\.along).reduce(0, +) / n, mv = points.map(\.across).reduce(0, +) / n
            let spread = points.map { ($0.along - mu) * ($0.along - mu) }.reduce(0, +)
            guard spread > 0 else { return q }
            let slope = points.map { ($0.along - mu) * ($0.across - mv) }.reduce(0, +) / spread
            guard abs(slope) < 0.3 else { return q }
            return q.moved(across: mv - slope * mu).turned(by: -atan(slope))
        }
    }

    /// How far the print leans at a point, as the tangent of the angle away from square. A page shot
    /// from the side is skewed, and furigana set square beside it looks crooked.
    func slant(of lines: [TextLine]) -> @Sendable (CGPoint) -> CGFloat {
        let size = CGFloat(max(width, height))
        var patches: [(x: CGFloat, y: CGFloat, scores: [CGFloat])] = []
        for line in lines {
            for start in stride(from: 0, to: line.quads.count, by: 8) {
                let part = Array(line.quads[start..<min(start + 8, line.quads.count)])
                guard part.count >= 4, let scores = sharpness(of: part, em: line.pitch) else { continue }
                let c = part[part.count / 2].center
                patches.append((c.x / size - 0.5, c.y / size - 0.5, scores))
            }
        }
        guard !patches.isEmpty else { return { _ in 0 } }

        // Perspective changes the lean gradually, so choose the one plane t = a + b·x + c·y that the
        // whole page agrees on best. Judging patches one by one is far noisier.
        func agreement(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat) -> CGFloat {
            patches.reduce(0) { total, p in
                let at = min(max((a + b * p.x + c * p.y) / Self.leanStep + CGFloat(Self.leanReach), 0),
                             CGFloat(Self.leanReach * 2) - 0.001)
                let low = Int(at), f = at - CGFloat(low)
                return total + p.scores[low] * (1 - f) + p.scores[low + 1] * f
            }
        }
        var best = (a: CGFloat(0), b: CGFloat(0), c: CGFloat(0)), top = agreement(0, 0, 0)
        // A few patches can't support a gradient.
        let tilts: [CGFloat] = patches.count < 6 ? [0] : [-3, -2, -1, 0, 1, 2, 3]
        var stepA: CGFloat = 0.04, stepTilt: CGFloat = 0.12
        for round in 0..<5 {
            let center = best
            for i in round == 0 ? -8...8 : -3...3 {
                for j in tilts {
                    for k in tilts {
                        let (a, b, c) = (center.a + CGFloat(i) * stepA, center.b + j * stepTilt, center.c + k * stepTilt)
                        let score = agreement(a, b, c)
                        if score > top { (top, best) = (score, (a, b, c)) }
                    }
                }
            }
            stepA /= 2
            stepTilt /= 2
        }
        // Square-on pages always gain a hair from some tiny lean; that is noise, so keep them square.
        guard top > agreement(0, 0, 0) * 1.015 else { return { _ in 0 } }
        return { [best] p in
            min(max(best.a + best.b * (p.x / size - 0.5) + best.c * (p.y / size - 0.5), -0.4), 0.4)
        }
    }

    private static let leanStep: CGFloat = 0.02, leanReach = 20

    /// Strokes and the gaps between characters line up sharply only when viewed along their true lean.
    /// Returns that sharpness for each lean tried, relative to the average.
    private func sharpness(of quads: [Quad], em: CGFloat) -> [CGFloat]? {
        guard em >= 2 else { return nil }   // pixels; a flat box would mean dividing by zero
        let box = Quad.spanning(quads.first!, quads.last!)
        let c = box.center, dx = cos(box.angle), dy = sin(box.angle)
        let step = em / 40, rows = 15
        let count = Int(box.length / step), margin = Int(0.45 * 0.4 * em / step) + 2
        guard count > 20 else { return nil }
        // Darkness on a grid: rows across the line, columns along it.
        var grid = [CGFloat](repeating: 0, count: rows * (count + margin * 2))
        let stride = count + margin * 2
        for r in 0..<rows {
            let across = (CGFloat(r) / CGFloat(rows - 1) - 0.5) * 0.9 * em
            for i in 0..<stride {
                let along = (CGFloat(i - margin) - CGFloat(count) / 2) * step
                let x = Int(c.x + dx * along + dy * across), y = Int(c.y + dy * along - dx * across)
                guard x >= 0, y >= 0, x < width, y < height else { continue }
                grid[r * stride + i] = CGFloat(255 - Int(pixels[y * width + x]))
            }
        }
        let scores = (-Self.leanReach...Self.leanReach).map { k -> CGFloat in
            let t = CGFloat(k) * Self.leanStep
            var profile = [CGFloat](), score: CGFloat = 0
            for i in margin..<(margin + count) {
                var total: CGFloat = 0
                for r in 0..<rows {
                    let across = (CGFloat(r) / CGFloat(rows - 1) - 0.5) * 0.9 * em
                    // Nearest sample, never a blend: blending would blur every lean except zero.
                    total += grid[r * stride + i + Int((t * across / step).rounded())]
                }
                profile.append(total)
            }
            // Compare slightly smoothed neighbours, so rounding noise doesn't count as sharpness.
            for i in 4..<profile.count {
                let d = profile[i] + profile[i - 1] - profile[i - 3] - profile[i - 4]
                score += d * d
            }
            return score
        }
        let mean = scores.reduce(0, +) / CGFloat(scores.count)
        return mean > 0 ? scores.map { $0 / mean } : nil
    }

    /// Ink per offset toward the furigana side, relative to the local paper so shadows cancel out.
    private func profile(_ q: Quad, step: CGFloat, reach: Int) -> [CGFloat] {
        var result = [CGFloat](repeating: 0, count: reach * 2 + 1)
        let c = q.center, dx = cos(q.angle), dy = sin(q.angle), samples = 24
        for s in 0..<samples {
            let along = ((CGFloat(s) + 0.5) / CGFloat(samples) - 0.5) * q.length
            let row = (-reach...reach).map { n -> CGFloat in
                let across = CGFloat(n) * step
                let x = Int(c.x + dx * along + dy * across), y = Int(c.y + dy * along - dx * across)
                guard x >= 0, y >= 0, x < width, y < height else { return 255 }
                return CGFloat(pixels[y * width + x])
            }
            let paper = row.sorted()[row.count * 9 / 10]
            for n in row.indices { result[n] += max(0, paper - row[n] - 30) }
        }
        return result
    }
}

private extension Quad {
    func turned(by a: CGFloat) -> Quad {
        let o = center
        func turn(_ p: CGPoint) -> CGPoint {
            let x = p.x - o.x, y = p.y - o.y
            return CGPoint(x: o.x + x * cos(a) - y * sin(a), y: o.y + x * sin(a) + y * cos(a))
        }
        return Quad(topLeft: turn(topLeft), topRight: turn(topRight),
                    bottomRight: turn(bottomRight), bottomLeft: turn(bottomLeft))
    }

    func moved(across d: CGFloat) -> Quad {
        let v = CGPoint(x: sin(angle) * d, y: -cos(angle) * d)
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + v.x, y: p.y + v.y) }
        return Quad(topLeft: move(topLeft), topRight: move(topRight),
                    bottomRight: move(bottomRight), bottomLeft: move(bottomLeft))
    }
}
