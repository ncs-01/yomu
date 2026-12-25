import Foundation

/// How much kanji the reader already knows, in Japanese school grades: the yardstick for someone who
/// grew up with the language but not the schooling. Words within it get no furigana.
enum KanjiLevel: Int, CaseIterable, Identifiable {
    case none = 0, grade1, grade2, grade3, grade4, grade5, grade6
    case juniorHigh = 8

    static let key = "kanjiLevel"
    /// Level of words with kanji outside the school list, or without a reading: always shown.
    static let beyond = 9

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .none: "None: show everything"
        case .juniorHigh: "Junior high (2,136 kanji)"
        default: "Grade \(rawValue) (\([80, 240, 440, 642, 835, 1026][rawValue - 1].formatted()) kanji)"
        }
    }
}

struct KanjiInfo {
    let grade: Int
    /// Hiragana, already spread into the forms a reading takes inside words.
    let readings: Set<String>

    /// - Parameter list: space-separated, with a dot before the kana written after the kanji (た.べる).
    init(grade: Int, list: String) {
        self.grade = grade
        var forms = Set<String>()
        for item in list.split(separator: " ") {
            let parts = item.split(separator: ".")
            guard let stem = parts.first else { continue }
            forms.insert(String(stem))
            guard parts.count > 1 else { continue }
            // Compounds swallow the ending: 取引 とり+ひき, 受付 うけ+つけ.
            let full = parts.joined()
            forms.insert(full)
            forms.insert(String(full.dropLast()))
            if let last = full.last, let i = Array("うくぐすつぬぶむる").firstIndex(of: last) {
                forms.insert(full.dropLast() + String(Array("いきぎしちにびみり")[i]))
            }
        }
        readings = forms
    }

    /// Whether the reading is made of its kanji's own readings. 大人 (おとな) isn't, so knowing 大 and 人 doesn't help.
    static func composes(_ kanji: ArraySlice<KanjiInfo>, _ reading: Substring) -> Bool {
        guard let first = kanji.first else { return reading.isEmpty }
        return first.readings.contains { form in
            reading.count >= form.count && matches(form, reading.prefix(form.count))
                && composes(kanji.dropFirst(), reading.dropFirst(form.count))
        }
    }

    /// Equal, allowing the sound changes inside compounds: ひと → びと, がく → がっ.
    private static func matches(_ form: String, _ part: Substring) -> Bool {
        if form == part { return true }
        guard let a = form.first, let b = part.first, let x = form.last, let y = part.last else { return false }
        let startFits = a == b || base(a) == base(b)
        if form.count == 1 { return startFits }
        let endFits = x == y || y == "っ" && "ちつくき".contains(x)
        return startFits && endFits && form.dropFirst().dropLast() == part.dropFirst().dropLast()
    }

    /// か for が, は for ば and ぱ.
    private static func base(_ c: Character) -> Character {
        String(c).decomposedStringWithCanonicalMapping.unicodeScalars.first.map(Character.init) ?? c
    }
}
