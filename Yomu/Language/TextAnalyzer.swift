import Foundation
import Mecab_Swift

struct AnalyzedWord: Equatable, Sendable {
    /// Character offsets into the analyzed text.
    let range: Range<Int>
    let surface: String
    /// Form to look up: 泣い → 泣く.
    let lemma: String
    /// Hiragana reading of the surface, empty if unknown.
    let reading: String
    var wordClass = WordClass.other
}

/// Splits text into words with readings (MeCab + IPADic) and looks words up (JMdict).
actor TextAnalyzer {
    static let shared = TextAnalyzer()

    private lazy var tokenizer = try? Tokenizer(dictionary: TaggedIPADic())
    private lazy var dictionary = DictionaryStore()

    /// Loads both dictionaries so the first capture doesn't pay for it.
    func warmUp() {
        for word in words(in: "日本語の本を読む準備") {
            _ = lookup(lemma: word.lemma, surface: word.surface, reading: word.reading, wordClass: word.wordClass)
        }
    }

    func lookup(lemma: String, surface: String, reading: String, wordClass: WordClass = .other) -> [DictionaryEntry] {
        guard let dictionary else { return [] }
        let entries = dictionary.lookup(lemma, surface: surface, reading: reading, wordClass: wordClass)
        if !entries.isEmpty || lemma == surface { return entries }
        return dictionary.lookup(surface, surface: surface, reading: reading, wordClass: wordClass)
    }

    func words(in text: String) -> [AnalyzedWord] {
        let tokens = tokenize(text)
        var result: [AnalyzedWord] = []
        var i = 0
        while i < tokens.count {
            if let (word, used) = compound(in: tokens, at: i) {
                result.append(word)
                i += used
            } else {
                let t = tokens[i]
                if t.surface.containsJapanese { result.append(word(from: t)) }
                i += 1
            }
        }
        return result
    }

    // MARK: - Tokens

    private struct Token {
        let range: Range<Int>
        let surface: String
        let lemma: String
        let reading: String
        let wordClass: WordClass
        let canCompound: Bool
    }

    private func tokenize(_ text: String) -> [Token] {
        guard let tokenizer else { return [] }
        var cursor = text.startIndex, offset = 0
        return tokenizer.tokenize(text: text, transliteration: .katakana).compactMap { a in
            guard a.range.lowerBound >= cursor, !a.base.isEmpty else { return nil }
            let start = offset + text.distance(from: cursor, to: a.range.lowerBound)
            let end = start + text.distance(from: a.range.lowerBound, to: a.range.upperBound)
            (cursor, offset) = (a.range.upperBound, end)

            let surface = String(text[a.range])
            // For unknown words MeCab echoes the surface (or "*") instead of a reading.
            let reading = a.reading.hiragana
            let known = !reading.isEmpty && reading.allSatisfy(\.isKana)
            let lemma = a.dictionaryForm.isEmpty || a.dictionaryForm == "*" ? surface : a.dictionaryForm
            let wordClass = WordClass(a.partOfSpeech)
            // 食べ始める ends in a helper verb, so auxiliaries written in kanji may join too.
            let compoundable = switch wordClass {
            case .noun, .verb, .prefix, .adverb, .adjective: true
            case .auxiliary: surface.containsKanji
            case .particle, .other: false
            }
            return Token(range: start..<end, surface: surface, lemma: lemma,
                         reading: known ? reading : "",
                         wordClass: wordClass,
                         canCompound: compoundable && surface.containsJapanese)
        }
    }

    private func word(from t: Token) -> AnalyzedWord {
        var reading = t.reading
        if reading.isEmpty {
            reading = t.surface.containsKanji
                ? dictionary?.readings(of: t.surface).first?.reading ?? ""
                : t.surface.hiragana
        } else if t.surface == "日本" {
            reading = "にほん"   // IPADic says にっぽん; both are common, but this is the default.
        } else if t.wordClass == .noun, t.surface.containsKanji,
                  let usual = dictionary?.usualVariant(of: t.surface, reading: reading) {
            reading = usual
        }
        return AnalyzedWord(range: t.range, surface: t.surface, lemma: t.lemma, reading: reading, wordClass: t.wordClass)
    }

    /// IPADic over-splits compounds and then misreads them (特化 → とく+か). If neighbouring
    /// tokens form a JMdict headword, use that word and its reading instead (とっか).
    private func compound(in tokens: [Token], at start: Int) -> (AnalyzedWord, Int)? {
        guard let dictionary, tokens[start].canCompound else { return nil }
        for count in stride(from: min(4, tokens.count - start), through: 2, by: -1) {
            let slice = tokens[start..<(start + count)]
            guard slice.allSatisfy(\.canCompound), let last = slice.last,
                  zip(slice, slice.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.lowerBound })
            else { continue }
            let surface = slice.map(\.surface).joined()
            let lemma = slice.dropLast().map(\.surface).joined() + last.lemma
            guard lemma.containsKanji else { continue }
            let known = dictionary.readings(of: lemma)
            guard let best = known.first else { continue }

            var reading = slice.map { word(from: $0).reading }.joined()
            // Joined token readings can be real but rare (一人 → いちにん); keep one only if it is
            // about as common as the best.
            if surface == lemma, !known.contains(where: { $0.reading == reading && $0.score >= best.score - 50 }) {
                reading = best.reading
            }
            return (AnalyzedWord(range: slice.first!.range.lowerBound..<last.range.upperBound,
                                 surface: surface, lemma: lemma, reading: reading,
                                 wordClass: last.wordClass == .auxiliary ? .verb : last.wordClass), count)
        }
        return nil
    }
}
