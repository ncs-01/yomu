import CoreImage
import SwiftData
import XCTest
import simd
@testable import Yomu

final class AlignerTests: XCTestCase {
    private func align(_ s: String, _ r: String) -> [String] {
        FuriganaAligner.align(surface: s, reading: r).map { "\($0.range.lowerBound)-\($0.range.upperBound):\($0.reading)" }
    }
    func testAlignment() {
        XCTAssertEqual(align("猫", "ねこ"), ["0-1:ねこ"])
        XCTAssertEqual(align("食べ物", "たべもの"), ["0-1:た", "2-3:もの"])
        XCTAssertEqual(align("お茶", "オチャ"), ["1-2:ちゃ"])
        XCTAssertEqual(align("時々", "ときどき"), ["0-2:ときどき"])
        XCTAssertEqual(align("聞き手", "ききて"), ["0-1:き", "2-3:て"])
        XCTAssertEqual(align("ねこ", "ねこ"), [])
        XCTAssertEqual(align("猫", ""), [])
    }
}

final class AnalyzerTests: XCTestCase {
    func testReadingsAndLemmas() async {
        let words = await TextAnalyzer.shared.words(in: "猫が静かに泣いていた。")
        let cry = words.first { $0.surface == "泣い" }
        XCTAssertEqual(words.first?.reading, "ねこ")
        XCTAssertEqual(cry?.lemma, "泣く")
        XCTAssertEqual(cry?.reading, "ない")
        XCTAssertEqual(words.map(\.range).map(\.lowerBound), words.map(\.range).map(\.lowerBound).sorted())
    }
    func testCompoundUsesDictionaryReading() async {
        let words = await TextAnalyzer.shared.words(in: "教育に特化した学校")
        XCTAssertEqual(words.first { $0.surface == "特化" }?.reading, "とっか")
    }
    /// Analyzes a sentence, then looks up one of its words the way a tap does.
    private func tap(_ surface: String, in text: String) async -> (word: AnalyzedWord?, entries: [DictionaryEntry]) {
        guard let w = await TextAnalyzer.shared.words(in: text).first(where: { $0.surface == surface }) else { return (nil, []) }
        return (w, await TextAnalyzer.shared.lookup(lemma: w.lemma, surface: w.surface, reading: w.reading, wordClass: w.wordClass))
    }
    func testCommonCompoundReadings() async {
        let words = await TextAnalyzer.shared.words(in: "一人の男が二人の日本人を見た。")
        for (surface, reading) in ["一人": "ひとり", "二人": "ふたり", "日本人": "にほんじん"] {
            XCTAssertEqual(words.first { $0.surface == surface }?.reading, reading)
        }
    }
    func testEverydayReadingsAreLeftAlone() async {
        for (surface, reading) in ["今日": "きょう", "私": "わたし", "上手": "じょうず", "日本": "にほん"] {
            let words = await TextAnalyzer.shared.words(in: "\(surface)は")
            XCTAssertEqual(words.first?.reading, reading)
        }
    }
    func testInflectedWordKeepsItsReading() async {
        for (surface, reading, expected) in [("辛く", "つらく", "つらい"), ("辛く", "からく", "からい"),
                                             ("入っ", "いっ", "いる"), ("入っ", "はいっ", "はいる"),
                                             ("開い", "ひらい", "ひらく"), ("開い", "あい", "あく")] {
            let lemma = ["辛く": "辛い", "入っ": "入る", "開い": "開く"][surface]!
            let entries = await TextAnalyzer.shared.lookup(lemma: lemma, surface: surface, reading: reading,
                                                           wordClass: surface == "辛く" ? .adjective : .verb)
            XCTAssertEqual(entries.first?.reading, expected, reading)
        }
    }
    func testGrammarWords() async {
        for (surface, text, label) in [("は", "猫は寝る", "particle"), ("も", "猫も寝る", "particle"),
                                       ("の", "猫の耳", "particle"), ("て", "本を見て笑う", "conjunction"),
                                       ("た", "本を見た。", "auxiliary verb"), ("いる", "町に住んでいる。", "auxiliary verb"),
                                       ("いる", "庭に猫がいる。", "auxiliary verb")] {
            let result = await tap(surface, in: text)
            XCTAssertEqual(result.entries.first?.senses.flatMap(\.pos).contains(label), true,
                           "\(surface) in \(text): \(result.entries.first?.senses.first?.gloss ?? [])")
        }
    }
    func testDefinitions() async {
        let cat = await TextAnalyzer.shared.lookup(lemma: "猫", surface: "猫", reading: "ねこ")
        XCTAssertEqual(cat.first?.senses.first?.gloss.first?.hasPrefix("cat"), true)
        let cry = await TextAnalyzer.shared.lookup(lemma: "泣く", surface: "泣い", reading: "ない")
        XCTAssertEqual(cry.first?.reading, "なく")
        let none = await TextAnalyzer.shared.lookup(lemma: "ぬぬぬぬ", surface: "ぬぬぬぬ", reading: "")
        XCTAssertTrue(none.isEmpty)
    }
}

final class LayoutTests: XCTestCase {
    private func column(_ text: String, x: CGFloat, y: CGFloat = 100, size: CGFloat = 50) -> TextLine {
        TextLine(characters: Array(text), quads: text.indices.enumerated().map { n, _ in
            let top = y + CGFloat(n) * size
            return Quad(topLeft: .init(x: x + size, y: top), topRight: .init(x: x + size, y: top + size),
                        bottomRight: .init(x: x, y: top + size), bottomLeft: .init(x: x, y: top))
        })
    }
    func testWrappedWordIsSplitAcrossColumns() {
        let lines = [column("これは人", x: 500), column("間です。", x: 400)]
        XCTAssertEqual(PageLayout.paragraphs(lines).count, 1)
        let word = PageLayout.words(paragraph: lines, analyzed: [
            AnalyzedWord(range: 3..<5, surface: "人間", lemma: "人間", reading: "にんげん")], firstID: 0)[0]
        XCTAssertEqual(word.boxes.count, 2)
        XCTAssertEqual(word.ruby.map(\.text), ["にん", "げん"])
        XCTAssertEqual(word.sentence, "これは人間です。")
    }
    func testSpaceBetweenReadings() {
        let lines = [column("時々我々を捕", x: 500)]
        var words = PageLayout.words(paragraph: lines, analyzed: [
            AnalyzedWord(range: 0..<2, surface: "時々", lemma: "時々", reading: "ときどき"),
            AnalyzedWord(range: 2..<4, surface: "我々", lemma: "我々", reading: "われわれ"),
            AnalyzedWord(range: 5..<6, surface: "捕", lemma: "捕", reading: "と")], firstID: 0)
        PageLayout.measureRoom(&words, lines: lines)
        let ruby = words.flatMap(\.ruby)
        XCTAssertEqual(ruby.map(\.spaceAfter), [0, 50, .infinity])
        for size in [0.4, 0.65, 1.0] {
            let g = ruby.map { RubyGeometry($0, size: size, scale: 0.4) }
            XCTAssertLessThan(g[0].center.y + g[0].width / 2, g[1].center.y - g[1].width / 2)
        }
    }
    func testMixedWidthLineStaysInParagraph() {
        func row(_ text: String, y: CGFloat) -> TextLine {
            var x: CGFloat = 100
            return TextLine(characters: Array(text), quads: text.map { c in
                let width: CGFloat = c.isASCII ? 25 : 50
                defer { x += width }
                return Quad(topLeft: .init(x: x, y: y), topRight: .init(x: x + width, y: y),
                            bottomRight: .init(x: x + width, y: y + 50), bottomLeft: .init(x: x, y: y + 50))
            })
        }
        let lines = [row("2024/12/25 iPhone16とMacBookを持つ人", y: 100), row("間がここにいるという話", y: 200)]
        XCTAssertEqual(lines[0].pitch, 50)
        XCTAssertEqual(PageLayout.paragraphs(lines).count, 1)
    }
    func testIndentStartsParagraph() {
        XCTAssertEqual(PageLayout.paragraphs([column("終わった。", x: 500), column("次の話は", x: 400, y: 150)]).count, 2)
    }
    func testPrintedRubyIsDropped() {
        let lines = [column("ねこ", x: 550, size: 22), column("猫がいる", x: 500)]
        XCTAssertEqual(PageLayout.removingPrintedRuby(lines).map(\.text), ["猫がいる"])
    }
    func testSentence() {
        XCTAssertEqual(PageLayout.sentence(in: Array("一つ。二つ目！三つ"), around: 3..<5), "二つ目！")
    }
}

/// OCR through to positioned furigana, on rendered pages.
final class PageReaderTests: XCTestCase {
    func testVertical() async throws { try await check(vertical: true) }
    func testHorizontal() async throws { try await check(vertical: false) }

    /// 細｜かい and 細か｜い, split by a line end, still read as one word.
    func testWordSplitAcrossLines() async throws {
        let lead = "彼はいつも静かな机に向かって古い本を読みながら色々な事を"
        for (vertical, length) in [(true, 23), (true, 24), (false, 14), (false, 15)] {
            let text = lead.prefix(length) + "細かい字で書いていた。それは誰にも読めないものだった。"
            let words = try await PageReader.read(try XCTUnwrap(SamplePage.render(vertical: vertical, text: String(text))))
            let word = try XCTUnwrap(words.first { $0.surface == "細かい" }, "vertical \(vertical), \(length)")
            XCTAssertEqual(word.boxes.count, 2)
            XCTAssertEqual(word.reading, "こまかい")
            XCTAssertEqual(word.ruby.map(\.text), ["こま"])
        }
    }

    /// At every size and spacing, furigana sits on blank paper: judged by pixels, not OCR boxes.
    func testRubyNeverCoversPrintVertical() async throws { try await checkBlank(vertical: true, tilt: 0) }
    func testRubyNeverCoversPrintHorizontal() async throws { try await checkBlank(vertical: false, tilt: 0) }
    func testRubyNeverCoversPrintTilted() async throws { try await checkBlank(vertical: true, tilt: 0.035) }
    func testRubyNeverCoversPrintAngledVertical() async throws { try await checkBlank(vertical: true, tilt: 0, angled: true) }
    func testRubyNeverCoversPrintAngledHorizontal() async throws { try await checkBlank(vertical: false, tilt: 0, angled: true) }

    /// Furigana runs along, and leans with, the print; compared with the known geometry of the shot.
    func testFuriganaMatchesAngleOfPrint() async throws {
        let square = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        for vertical in [true, false] {
            for corners in [square, SamplePage.angled] {
                let flat = try XCTUnwrap(SamplePage.render(vertical: vertical))
                let image = try XCTUnwrap(SamplePage.warped(flat, to: corners))
                let size = CGSize(width: image.width, height: image.height)
                let ruby = try await PageReader.read(image).flatMap(\.ruby)
                XCTAssertGreaterThan(ruby.count, 20)
                var turns: [Double] = [], leans: [Double] = []
                for r in ruby {
                    let (across, down) = Self.pageAxes(at: r.quad.center, corners: corners, size: size)
                    let m = RubyGeometry(r, size: 0.65, scale: 1).transform
                    func off(_ a: Double, _ b: Double) -> Double { abs(remainder(a - b, 2 * .pi)) * 180 / .pi }
                    // In the layer +x runs along the text and +y points back toward the kanji.
                    turns.append(off(atan2(m.b, m.a), vertical ? down : across))
                    leans.append(off(atan2(m.d, m.c), vertical ? across + .pi : down))
                }
                turns.sort(); leans.sort()
                XCTAssertLessThan(turns[turns.count / 2], 0.5)
                XCTAssertLessThan(turns.last!, 2)
                XCTAssertLessThan(leans[leans.count / 2], 2.5, "vertical \(vertical)")   // the shot leans up to 12°
                XCTAssertLessThan(leans.last!, 5, "vertical \(vertical)")
            }
        }
    }

    /// Directions of the page's own axes at a point in the photo.
    private static func pageAxes(at target: CGPoint, corners: [CGPoint], size: CGSize) -> (across: Double, down: Double) {
        let q = corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let d1 = CGPoint(x: q[1].x - q[2].x, y: q[1].y - q[2].y), d2 = CGPoint(x: q[3].x - q[2].x, y: q[3].y - q[2].y)
        let d3 = CGPoint(x: q[0].x - q[1].x + q[2].x - q[3].x, y: q[0].y - q[1].y + q[2].y - q[3].y)
        let den = d1.x * d2.y - d2.x * d1.y
        let g = (d3.x * d2.y - d2.x * d3.y) / den, h = (d1.x * d3.y - d3.x * d1.y) / den
        func map(_ u: Double, _ v: Double) -> CGPoint {
            let w = g * u + h * v + 1
            return CGPoint(x: ((q[1].x - q[0].x + g * q[1].x) * u + (q[3].x - q[0].x + h * q[3].x) * v + q[0].x) / w,
                           y: ((q[1].y - q[0].y + g * q[1].y) * u + (q[3].y - q[0].y + h * q[3].y) * v + q[0].y) / w)
        }
        var u = 0.5, v = 0.5
        let e = 1e-4
        for step in 0...20 {
            let o = map(u, v), a = map(u + e, v), b = map(u, v + e)
            let (ax, ay, bx, by) = (a.x - o.x, a.y - o.y, b.x - o.x, b.y - o.y)
            if step == 20 { return (atan2(ay, ax), atan2(by, bx)) }
            let det = ax * by - bx * ay, tx = target.x - o.x, ty = target.y - o.y
            u += (tx * by - bx * ty) / det * e
            v += (ax * ty - ay * tx) / det * e
        }
        return (0, 0)
    }

    private func checkBlank(vertical: Bool, tilt: CGFloat, angled: Bool = false) async throws {
        for spacing in [48.0, 26] {
            let flat = try XCTUnwrap(SamplePage.render(vertical: vertical, lineSpacing: spacing))
            let page = angled ? try XCTUnwrap(SamplePage.warped(flat, to: SamplePage.angled)) : flat
            let w = page.width, h = page.height
            var gray = [UInt8](repeating: 0, count: w * h)
            let image: CGImage = try gray.withUnsafeMutableBytes { bytes in
                let c = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                c.setFillColor(gray: 0.94, alpha: 1)
                c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
                c.rotate(by: tilt)
                c.draw(page, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                return try XCTUnwrap(c.makeImage())
            }
            let ruby = try await PageReader.read(image).flatMap(\.ruby)
            XCTAssertGreaterThan(ruby.count, 15)
            for size in [0.4, 0.65, 1.0] {
                for r in ruby {
                    let g = RubyGeometry(r, size: size, scale: 1), m = g.transform
                    var dark = 0, total = 0
                    for u in stride(from: -g.width / 2, through: g.width / 2, by: 2) {
                        for v in stride(from: -g.fontSize / 2, through: g.fontSize / 2, by: 2) {
                            let x = Int(g.center.x + m.a * u + m.c * v), y = Int(g.center.y + m.b * u + m.d * v)
                            guard x >= 0, y >= 0, x < w, y < h else { continue }
                            total += 1
                            if gray[y * w + x] < 120 { dark += 1 }
                        }
                    }
                    XCTAssertLessThan(Double(dark) / Double(max(total, 1)), 0.02, "\(r.text) size \(size) spacing \(spacing)")
                }
            }
        }
    }

    /// A box without thickness must not crash the lean estimate.
    func testFlatBoxIsIgnored() throws {
        let aligner = try XCTUnwrap(InkAligner(try XCTUnwrap(SamplePage.render(vertical: false))))
        let quads = (0..<8).map { i -> Quad in
            let a = CGPoint(x: 100 + i * 40, y: 200), b = CGPoint(x: 140 + i * 40, y: 200)
            return Quad(topLeft: a, topRight: b, bottomRight: b, bottomLeft: a)
        }
        let line = aligner.aligned(TextLine(characters: Array("吾輩は猫である。"), quads: quads))
        XCTAssertEqual(aligner.slant(of: [line])(.zero), 0)
    }

    private actor FakeReadings {
        private(set) var count = 0
        func next() -> Int { count += 1; return count }
    }

    /// Two bad readings in a row leave the furigana up; a third takes it down.
    func testLiveOverlaySurvivesBadReadings() async throws {
        struct Unreadable: Error {}
        let page = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016))
        let words = try await PageReader.read(try XCTUnwrap(SamplePage.render(vertical: true)))
        let frame = try XCTUnwrap(SamplePage.frame(of: page, corners: SamplePage.handheld(0), context: CIContext()))
        let calls = FakeReadings()
        let reader = LiveReader { _ in
            switch await calls.next() {
            case 1, 4: return words
            case 2: throw Unreadable()
            default: return []
            }
        }
        var wasShown = false, readingsWhenGone: Int?
        let deadline = ContinuousClock.now + .seconds(20)
        while readingsWhenGone == nil, ContinuousClock.now < deadline {
            let overlay = await reader.process(frame)
            if overlay != nil { wasShown = true } else if wasShown { readingsWhenGone = await calls.count }
            try await Task.sleep(for: .milliseconds(33))
        }
        XCTAssertEqual(readingsWhenGone, 7)
    }

    /// Moving to another page hides the old furigana and reads the new page at once, not when the old
    /// reading happens to expire.
    func testLiveReadsNewPageAtOnce() async throws {
        let context = CIContext(), corners = SamplePage.handheld(0)
        let text = String(repeating: "昨日は友達と映画を見に行った。帰りに駅前の店で夕食を食べ、電車で家に帰った。", count: 4)
        let first = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016))
        let second = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016, text: text))
        let words = try await PageReader.read(first)
        let before = try XCTUnwrap(SamplePage.frame(of: first, corners: corners, context: context))
        let after = try XCTUnwrap(SamplePage.frame(of: second, corners: corners, context: context))
        let calls = FakeReadings()
        let reader = LiveReader { _ in _ = await calls.next(); return words }
        func show(_ frame: LiveFrame, times: Int) async throws -> [Int?] {
            var ids: [Int?] = []
            for _ in 0..<times {
                ids.append(await reader.process(frame)?.id)
                try await Task.sleep(for: .milliseconds(20))
            }
            return ids
        }
        let shown = try await show(before, times: 10)
        XCTAssertEqual(shown.last, 1)
        let next = try await show(after, times: 10)
        XCTAssertFalse(next.dropFirst(2).contains(1), "old furigana left on the new page")
        XCTAssertEqual(next.last, 2)
        let count = await calls.count
        XCTAssertEqual(count, 2)
    }

    func testOverlapOnlyWhenAllowed() {
        let quad = Quad(topLeft: .zero, topRight: CGPoint(x: 80, y: 0), bottomRight: CGPoint(x: 80, y: 40), bottomLeft: CGPoint(x: 0, y: 40))
        let ruby = PageWord.Ruby(text: "かな", quad: quad, em: 40, room: 10)
        XCTAssertLessThanOrEqual(RubyGeometry(ruby, size: 1, scale: 1).fontSize, 10)
        XCTAssertEqual(RubyGeometry(ruby, size: 1, scale: 1, allowsOverlap: true).fontSize, 40)
    }

    /// A new reading of the same page mustn't resize furigana that is already showing, unless the space
    /// between the lines turns out to be clearly smaller.
    func testRereadingKeepsSizes() async throws {
        let page = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016))
        let words = try await PageReader.read(page)
        func measured(_ factor: CGFloat) -> [PageWord] {
            var result = words
            for w in result.indices { for r in result[w].ruby.indices { result[w].ruby[r].room *= factor } }
            return result
        }
        func sizes(_ words: [PageWord]) -> [CGFloat] {
            words.flatMap(\.ruby).map { RubyGeometry($0, size: 1, scale: 1, minimum: 0).fontSize }
        }
        for (factor, isKept) in [(1.15, true), (0.88, true), (0.5, false)] {
            var again = measured(factor)
            let fresh = sizes(again)
            PageLayout.keepSizes(of: words, in: &again) { $0 }
            for (a, b) in zip(sizes(again), isKept ? sizes(words) : fresh) { XCTAssertEqual(a, b, accuracy: 0.01) }
        }
    }

    /// An empty desk isn't worth reading; a page of text is.
    func testBlankViewIsRecognised() throws {
        let context = CIContext(), page = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016))
        let empty = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016, text: "　"))
        for (image, isBlank) in [(page, false), (empty, true)] {
            let frame = try XCTUnwrap(SamplePage.frame(of: image, corners: SamplePage.handheld(0), context: context))
            XCTAssertEqual(Thumbnail(frame.buffer, context: context).isBlank, isBlank)
        }
    }

    /// With no earlier frame to compare, the phone may still be moving, so nothing is read yet.
    func testLiveWaitsUntilSteady() async throws {
        let page = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016))
        let frame = try XCTUnwrap(SamplePage.frame(of: page, corners: SamplePage.handheld(0), context: CIContext()))
        let calls = FakeReadings()
        let reader = LiveReader { _ in _ = await calls.next(); return [] }
        for expected in [0, 1] {
            _ = await reader.process(frame)
            try await Task.sleep(for: .milliseconds(200))
            let count = await calls.count
            XCTAssertEqual(count, expected)
        }
    }

    /// Live furigana stays on its word while the page moves under it, including during a slow read.
    func testLiveOverlayFollowsPage() async throws {
        let page = try XCTUnwrap(SamplePage.render(vertical: true, width: 1512, height: 2016))
        let size = CGSize(width: page.width, height: page.height)
        /// Words that occur once, so there's no doubt which is which.
        func centers(_ words: [PageWord]) -> [String: CGPoint] {
            Dictionary(grouping: words.filter { $0.isKanjiWord && $0.boxes.count == 1 }, by: \.surface)
                .compactMapValues { $0.count == 1 ? $0[0].ruby[0].quad.center : nil }
        }
        let printed = centers(try await PageReader.read(page))
        XCTAssertGreaterThan(printed.count, 8)
        let reader = LiveReader(), context = CIContext()
        var errors: [Double] = [], readings = Set<Int>()
        for n in 0..<150 {
            let corners = SamplePage.handheld(Double(n) / 30)
            let frame = try XCTUnwrap(SamplePage.frame(of: page, corners: corners, context: context))
            let next = ContinuousClock.now + .milliseconds(33)
            if let overlay = await reader.process(frame) {
                readings.insert(overlay.id)
                for (surface, q) in centers(overlay.words) {
                    guard let p = printed[surface] else { continue }
                    let truth = Self.project(CGPoint(x: p.x / size.width, y: p.y / size.height), corners)
                    let m = overlay.motion * SIMD3(q.x / size.width, q.y / size.height, 1)
                    errors.append(hypot(m.x / m.z - truth.x, (m.y / m.z - truth.y) * 4 / 3))
                }
            }
            try await Task.sleep(until: next)
        }
        errors.sort()
        XCTAssertGreaterThan(errors.count, 500)
        XCTAssertGreaterThan(readings.count, 1)
        print("LIVE readings", readings.count, "median", errors[errors.count / 2], "max", errors.last!)
        XCTAssertLessThan(errors[errors.count / 2], 0.005)   // of the frame's width; a character is about 0.035
        XCTAssertLessThan(errors.last!, 0.015)
    }

    static func project(_ p: CGPoint, _ q: [CGPoint]) -> CGPoint {
        let d1 = CGPoint(x: q[1].x - q[2].x, y: q[1].y - q[2].y), d2 = CGPoint(x: q[3].x - q[2].x, y: q[3].y - q[2].y)
        let d3 = CGPoint(x: q[0].x - q[1].x + q[2].x - q[3].x, y: q[0].y - q[1].y + q[2].y - q[3].y)
        let den = d1.x * d2.y - d2.x * d1.y
        let g = (d3.x * d2.y - d2.x * d3.y) / den, h = (d1.x * d3.y - d3.x * d1.y) / den, w = g * p.x + h * p.y + 1
        return CGPoint(x: ((q[1].x - q[0].x + g * q[1].x) * p.x + (q[3].x - q[0].x + h * q[3].x) * p.y + q[0].x) / w,
                       y: ((q[1].y - q[0].y + g * q[1].y) * p.x + (q[3].y - q[0].y + h * q[3].y) * p.y + q[0].y) / w)
    }

    private func check(vertical: Bool) async throws {
        let words = try await PageReader.read(try XCTUnwrap(SamplePage.render(vertical: vertical)))
        let readings = Dictionary(words.map { ($0.surface, $0.reading) }, uniquingKeysWith: { a, _ in a })
        for (surface, reading) in ["猫": "ねこ", "名前": "なまえ", "人間": "にんげん", "記憶": "きおく", "書生": "しょせい", "種族": "しゅぞく"] {
            XCTAssertEqual(readings[surface], reading, surface)
        }
        let cat = try XCTUnwrap(words.first { $0.surface == "猫" })
        XCTAssertEqual(cat.sentence, "吾輩は猫である。")
        XCTAssertEqual(cat.ruby.first?.quad.isVertical, vertical)
    }
}

final class SavedWordTests: XCTestCase {
    func testReviewSchedule() {
        let word = SavedWord(term: "猫", reading: "ねこ", meaning: "cat", sentence: "")
        let day = 86_400.0, start = word.dueAt
        word.review(remembered: true, now: start); XCTAssertEqual(word.dueAt, start + day)
        // Practising again before it is due changes nothing.
        word.review(remembered: true, now: start); XCTAssertEqual(word.dueAt, start + day)
        XCTAssertEqual(word.streak, 1)
        word.review(remembered: true, now: start + day); XCTAssertEqual(word.dueAt, start + 4 * day)
        word.review(remembered: false, now: start + 2 * day); XCTAssertEqual(word.dueAt, start + 2 * day)
        XCTAssertEqual(word.streak, 0)
    }
}

@MainActor
final class KnownWordTests: XCTestCase {
    private func word(_ surface: String, _ lemma: String, _ reading: String) -> PageWord {
        PageWord(id: 0, surface: surface, lemma: lemma, reading: reading, sentence: "", boxes: [], ruby: [])
    }

    func testKeyFollowsTheWordNotItsInflection() {
        XCTAssertEqual(word("泣い", "泣く", "ない").knownKey, word("泣く", "泣く", "なく").knownKey)
        XCTAssertNotEqual(word("角", "角", "かど").knownKey, word("角", "角", "つの").knownKey)
        XCTAssertNotEqual(word("辛く", "辛い", "つらく").knownKey, word("辛く", "辛い", "からく").knownKey)
        XCTAssertEqual(word("泣い", "泣く", "ない").lemmaReading, "なく")
        XCTAssertEqual(word("食べ始め", "食べ始める", "たべはじめ").lemmaReading, "たべはじめる")
    }

    /// Checked off on one page → no test there, a test on the next, none after forgetting it.
    func testKnownAcrossPages() async throws {
        let container = try ModelContainer(for: SavedWord.self, KnownWord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let image = try XCTUnwrap(SamplePage.render(vertical: true))
        func open() async throws -> (PageSession, PageWord) {
            let page = PageSession(image: image)
            await page.read(knownFrom: context)
            return (page, try XCTUnwrap(page.kanjiWords.first { $0.lemma == "人間" }))
        }
        let (first, a) = try await open()
        first.setKnown(true, a, in: context)
        XCTAssertTrue(first.isKnown(a))
        XCTAssertFalse(first.isTest(a))
        XCTAssertEqual(first.knownIDs.count, 2)   // 人間 appears twice on the page

        let (second, b) = try await open()
        XCTAssertTrue(second.isTest(b))
        second.endTest(b)
        second.confirm(b, in: context)
        XCTAssertFalse(second.isTest(b))
        XCTAssertTrue(second.isKnown(b))

        let (third, c) = try await open()
        XCTAssertTrue(third.isKnown(c))
        XCTAssertFalse(third.isTest(c))   // confirmed a moment ago
        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<KnownWord>()).first)
        XCTAssertTrue(stored.isDue(at: stored.confirmedAt + 86_400))
        third.setKnown(false, c, in: context)
        let (fourth, d) = try await open()
        XCTAssertFalse(fourth.isKnown(d))
    }

    /// Updating the app must not lose words saved before this feature existed.
    func testOldSavedWordsSurvive() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).store")
        try {
            let old = try ModelContainer(for: SavedWord.self, configurations: ModelConfiguration(url: url))
            let context = ModelContext(old)
            context.insert(SavedWord(term: "猫", reading: "ねこ", meaning: "cat", sentence: ""))
            try context.save()
        }()
        let new = try ModelContainer(for: SavedWord.self, KnownWord.self, configurations: ModelConfiguration(url: url))
        XCTAssertEqual(try ModelContext(new).fetch(FetchDescriptor<SavedWord>()).map(\.term), ["猫"])
    }
}
