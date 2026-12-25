import Foundation
import SwiftData

// What words were stored in before `LookedUpWord`. Only `LookedUpWord.adoptOldWords` uses these, so
// that updating the app keeps them. Their properties must stay as they are.

@Model
final class SavedWord {
    var term: String
    var reading: String
    var meaning: String
    var sentence: String
    var createdAt = Date.now
    var streak = 0
    var dueAt = Date.now

    init(term: String, reading: String, meaning: String, sentence: String) {
        self.term = term
        self.reading = reading
        self.meaning = meaning
        self.sentence = sentence
    }
}

@Model
final class KnownWord {
    var key: String
    var term: String
    var reading: String
    var createdAt = Date.now
    var confirmedAt = Date.now
    var timesConfirmed = 0

    init(key: String, term: String, reading: String) {
        self.key = key
        self.term = term
        self.reading = reading
    }
}

@Model
final class ShownWord {
    var key: String
    var createdAt = Date.now
    init(key: String) { self.key = key }
}
