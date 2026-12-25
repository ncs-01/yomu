import Foundation

/// Settles doubtful characters by asking which version makes words. Recognition sees shapes only,
/// and 目 and 日 differ by a single stroke; the dictionary knows 主目的 and not 主日的.
enum MisreadFixer {
    /// Kanji that print makes easy to confuse.
    private static let lookalikes: [Character: [Character]] = {
        var table: [Character: [Character]] = [:]
        for group in ["日目曰", "未末", "土士", "人入", "大犬太", "王玉", "千干", "間問聞開閉", "待侍", "鳥烏", "己已巳", "右石",
                      "牛午", "天夫", "刀力", "体休", "住往", "官宮", "音昔", "貝見具", "白自", "名各", "持特", "読続", "徴微", "績積",
                      "候侯", "遣遺", "裁栽", "斤斥", "折析", "緑縁", "網綱", "場揚", "側測", "末木", "水氷永", "旬句", "壊壌", "壁璧"] {
            for c in group { table[c, default: []] += group.filter { $0 != c } }
        }
        return table
    }()

    /// - Parameters:
    ///   - first: the page as read whole; `second`: the same lines read up close, normally better.
    ///   - strain: how badly a piece of text falls apart into words, 0 = not at all.
    static func settle(_ first: [TextLine], _ second: [TextLine], strain: (String) async -> Int) async -> [TextLine] {
        guard first.count == second.count else { return second }
        var second = second
        // A shorter second reading has lost something, unless the text makes more sense without it.
        for l in second.indices where second[l].characters.count < first[l].characters.count {
            let before = l > 0 ? String(second[l - 1].characters.suffix(8)) : "", after = l + 1 < second.count ? String(second[l + 1].characters.prefix(8)) : ""
            if await strain(before + first[l].text + after) <= strain(before + second[l].text + after) { second[l] = first[l] }
        }
        var text = second.flatMap(\.characters), starts: [Int] = [], n = 0
        for line in second { starts.append(n); n += line.characters.count }

        /// Strain of the text around some characters, with others in their place. Words may continue on
        /// the next line, so lines don't matter here.
        func strainAround(_ range: Range<Int>, with new: ArraySlice<Character>) async -> Int {
            let before = text[max(0, range.lowerBound - 8)..<range.lowerBound], after = text[range.upperBound..<min(text.count, range.upperBound + 8)]
            return await strain(String(before + new + after))
        }

        for (l, line) in second.enumerated() where first[l].characters != line.characters && first[l].characters.count == line.characters.count {
            var i = 0
            while i < line.characters.count {
                var end = i
                while end < line.characters.count, first[l].characters[end] != line.characters[end] { end += 1 }
                if end > i {
                    let range = (starts[l] + i)..<(starts[l] + end), old = first[l].characters[i..<end]
                    if await strainAround(range, with: old) < strainAround(range, with: text[range]) { text.replaceSubrange(range, with: old) }
                }
                i = end + 1
            }
        }
        for i in text.indices {
            guard let others = lookalikes[text[i]] else { continue }
            // Counting (三十七日) looks like stray kanji but isn't.
            if i > 0, "〇一二三四五六七八九十百千万何数".contains(text[i - 1]) || text[i - 1].isNumber { continue }
            let now = await strainAround(i..<i + 1, with: text[i...i])
            // Only when the text clearly fails as it is, and clearly works with the other one.
            guard now >= 3 else { continue }
            var best = (strain: now - 2, character: text[i])
            for other in others {
                let new = await strainAround(i..<i + 1, with: [other])
                if new < best.strain { best = (new, other) }
            }
            text[i] = best.character
        }
        return second.enumerated().map { l, line in
            TextLine(characters: Array(text[starts[l]..<starts[l] + line.characters.count]), quads: line.quads)
        }
    }
}
