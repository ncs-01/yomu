import CoreGraphics
import CoreText
import Foundation
import Vision

/// Image in, positioned words out. Everything runs on device.
enum PageReader {
    /// The recognised print, before any language work, so readings can be redone without a new look at the photo.
    struct Print: Sendable {
        var lines: [TextLine]
        /// Lean of the print, by place.
        var slant: @Sendable (CGPoint) -> CGFloat = { _ in 0 }
    }

    struct Reading {
        let print: Print
        let words: [PageWord]
    }

    static func read(_ image: CGImage) async throws -> [PageWord] {
        await words(in: try await print(in: image))
    }

    static func print(in image: CGImage) async throws -> Print {
        async let ink = InkAligner(image)   // alongside recognition, which takes far longer
        let lines = PageLayout.removingPrintedRuby(try await recognize(image))
        return settled(lines, ink: await ink)
    }

    /// Reads the page again, a few lines at a time. Vision shrinks whatever it is given to a fixed
    /// size, so on a whole page small, dense kanji lose their strokes; a strip keeps them.
    static func reread(_ image: CGImage, _ first: Print) async throws -> Print {
        async let ink = InkAligner(image)
        let strips = PageLayout.strips(first.lines)
        let page = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let lines = try await withThrowingTaskGroup(of: (Int, [TextLine]).self) { group in
            for (n, strip) in strips.enumerated() {
                group.addTask {
                    // One unreadable strip mustn't cost the others their second look.
                    @Sendable func look(at area: CGRect) async -> [TextLine] {
                        let area = area.intersection(page).integral
                        guard !area.isEmpty, let crop = image.cropping(to: area) else { return [] }
                        return ((try? await recognize(crop)) ?? []).map { $0.moved(by: area.origin) }
                    }
                    let area = PageLayout.area(of: strip)
                    if let (first, second) = PageLayout.halves(of: strip) {
                        async let start = look(at: first)
                        async let end = look(at: second)
                        if let joined = PageLayout.joined(strip, starts: await start, ends: await end) {
                            return (n, PageLayout.improved(strip, with: joined))
                        }
                    }
                    try Task.checkCancellation()
                    return (n, PageLayout.improved(strip, with: await look(at: area)))
                }
            }
            var result = strips
            for try await (n, strip) in group { result[n] = strip }
            return result.flatMap { $0 }
        }
        let checked = await MisreadFixer.settle(first.lines, lines) { await TextAnalyzer.shared.strain(of: $0) }
        return settled(checked, ink: await ink)
    }

    private static func settled(_ lines: [TextLine], ink: InkAligner?) -> Print {
        guard let ink else { return Print(lines: lines) }
        let aligned = lines.map(ink.aligned)
        return Print(lines: aligned, slant: ink.slant(of: aligned))
    }

    static func words(in print: Print) async -> [PageWord] {
        let (lines, slant) = (print.lines, print.slant)
        var words: [PageWord] = []
        for paragraph in PageLayout.paragraphs(lines) {
            let text = paragraph.map(\.text).joined()
            guard text.containsJapanese else { continue }
            let analyzed = await TextAnalyzer.shared.words(in: text)
            words += PageLayout.words(paragraph: paragraph, analyzed: analyzed, firstID: words.count)
        }
        PageLayout.measureRoom(&words, lines: lines)
        for w in words.indices {
            for r in words[w].ruby.indices { words[w].ruby[r].slant = slant(words[w].ruby[r].quad.center) }
        }
        return words
    }

    /// Uses the iOS 26 document request because VNRecognizeTextRequest finds nothing in vertical Japanese.
    static func recognize(_ image: CGImage) async throws -> [TextLine] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "ja-JP")]
        request.textRecognitionOptions.useLanguageCorrection = true
        let size = CGSize(width: image.width, height: image.height)
        func pixel(_ p: NormalizedPoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
        }

        return try await request.perform(on: image).flatMap(\.document.text.lines).compactMap { line in
            guard let candidate = line.topCandidates(1).first else { return nil }
            let text = candidate.string
            var characters: [Character] = [], quads: [Quad] = []
            for i in text.indices where !text[i].isWhitespace {
                guard let box = candidate.boundingBox(for: i..<text.index(after: i)) else { continue }
                let quad = Quad(topLeft: pixel(box.topLeft), topRight: pixel(box.topRight),
                                bottomRight: pixel(box.bottomRight), bottomLeft: pixel(box.bottomLeft))
                guard quad.length >= 1, quad.thickness >= 1 else { continue }
                characters.append(text[i])
                quads.append(quad)
            }
            return characters.isEmpty ? nil : TextLine(characters: characters, quads: quads)
        }
    }

    /// Loads every model and dictionary, so the first page is as quick as the rest. It has to be real
    /// text: on a blank image Vision stops before loading its recognition models.
    static func warmUp() async {
        guard let context = CGContext(data: nil, width: 640, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 160))
        let font = CTFontCreateWithName("HiraMinProN-W3" as CFString, 56, nil)
        let text = NSAttributedString(string: "本を読む準備", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.textPosition = CGPoint(x: 40, y: 55)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        async let language: Void = TextAnalyzer.shared.warmUp()
        if let image = context.makeImage() { _ = try? await recognize(image) }
        await language
    }
}
