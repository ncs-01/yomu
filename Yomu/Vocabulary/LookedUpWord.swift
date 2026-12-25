import Foundation
import SwiftData

/// A kanji word the reader opened. It is on the study list until marked known, and keeps its
/// furigana until then.
@Model
final class LookedUpWord {
    /// `PageWord.knownKey`: the word with this reading, in any inflection.
    var key: String
    var term: String
    var reading: String
    var meaning = ""
    var japanese = ""
    /// The line it was met in, or the part around it.
    var phrase = ""
    var lookedUpAt = Date.now
    var isKnown = false

    init(key: String, term: String, reading: String, phrase: String = "") {
        self.key = key
        self.term = term
        self.reading = reading
        self.phrase = phrase
    }

    static func find(_ key: String, in context: ModelContext) -> LookedUpWord? {
        try? context.fetch(FetchDescriptor<LookedUpWord>(predicate: #Predicate { $0.key == key })).first
    }

    static func key(term: String, reading: String) -> String {
        term + "|" + FuriganaAligner.align(surface: term, reading: reading).map(\.reading).joined(separator: "|")
    }

    /// Moves words from the separate saved, known and looked-up lists of earlier versions into this one.
    static func adoptOldWords(in context: ModelContext) {
        do {
            let saved = try context.fetch(FetchDescriptor<SavedWord>()), known = try context.fetch(FetchDescriptor<KnownWord>())
            let shown = try context.fetch(FetchDescriptor<ShownWord>())
            guard !saved.isEmpty || !known.isEmpty || !shown.isEmpty else { return }
            var all = Dictionary(try context.fetch(FetchDescriptor<LookedUpWord>()).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            func entry(_ key: String, _ term: String, _ reading: String, _ date: Date) -> LookedUpWord {
                if let word = all[key] { return word }
                let word = LookedUpWord(key: key, term: term, reading: reading)
                word.lookedUpAt = date
                context.insert(word)
                all[key] = word
                return word
            }
            for old in saved {
                let word = entry(key(term: old.term, reading: old.reading), old.term, old.reading, old.createdAt)
                if word.meaning.isEmpty { word.meaning = old.meaning }
                if word.phrase.isEmpty { word.phrase = old.sentence }
                context.delete(old)
            }
            for old in shown {
                let parts = old.key.split(separator: "|", omittingEmptySubsequences: false).map(String.init), term = parts[0]
                _ = entry(old.key, term, FuriganaAligner.replace(kanjiReadings: Array(parts.dropFirst()), in: term) ?? "", old.createdAt)
                context.delete(old)
            }
            for old in known {
                entry(old.key, old.term, old.reading, old.createdAt).isKnown = true
                context.delete(old)
            }
            try context.save()
        } catch {
            context.rollback()   // the old lists stay, and the next launch tries again
        }
    }
}

/// Which words need no furigana: the ones marked known, and those within the kanji level that were
/// never looked up.
struct KnownWords {
    var known: Set<String> = []
    var studying: Set<String> = []
    var level = KanjiLevel.none

    func covers(_ word: PageWord) -> Bool {
        let key = word.knownKey
        return known.contains(key) || word.isKanjiWord && word.level <= level.rawValue && !studying.contains(key)
    }
}

extension KnownWords {
    init(from context: ModelContext) {
        for word in (try? context.fetch(FetchDescriptor<LookedUpWord>())) ?? [] {
            if word.isKnown { known.insert(word.key) } else { studying.insert(word.key) }
        }
        level = KanjiLevel(rawValue: UserDefaults.standard.integer(forKey: KanjiLevel.key)) ?? .none
    }
}
