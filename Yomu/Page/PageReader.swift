import CoreGraphics
import CoreText
import Foundation
import Vision

/// Image in, positioned words out. Everything runs on device.
enum PageReader {
    static func read(_ image: CGImage) async throws -> [PageWord] {
        async let ink = InkAligner(image)   // alongside recognition, which takes far longer
        var lines = PageLayout.removingPrintedRuby(try await recognize(image))
        var slant: (CGPoint) -> CGFloat = { _ in 0 }
        if let aligner = await ink {
            lines = lines.map(aligner.aligned)
            slant = aligner.slant(of: lines)
        }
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
