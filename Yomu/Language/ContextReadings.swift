import Foundation

/// Picks between readings of the same spelling from the words around it. MeCab weighs only the
/// neighbouring word's part of speech, which can't tell a street corner from an antler.
enum ContextReadings {
    private struct Option {
        let reading: String
        /// Text touching the word: strong evidence.
        var before: [String] = [], after: [String] = []
        /// Anywhere in the sentence: weaker. A single kanji must be a word by itself: 銀, not 銀行.
        var near: [String] = []
        /// Text after the word that only tips the balance when nothing else does.
        var hints: [String] = []
    }

    /// By dictionary form. Readings cover the kanji only. An option without clues is the default;
    /// with no default, the analyzer's own reading stands.
    private static let options: [String: [Option]] = [
        "辛い": [Option(reading: "つら"),
               Option(reading: "から", near: ["カレー", "味", "食べ", "料理", "唐辛子", "口", "舌", "スープ", "塩", "汗", "ソース", "キムチ", "鍋", "麺", "酒"])],
        "角": [Option(reading: "かど", after: ["を曲", "の店", "の家", "を折", "に立", "で待"], near: ["曲が", "道", "机", "通り", "四つ"]),
              Option(reading: "つの", after: ["が生", "を生", "の生", "を突"], near: ["鹿", "牛", "鬼", "羊", "獣", "頭", "生え", "サイ"]),
              Option(reading: "かく", near: ["将棋", "飛車", "王手", "棋士"])],
        "市場": [Option(reading: "いちば", near: ["魚", "野菜", "果物", "朝", "買い物", "競り", "屋台", "露店", "八百屋", "賑わ", "朝早", "仕入れ"]),
               Option(reading: "しじょう", near: ["株", "株式", "株価", "経済", "金融", "企業", "価格", "需要", "投資", "為替", "シェア", "労働", "規模", "開拓"])],
        "人気": [Option(reading: "ひとけ", near: ["夜道", "寂し", "静まり", "静か", "路地", "廃墟", "廃屋", "気配", "森", "山道", "深夜", "公園", "通り", "暗い", "辺り"],
                       hints: ["のない", "の無い", "のなかっ", "のなく"]),
               Option(reading: "にんき", near: ["歌手", "店", "番組", "商品", "若者", "俳優", "作家", "集め", "曲", "映画", "選手", "政治家", "先生", "学校", "職業"])],
        "上手": [Option(reading: "かみて", near: ["舞台", "役者", "下手から", "客席", "幕"]),
               Option(reading: "うわて", before: ["一枚", "より", "の方が", "のほうが", "役者が"])],
        "大事": [Option(reading: "おおごと", after: ["になっ", "になる", "にな", "だぞ"], near: ["警察", "騒ぎ", "事件"]),
               Option(reading: "だいじ", after: ["な", "に", "だ", "そう"])],
        "生物": [Option(reading: "なまもの", near: ["早め", "冷蔵", "腐る", "腐っ", "腐り", "食べ", "召し上が", "賞味", "刺身", "日持ち"]),
               Option(reading: "せいぶつ", near: ["授業", "細胞", "進化", "地球", "絶滅", "海", "学者", "微生物"])],
        "床": [Option(reading: "ゆか"),
              Option(reading: "とこ", after: ["に就", "につい", "につく", "に入", "に伏", "を敷", "を上げ", "の中", "から起"], near: ["病", "眠り", "眠れ", "眠っ", "寝る"])],
        "風車": [Option(reading: "ふうしゃ", near: ["発電", "オランダ", "粉", "小屋", "丘", "羽根", "巨大"]),
               Option(reading: "かざぐるま", near: ["子供", "子ども", "おもちゃ", "玩具", "祭り", "縁日", "折り紙", "赤い"])],
        "後": [Option(reading: "のち", before: ["晴れ", "曇り", "雨"], after: ["の世"]),
              Option(reading: "ご", before: ["その"]),
              Option(reading: "あと", before: ["た", "の", "だ"], after: ["で", "から", "を", "は", "少し"])],
        "一日": [Option(reading: "ついたち", before: ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月", "月", "来月"], near: ["元旦"])],
        "金": [Option(reading: "かね"),
              Option(reading: "きん", after: ["の指輪", "の延べ", "メダル", "色", "の鎖", "の価格", "の耳", "の時計", "の王冠"], near: ["銀", "指輪", "宝石", "純金", "メッキ", "金鉱", "王冠"])],
        "空く": [Option(reading: "あ", after: ["た席", "た部屋", "た時間", "た手", "た穴", "ている席", "ている部屋"], near: ["席", "穴", "時間", "部屋"]),
               Option(reading: "す", before: ["腹が", "お腹が", "おなかが", "手が", "車内は", "道が", "道は"], near: ["電車", "腹", "道路", "車内", "店内", "バス"])],
        "開く": [Option(reading: "あ", before: ["が", "も", "は"], after: ["ている", "ていた", "たまま", "てい", "かない"], near: ["ドア", "扉", "窓", "戸", "鍵", "蓋", "口"]),
               Option(reading: "ひら", before: ["を"], near: ["本", "会", "店", "花", "手紙", "ページ", "頁", "宴"])],
        "表": [Option(reading: "おもて", after: ["に出", "へ出", "を歩", "を上", "に置", "の戸", "の通り"], near: ["裏", "家", "外", "玄関", "通り", "騒がし"]),
              Option(reading: "ひょう", after: ["にまとめ", "を作", "を見", "に示", "の数", "計算"], near: ["結果", "数字", "グラフ", "図", "欄", "データ", "一覧", "数値"])],
        "今日": [Option(reading: "こんにち", after: ["の社会", "では", "に至", "まで続", "的", "の日本", "の世界"], near: ["現代", "社会", "歴史", "発展", "近代"]),
               Option(reading: "きょう", after: ["は", "も", "の朝", "の夜", "の天気", "、"], near: ["昨日", "明日", "朝", "天気", "学校", "休み", "仕事"])],
        "額": [Option(reading: "ひたい", near: ["汗", "皺", "しわ", "手を", "傷", "髪", "熱", "眉"]),
              Option(reading: "がく", near: ["金", "絵", "円", "払っ", "払う", "写真", "飾る", "飾っ", "費用", "莫大"])],
        "避ける": [Option(reading: "さ"), Option(reading: "よ", near: ["車", "石", "ボール", "水たまり", "身を", "弾", "脇"])],
        "縁": [Option(reading: "ふち", near: ["眼鏡", "茶碗", "池", "帽子", "崖", "皿", "机", "黒い", "穴"]),
              Option(reading: "えん", after: ["があ", "を切", "が切", "談", "もゆかり", "起"], near: ["結婚", "親子", "不思議", "出会"])],
    ]

    /// For words whose usual reading MeCab misses when nothing around them settles it.
    private static let fallbacks = ["角": "かど"]

    /// Reading of the kanji in `lemma`, or nil to leave the word as it is.
    static func reading(of lemma: String, before: String, after: String, sentence: String, words: Set<String>) -> String? {
        guard let options = options[lemma] else { return nil }
        let scored = options.map { option in
            (option, (option.before.contains(where: before.hasSuffix) ? 3 : 0)
                + (option.after.contains(where: after.hasPrefix) ? 3 : 0)
                + 2 * option.near.filter { $0.count == 1 ? words.contains($0) : sentence.contains($0) }.count
                + (option.hints.contains(where: after.hasPrefix) ? 1 : 0))
        }
        let best = scored.map(\.1).max() ?? 0
        guard best > 0 else { return options.first { $0.before.isEmpty && $0.after.isEmpty && $0.near.isEmpty && $0.hints.isEmpty }?.reading ?? fallbacks[lemma] }
        let winners = scored.filter { $0.1 == best }
        return winners.count == 1 ? winners[0].0.reading : fallbacks[lemma]
    }
}

/// A reading the reader fixed, with what stood around the word at the time.
struct Correction: Equatable, Sendable {
    let lemma: String
    /// Of the dictionary form.
    let reading: String
    let neighbours: [String]
    let date: Date

    /// The reading earlier corrections suggest, or nil when they don't amount to enough. One fix
    /// holds for a day, so a name stays fixed for the sitting, and after that wherever a
    /// neighbouring word is the same. Two fixes hold everywhere, unless others disagree.
    static func reading(from all: [Correction], neighbours: [String], now: Date = .now) -> String? {
        var votes: [String: Double] = [:]
        for c in all {
            let shared = Set(c.neighbours).intersection(neighbours).count
            let isRecent = now.timeIntervalSince(c.date) < 86_400
            votes[c.reading, default: 0] += 1 + 2 * Double(shared) + (isRecent ? 1 : 0)
        }
        let ranked = votes.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= 2, ranked.count < 2 || best.value > ranked[1].value else { return nil }
        return best.key
    }
}
