import Dictionary
import Foundation
import IPADic

/// Coarse part of speech, used to pick the right entry among homophones (は the particle vs 葉).
enum WordClass: Equatable, Sendable {
    case noun, verb, adjective, adverb, particle, auxiliary, prefix, other

    /// Whether a JMdict part-of-speech label (see scripts/build_dictionary.py) fits this class.
    func matches(_ label: String) -> Bool {
        switch self {
        case .noun: ["noun", "pronoun", "numeric", "counter", "suffix", "noun suffix", "na-adjective"].contains(label)
        case .verb: label.hasSuffix(" verb") && label != "auxiliary verb"
        case .adjective: label == "i-adjective" || label == "auxiliary adjective"
        case .adverb: label.hasPrefix("adverb")
        case .particle: label == "particle"
        case .auxiliary: ["auxiliary verb", "auxiliary adjective", "copula"].contains(label)
        case .prefix: label.hasSuffix("prefix")
        case .other: ["conjunction", "interjection", "pre-noun adjective", "prenominal"].contains(label)
        }
    }
}

/// IPADic with finer part-of-speech tags than the package's own mapping, which files adjectives
/// under adverbs and drops auxiliaries. The package's enum has no auxiliary case, so `.symbol`
/// carries it; `WordClass.init` is the only reader. Ids are from IPADic's pos-id.def.
struct TaggedIPADic: DictionaryProviding {
    private let base = IPADic()
    var url: URL { base.url }
    var readingIndex: Int { base.readingIndex }
    var pronunciationIndex: Int { base.pronunciationIndex }
    var dictionaryFormIndex: Int { base.dictionaryFormIndex }

    func partOfSpeech(posID: UInt16) -> PartOfSpeech {
        switch posID {
        case 10...12: .adjective
        case 13...24: .particle
        case 25, 32, 33: .symbol   // 助動詞, and helper verbs such as いる in 住んでいる
        case 27...30: .prefix
        case 31: .verb
        case 34...35: .adverb
        case 36...67: .noun
        default: .unknown
        }
    }
}

extension WordClass {
    init(_ tag: PartOfSpeech) {
        self = switch tag {
        case .noun: .noun
        case .verb: .verb
        case .adjective: .adjective
        case .adverb: .adverb
        case .particle: .particle
        case .symbol: .auxiliary
        case .prefix: .prefix
        case .unknown: .other
        }
    }
}
