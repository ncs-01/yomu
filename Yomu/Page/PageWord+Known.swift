import Foundation

extension PageWord {
    /// As in the dictionary form.
    private var kanjiReadings: [String] {
        let readings = FuriganaAligner.align(surface: surface, reading: reading).map(\.reading)
        return FuriganaAligner.isIrregular(lemma) && !readings.isEmpty ? readings.dropLast() + ["く"] : readings
    }

    var isKanjiWord: Bool { !ruby.isEmpty }

    /// Same for every inflection (泣い, 泣く) but not for other readings (角 かど / つの).
    var knownKey: String { lemma + "|" + kanjiReadings.joined(separator: "|") }

    /// Reading of the dictionary form: 泣い/ない → なく.
    var lemmaReading: String {
        if surface == lemma { return reading }
        var parts = kanjiReadings[...], result = "", inKanji = false
        for c in lemma {
            if c.isKanji {
                if !inKanji {
                    guard let next = parts.popFirst() else { return reading }
                    result += next
                }
            } else {
                result.append(c)
            }
            inKanji = c.isKanji
        }
        return parts.isEmpty ? result.hiragana : reading
    }
}
