import Foundation
import SwiftData

/// A kanji word the reader has checked off. It gets no furigana, and is tested on later pages.
@Model
final class KnownWord {
    var key: String
    var term: String
    var reading: String
    var createdAt = Date.now
    /// When it was checked off or last confirmed.
    var confirmedAt = Date.now
    var timesConfirmed = 0

    init(key: String, term: String, reading: String) {
        self.key = key
        self.term = term
        self.reading = reading
    }

    /// Tested on the next page after being checked off, then less often each time it is confirmed.
    func isDue(at now: Date = .now) -> Bool {
        let days = [0, 1, 3, 7, 14, 30, 60][min(timesConfirmed, 6)]
        return now >= confirmedAt.addingTimeInterval(Double(days) * 86_400)
    }
}

extension PageWord {
    private var kanjiReadings: [String] {
        FuriganaAligner.align(surface: surface, reading: reading).map(\.reading)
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
