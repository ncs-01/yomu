import Foundation

extension Character {
    var isKanji: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x323AF).contains(v)
            || self == "々" || self == "〆" || self == "ヶ"
    }

    /// ASCII and other narrow scripts, plus half-width katakana.
    var isHalfWidth: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return v < 0x1100 || (0xFF61...0xFFDC).contains(v)
    }

    var isKana: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x3041...0x309F).contains(v) || (0x30A1...0x30FF).contains(v) && self != "・"
    }
}

extension String {
    var containsKanji: Bool { contains(where: \.isKanji) }
    var containsJapanese: Bool { contains { $0.isKanji || $0.isKana } }

    /// Katakana → hiragana; everything else (including ー) is left alone.
    var hiragana: String {
        String(String.UnicodeScalarView(unicodeScalars.map {
            (0x30A1...0x30F6).contains($0.value) ? Unicode.Scalar($0.value - 0x60)! : $0
        }))
    }
}

/// Places a word's reading over just its kanji: 食べ物 / たべもの → 食=た, 物=もの.
enum FuriganaAligner {
    struct Segment: Equatable {
        /// Character offsets inside the word.
        let range: Range<Int>
        let reading: String
    }

    static func align(surface: String, reading: String) -> [Segment] {
        guard surface.containsKanji, !reading.isEmpty else { return [] }
        let chars = Array(surface)
        var runs: [(range: Range<Int>, isKanji: Bool)] = []
        for (i, c) in chars.enumerated() {
            if let last = runs.last, last.isKanji == c.isKanji {
                runs[runs.count - 1].range = last.range.lowerBound..<(i + 1)
            } else {
                runs.append((i..<(i + 1), c.isKanji))
            }
        }

        let kana = Array(reading.hiragana)
        guard let parts = match(runs[...], chars: chars, kana: kana[...]) else {
            return [Segment(range: 0..<chars.count, reading: String(kana))]
        }
        return zip(runs, parts).compactMap { run, part in
            run.isKanji ? Segment(range: run.range, reading: part) : nil
        }
    }

    /// Reading of an inflected form, from another reading of its dictionary form: 辛い/からい + 辛く → からく.
    /// Nil if it can't be worked out.
    static func inflect(lemma: String, reading: String, surface: String) -> String? {
        if surface == lemma, align(surface: lemma, reading: reading).isEmpty { return nil }
        if isIrregular(lemma), surface != lemma { return nil }
        let parts = align(surface: lemma, reading: reading)
        // One segment over kana as well means the reading couldn't be split.
        let characters = Array(lemma)
        guard !parts.isEmpty, parts.allSatisfy({ characters[$0.range].allSatisfy(\.isKanji) }) else { return nil }
        return replace(kanjiReadings: parts.map(\.reading), in: surface)
    }

    /// 来る is the one verb whose kanji changes its reading: くる, きた, こない. Not 出来る, where it doesn't.
    static func isIrregular(_ lemma: String) -> Bool {
        lemma.hasSuffix("来る") && !(lemma.dropLast(2).last?.isKanji ?? false)
    }

    /// Puts a reading on each run of kanji and keeps the kana between them.
    static func replace(kanjiReadings: [String], in surface: String) -> String? {
        var parts = kanjiReadings[...], result = "", inKanji = false
        for c in surface {
            if c.isKanji {
                if !inKanji {
                    guard let next = parts.popFirst() else { return nil }
                    result += next
                }
            } else {
                result.append(c)
            }
            inKanji = c.isKanji
        }
        return parts.isEmpty ? result.hiragana : nil
    }

    /// Kana runs must match literally; each kanji run takes at least one kana per character if it can.
    private static func match(_ runs: ArraySlice<(range: Range<Int>, isKanji: Bool)>,
                              chars: [Character], kana: ArraySlice<Character>) -> [String]? {
        guard let run = runs.first else { return kana.isEmpty ? [] : nil }
        let rest = runs.dropFirst()
        if !run.isKanji {
            let literal = Array(String(chars[run.range]).hiragana)
            guard kana.starts(with: literal),
                  let tail = match(rest, chars: chars, kana: kana.dropFirst(literal.count)) else { return nil }
            return [String(literal)] + tail
        }
        guard !kana.isEmpty else { return nil }
        let preferred = min(run.range.count, kana.count)
        for length in Array(preferred...kana.count) + Array(1..<max(preferred, 1)) {
            if let tail = match(rest, chars: chars, kana: kana.dropFirst(length)) {
                return [String(kana.prefix(length))] + tail
            }
        }
        return nil
    }
}
