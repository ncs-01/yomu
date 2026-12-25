import Foundation
import SwiftData

@Model
final class SavedWord {
    var term: String
    var reading: String
    var meaning: String
    var sentence: String
    var createdAt = Date.now
    /// Consecutive correct reviews; sets the wait until the next one.
    var streak = 0
    var dueAt = Date.now

    init(term: String, reading: String, meaning: String, sentence: String) {
        self.term = term
        self.reading = reading
        self.meaning = meaning
        self.sentence = sentence
    }

    func review(remembered: Bool, now: Date = .now) {
        // Extra practice before a word is due says nothing about long-term memory.
        if remembered, dueAt > now { return }
        streak = remembered ? streak + 1 : 0
        let days = [0, 1, 3, 7, 14, 30, 60][min(streak, 6)]
        dueAt = now.addingTimeInterval(Double(days) * 86_400)
    }
}
