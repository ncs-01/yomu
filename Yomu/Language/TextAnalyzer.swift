import Foundation
import Mecab_Swift

struct AnalyzedWord: Equatable, Sendable {
    /// Character offsets into the analyzed text.
    let range: Range<Int>
    let surface: String
    /// Form to look up: 泣い → 泣く.
    let lemma: String
    /// Hiragana reading of the surface, empty if unknown.
    var reading: String
    var wordClass = WordClass.other
    /// School grade needed to read it; see `KanjiLevel`.
    var level = KanjiLevel.beyond
    /// Dictionary forms of the words with kanji on either side.
    var neighbours: [String] = []
}

/// Splits text into words with readings (MeCab + IPADic) and looks words up (JMdict).
actor TextAnalyzer {
    static let shared = TextAnalyzer()

    private lazy var tokenizer = try? Tokenizer(dictionary: TaggedIPADic())
    private lazy var dictionary = DictionaryStore()
    private var corrections: [String: [Correction]] = [:]

    func setCorrections(_ all: [Correction]) { corrections = Dictionary(grouping: all, by: \.lemma) }

    func japanese(lemma: String, reading: String) -> String? { dictionary?.japanese(lemma, reading: reading) }

    /// Other readings the dictionary has for a word, most common first.
    func alternatives(lemma: String, reading: String) -> [String] {
        var seen: Set = [reading.hiragana]
        return Array((dictionary?.readings(of: lemma) ?? []).map(\.reading).filter { seen.insert($0).inserted }.prefix(3))
    }

    /// Loads both dictionaries so the first capture doesn't pay for it.
    func warmUp() {
        for word in words(in: "日本語の本を読む準備") {
            _ = lookup(lemma: word.lemma, surface: word.surface, reading: word.reading, wordClass: word.wordClass)
        }
    }

    func lookup(lemma: String, surface: String, reading: String, wordClass: WordClass = .other) -> [DictionaryEntry] {
        guard let dictionary else { return [] }
        let entries = dictionary.lookup(lemma, surface: surface, reading: reading, wordClass: wordClass)
        if !entries.isEmpty { return entries }
        if lemma != surface { return dictionary.lookup(surface, surface: surface, reading: reading, wordClass: wordClass) }
        // Joined by `attachingAffixes`: explain the word inside.
        if let first = lemma.first, let prefix = Self.prefixes[String(first)], reading.hasPrefix(prefix), lemma.count > 2 {
            return lookup(lemma: String(lemma.dropFirst()), surface: String(lemma.dropFirst()), reading: String(reading.dropFirst(prefix.count)))
        }
        if let last = lemma.last, let suffix = Self.suffixes[String(last)], reading.hasSuffix(suffix), lemma.count > 2 {
            return lookup(lemma: String(lemma.dropLast()), surface: String(lemma.dropLast()), reading: String(reading.dropLast(suffix.count)))
        }
        return []
    }

    func words(in text: String) -> [AnalyzedWord] {
        var result = split(text)
        settleReadings(&result, in: Array(text))
        return result
    }

    /// How badly text falls apart into words: misread kanji leave unknown words and stray single kanji.
    func strain(of text: String) -> Int {
        split(text).reduce(0) { total, word in
            guard word.surface.containsKanji else { return total }
            if word.reading.isEmpty { return total + 5 }
            if word.surface.count == 1 { return total + 2 }
            // Inflected forms such as 聞き取れる are often unlisted, so only plain compounds count.
            guard word.surface.allSatisfy(\.isKanji) else { return total }
            return total + (dictionary?.readings(of: word.lemma).isEmpty ?? true ? 3 : 0)
        }
    }

    private func split(_ text: String) -> [AnalyzedWord] {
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
        return attachingAffixes(rejoiningKanji(result))
    }

    /// Reads an unbroken run of kanji as a whole, then breaks it into as few dictionary words as
    /// possible. MeCab decides from left to right and can cut across words: 今日本屋 → 今+日本+屋.
    private func rejoiningKanji(_ words: [AnalyzedWord]) -> [AnalyzedWord] {
        guard let dictionary else { return words }
        var result: [AnalyzedWord] = [], i = 0
        while i < words.count {
            var end = i
            while end < words.count, words[end].surface.allSatisfy(\.isKanji),
                  end == i || words[end - 1].range.upperBound == words[end].range.lowerBound { end += 1 }
            let run = Array(words[i..<max(end, i + 1)])
            i += run.count
            let characters = run.flatMap { Array($0.surface) }
            guard run.count > 1, characters.count <= 12 else { result += run; continue }

            let offset = run[0].range.lowerBound
            var original: [Int: AnalyzedWord] = [:]
            for word in run { original[word.range.lowerBound - offset] = word }
            // Fewest pieces up to each character; on a tie MeCab's own words win.
            var best: [(cost: Int, words: [AnalyzedWord])?] = Array(repeating: nil, count: characters.count + 1)
            best[0] = (0, [])
            for start in characters.indices {
                guard let before = best[start] else { continue }
                func offer(_ word: AnalyzedWord, cost: Int) {
                    let stop = word.range.upperBound - offset
                    if best[stop].map({ before.cost + cost < $0.cost }) ?? true { best[stop] = (before.cost + cost, before.words + [word]) }
                }
                if let word = original[start] { offer(word, cost: 10) }
                for stop in (start + 2)..<max(start + 2, characters.count + 1) {
                    // Numbers are counted, not looked up: 二十五年 must not become 十五.
                    if characters[start..<stop].contains(where: "一二三四五六七八九十百千万億".contains) { continue }
                    let surface = String(characters[start..<stop])
                    guard let known = dictionary.readings(of: surface).first, known.score >= 100 else { continue }
                    // On its own MeCab knows the everyday reading: 今日 きょう, where the dictionary has こんにち level with it.
                    let alone = tokenize(surface)
                    let reading = alone.count == 1 && !alone[0].reading.isEmpty ? word(from: alone[0]).reading : known.reading
                    offer(AnalyzedWord(range: (offset + start)..<(offset + stop), surface: surface, lemma: surface,
                                       reading: reading, wordClass: .noun), cost: 11)
                }
            }
            let whole = best[characters.count]?.words ?? run
            result += whole.count < run.count ? whole : run
        }
        return result
    }

    private static let prefixes = ["主": "しゅ", "副": "ふく", "再": "さい", "非": "ひ", "無": "む", "不": "ふ", "未": "み", "超": "ちょう",
                                   "反": "はん", "準": "じゅん", "総": "そう", "諸": "しょ", "新": "しん", "旧": "きゅう", "現": "げん"]
    private static let suffixes = ["的": "てき", "性": "せい", "化": "か", "率": "りつ", "感": "かん"]

    /// Keeps 主 and 的 with their word even when the dictionary doesn't list the result: 主産業, 全人格的.
    private func attachingAffixes(_ words: [AnalyzedWord]) -> [AnalyzedWord] {
        var result: [AnalyzedWord] = []
        for word in words {
            guard let last = result.last, last.range.upperBound == word.range.lowerBound,
                  !last.reading.isEmpty, !word.reading.isEmpty else { result.append(word); continue }
            func isBase(_ w: AnalyzedWord) -> Bool { w.wordClass == .noun && w.surface.count >= 2 && w.surface.allSatisfy(\.isKanji) }
            let reading: String
            if let prefix = Self.prefixes[last.surface], isBase(word) {
                reading = prefix + word.reading
            } else if let suffix = Self.suffixes[word.surface], isBase(last) {
                reading = last.reading + suffix
            } else { result.append(word); continue }
            let surface = last.surface + word.surface
            result[result.count - 1] = AnalyzedWord(range: last.range.lowerBound..<word.range.upperBound, surface: surface,
                                                    lemma: surface, reading: reading, wordClass: .noun)
        }
        return result
    }

    /// Second look at each reading, now with the whole sentence: the reader's own corrections first,
    /// then context clues.
    private func settleReadings(_ words: inout [AnalyzedWord], in text: [Character]) {
        let kanjiWords = words.indices.filter { words[$0].surface.containsKanji }
        let all = Set(kanjiWords.flatMap { [words[$0].surface, words[$0].lemma] })
        for (n, i) in kanjiWords.enumerated() {
            let word = words[i], around = kanjiWords[max(0, n - 2)..<min(kanjiWords.count, n + 3)]
            words[i].neighbours = around.filter { $0 != i }.map { words[$0].lemma }
            if let mine = corrections[word.lemma],
               let reading = Correction.reading(from: mine, neighbours: words[i].neighbours),
               let inflected = FuriganaAligner.inflect(lemma: word.lemma, reading: reading, surface: word.surface) {
                words[i].reading = inflected
            } else if let kanji = ContextReadings.reading(
                of: word.lemma, before: String(text[max(0, word.range.lowerBound - 6)..<word.range.lowerBound]),
                after: String(text[word.range.upperBound..<min(text.count, word.range.upperBound + 6)]),
                sentence: PageLayout.sentence(in: text, around: word.range), words: all),
                let reading = FuriganaAligner.replace(kanjiReadings: [kanji], in: word.surface) {
                words[i].reading = reading
            }
            words[i].level = dictionary?.level(of: words[i].surface, reading: words[i].reading) ?? KanjiLevel.beyond
        }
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
