import Foundation
import SwiftData

/// A reading the reader fixed; see `Correction`.
@Model
final class ReadingCorrection {
    var lemma: String
    var reading: String
    var neighbours: [String] = []
    var createdAt = Date.now

    init(lemma: String, reading: String, neighbours: [String]) {
        self.lemma = lemma
        self.reading = reading
        self.neighbours = neighbours
    }

    /// Hands every stored correction to the analyzer.
    @MainActor static func load(from context: ModelContext) async {
        let all = ((try? context.fetch(FetchDescriptor<ReadingCorrection>())) ?? []).map {
            Correction(lemma: $0.lemma, reading: $0.reading, neighbours: $0.neighbours, date: $0.createdAt)
        }
        await TextAnalyzer.shared.setCorrections(all)
    }
}
