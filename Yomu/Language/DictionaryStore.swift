import Foundation
import SQLite3

struct DictionaryEntry: Identifiable, Equatable, Sendable {
    struct Sense: Codable, Equatable, Sendable {
        let pos: [String]
        let gloss: [String]
    }
    let id: Int
    let headword: String
    let reading: String
    let senses: [Sense]
}

/// Read-only access to the bundled JMdict database (built by scripts/build_dictionary.py).
/// Not thread-safe by itself; it is owned by the `TextAnalyzer` actor.
final class DictionaryStore {
    private var db: OpaquePointer?
    private let url: URL
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var kanjiInfo: [Character: KanjiInfo] = [:]

    init?(url: URL? = Bundle.main.url(forResource: "jmdict", withExtension: "sqlite")) {
        guard let url else { return nil }
        self.url = url
        guard open() else { return nil }
    }

    private func open() -> Bool {
        sqlite3_close(db)
        db = nil
        // Immutable: the bundled file never changes, so SQLite can skip locking and change checks.
        return sqlite3_open_v2(url.absoluteString + "?immutable=1", &db,
                               SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, nil) == SQLITE_OK
    }

    deinit { sqlite3_close(db) }

    /// Known readings of a kanji spelling, most common first.
    func readings(of text: String) -> [(reading: String, score: Int)] {
        query("SELECT reading, score FROM forms WHERE text = ? AND is_kanji = 1 ORDER BY score DESC", text) {
            (Self.string($0, 0).hiragana, Int(sqlite3_column_int($0, 1)))
        }
    }

    /// School grade by which this word can be read: its hardest kanji, or junior high if the reading
    /// isn't made of the kanji's own (大人 おとな).
    func level(of surface: String, reading: String) -> Int {
        let segments = FuriganaAligner.align(surface: surface, reading: reading)
        guard !segments.isEmpty else { return surface.containsKanji ? KanjiLevel.beyond : 0 }
        let characters = Array(surface)
        var level = 0
        for segment in segments {
            var kanji: [KanjiInfo] = []
            for c in characters[segment.range] {
                if c == "々", let last = kanji.last { kanji.append(last); continue }
                guard let info = info(of: c) else {
                    if c.isKanji { return KanjiLevel.beyond }
                    continue
                }
                kanji.append(info)
                level = max(level, info.grade)
            }
            if !KanjiInfo.composes(kanji[...], segment.reading[...]) { level = max(level, KanjiLevel.juniorHigh.rawValue) }
        }
        return level
    }

    /// One short definition in Japanese, if there is a trustworthy one.
    func japanese(_ text: String, reading: String) -> String? {
        query("SELECT gloss, reading FROM japanese WHERE text = ?", text) { (Self.string($0, 0), Self.string($0, 1)) }
            .first { $0.1 == reading.hiragana }?.0
    }

    private func info(of c: Character) -> KanjiInfo? {
        if let known = kanjiInfo[c] { return known }
        let found = query("SELECT grade, readings FROM kanji WHERE char = ?", String(c)) {
            KanjiInfo(grade: Int(sqlite3_column_int($0, 0)), list: Self.string($0, 1))
        }.first
        kanjiInfo[c] = found
        return found
    }

    /// A far more common reading of the very same word, if there is one: 日本人 にっぽんじん → にほんじん.
    /// Other entries are other words (角 かど/つの), so those never count; nor do close calls (今日).
    func usualVariant(of text: String, reading: String) -> String? {
        let rows = query("SELECT reading, score, entry FROM forms WHERE text = ? AND is_kanji = 1 ORDER BY score DESC", text) {
            (reading: Self.string($0, 0).hiragana, score: Int(sqlite3_column_int($0, 1)), entry: sqlite3_column_int64($0, 2))
        }
        guard let current = rows.first(where: { $0.reading == reading }),
              let usual = rows.first(where: { $0.entry == current.entry }),
              usual.score - current.score >= 100 else { return nil }
        return usual.reading
    }

    /// Entries for a dictionary form. `surface` and `reading` are the word as it appears on the
    /// page; entries agreeing with them, then with the part of speech, come first.
    func lookup(_ text: String, surface: String, reading: String, wordClass: WordClass) -> [DictionaryEntry] {
        struct Row { let entry: DictionaryEntry; let rank: Int; let fitsClass: Bool }
        let isKana = !text.containsKanji
        // Inflection changes only the kana ending, so compare what the kanji are read as:
        // 辛く/つらく and 辛い/つらい share つら, while からい does not.
        let stem = FuriganaAligner.align(surface: surface, reading: reading).map(\.reading)
        let rows: [Row] = query("""
            SELECT f.entry, f.reading, e.senses, f.score, e.usually_kana
            FROM forms f JOIN entries e ON e.id = f.entry WHERE f.text = ?
            """, text) { row in
            let kana = Self.string(row, 1)
            let senses = (try? JSONDecoder().decode([DictionaryEntry.Sense].self, from: Data(Self.string(row, 2).utf8))) ?? []
            var rank = Int(sqlite3_column_int(row, 3))
            let matchesReading = surface == text
                ? kana.hiragana == reading.hiragana
                : !stem.isEmpty && FuriganaAligner.align(surface: text, reading: kana).map(\.reading) == stem
            if matchesReading { rank += 1000 }
            let labels = Set(senses.flatMap(\.pos))
            let fitsClass = labels.contains(where: wordClass.matches)
            if fitsClass { rank += 500 }
            // て "and" over て "you said": the core particles double as conjunctions.
            if wordClass == .particle, labels.contains("conjunction") { rank += 150 }
            // いる "to be" over いる "to need": the basic verbs also serve as auxiliaries.
            if isKana, wordClass == .verb, labels.contains("auxiliary verb") { rank += 50 }
            // A word printed in kana is most likely one that is usually written that way.
            if isKana, sqlite3_column_int(row, 4) == 1 { rank += 200 }
            return Row(entry: DictionaryEntry(id: Int(sqlite3_column_int64(row, 0)), headword: text,
                                              reading: kana, senses: senses), rank: rank, fitsClass: fitsClass)
        }
        var seen = Set<Int>()
        // Homophones of a grammar word (は → 葉, 歯) are noise, not alternatives.
        let isGrammar = isKana && (wordClass == .particle || wordClass == .auxiliary)
        let candidates = isGrammar && rows.contains(where: \.fitsClass) ? rows.filter(\.fitsClass) : rows
        return candidates.sorted { ($0.rank, $1.entry.id) > ($1.rank, $0.entry.id) }.map(\.entry).filter { seen.insert($0.id).inserted }
    }

    private static func string(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    /// SQLite gives up on a file that was replaced while open, as happens when simulators running side
    /// by side share the app's files. Opening it again is enough.
    private func query<T>(_ sql: String, _ argument: String, _ map: (OpaquePointer) -> T) -> [T] {
        if let rows = run(sql, argument, map) { return rows }
        return open() ? run(sql, argument, map) ?? [] : []
    }

    /// Nil if the database can't be read.
    private func run<T>(_ sql: String, _ argument: String, _ map: (OpaquePointer) -> T) -> [T]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, argument, -1, Self.transient)
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(map(statement))
            case SQLITE_DONE: return result
            default: return nil
            }
        }
    }
}
