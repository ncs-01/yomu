import SwiftData
import SwiftUI

struct VocabularyScreen: View {
    @Query(sort: \SavedWord.createdAt, order: .reverse) private var words: [SavedWord]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \KnownWord.createdAt, order: .reverse) private var known: [KnownWord]
    @State private var deck: Deck?
    @State private var tab = Tab.saved

    enum Tab { case saved, known }

    struct Deck: Identifiable {
        let id = UUID()
        let words: [SavedWord]
    }

    var body: some View {
        NavigationStack {
            Group { if tab == .saved { savedList } else { knownList } }
            .safeAreaInset(edge: .top) {
                Picker("List", selection: $tab) {
                    Text("Saved").tag(Tab.saved)
                    Text("Known").tag(Tab.known)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle("Vocabulary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if tab == .saved {
                    ToolbarItem(placement: .primaryAction) {
                        let due = words.filter { $0.dueAt <= .now }
                        Button(due.isEmpty ? "Review all" : "Review \(due.count)") {
                            deck = Deck(words: (due.isEmpty ? words : due).shuffled())
                        }
                        .disabled(words.isEmpty)
                    }
                }
            }
            .fullScreenCover(item: $deck) { FlashcardsScreen(words: $0.words) }
        }
    }

    private var savedList: some View {
        List {
            Section {
                ForEach(words) { word in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(word.term).font(.title3.weight(.semibold))
                            if word.reading != word.term { Text(word.reading).foregroundStyle(.secondary) }
                        }
                        Text(word.meaning).font(.subheadline).lineLimit(2)
                        Text(word.sentence).font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { $0.map { words[$0] }.forEach(context.delete) }
            } footer: {
                if !words.isEmpty {
                    Text("Definitions from JMdict, © Electronic Dictionary Research and Development Group, CC BY-SA 4.0.")
                }
            }
        }
        .overlay {
            if words.isEmpty {
                ContentUnavailableView("No saved words", systemImage: "bookmark",
                                       description: Text("Tap a word on a page, then the bookmark."))
            }
        }
    }

    private var knownList: some View {
        List {
            Section {
                ForEach(known) { word in
                    HStack(alignment: .firstTextBaseline) {
                        Text(word.term).font(.title3.weight(.semibold))
                        Text(word.reading).foregroundStyle(.secondary)
                    }
                }
                .onDelete { $0.map { known[$0] }.forEach(context.delete) }
            } footer: {
                if !known.isEmpty { Text("Swipe a word away to bring its furigana back.") }
            }
        }
        .overlay {
            if known.isEmpty {
                ContentUnavailableView("No known words", systemImage: "checkmark.circle",
                                       description: Text("Check off words you’ve learnt and their furigana disappears."))
            }
        }
    }
}
