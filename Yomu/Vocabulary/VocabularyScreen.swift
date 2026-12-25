import SwiftData
import SwiftUI

/// Every kanji word opened so far: still to learn, or known.
struct VocabularyScreen: View {
    @Query(filter: #Predicate<LookedUpWord> { !$0.isKnown }, sort: \.lookedUpAt, order: .reverse) private var studying: [LookedUpWord]
    @Query(filter: #Predicate<LookedUpWord> { $0.isKnown }, sort: \.lookedUpAt, order: .reverse) private var known: [LookedUpWord]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("readingMode") private var mode = ReadingMode.reading
    @AppStorage("showsJapanese") private var showsJapanese = false
    @State private var tab = Tab.study
    @State private var asksToClear = false
    @State private var showsCredits = false

    enum Tab { case study, known }

    private var words: [LookedUpWord] { tab == .study ? studying : known }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(words) { row($0) }
                        .onDelete { offsets in
                            let removed = offsets.map { words[$0] }
                            removed.forEach(context.delete)
                            try? context.save()
                        }
                } footer: {
                    if !words.isEmpty {
                        Text(tab == .study ? "Tap ✓ once you can read a word. Swipe to remove it from the list."
                                           : "These get no furigana. Tap ✓ to study a word again.")
                    }
                }
            }
            .overlay { if words.isEmpty { empty } }
            .safeAreaInset(edge: .top) {
                Picker("List", selection: $tab) {
                    Text("Study").tag(Tab.study)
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
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear") { asksToClear = true }
                        .disabled(words.isEmpty)
                        .confirmationDialog(tab == .study ? "Clear the study list?" : "Clear all known words?",
                                            isPresented: $asksToClear, titleVisibility: .visible) {
                            Button("Clear \(words.count) \(words.count == 1 ? "word" : "words")", role: .destructive, action: clear)
                        } message: {
                            Text(tab == .study ? "Known words stay. This can’t be undone."
                                               : "They get furigana again, unless they’re within your kanji level. This can’t be undone.")
                        }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("More", systemImage: "ellipsis.circle") {
                        Toggle("Hide furigana until tapped", isOn: Binding { mode == .learning } set: { mode = $0 ? .learning : .reading })
                        Button("Credits", systemImage: "info.circle") { showsCredits = true }
                    }
                }
            }
            .navigationDestination(isPresented: $showsCredits) { CreditsScreen() }
        }
    }

    private func row(_ word: LookedUpWord) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(word.term).font(.title3.weight(.semibold))
                    if word.reading != word.term { Text(word.reading).foregroundStyle(.secondary) }
                }
                let meaning = showsJapanese && !word.japanese.isEmpty ? word.japanese : word.meaning
                if !meaning.isEmpty { Text(meaning).font(.subheadline).lineLimit(2) }
                if !word.phrase.isEmpty { Text(word.phrase).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer()
            Button {
                withAnimation { word.isKnown.toggle() }
                try? context.save()
            } label: {
                Image(systemName: word.isKnown ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(word.isKnown ? "Study \(word.term) again" : "Mark \(word.term) as known")
        }
        .padding(.vertical, 4)
    }

    private var empty: some View {
        tab == .study
            ? ContentUnavailableView("Nothing to study", systemImage: "character.book.closed.ja",
                                     description: Text("Kanji words you tap on a page are added here."))
            : ContentUnavailableView("No known words", systemImage: "checkmark.circle",
                                     description: Text("Tap ✓ on a word and it moves here, without furigana."))
    }

    private func clear() {
        words.forEach(context.delete)
        try? context.save()
    }
}

private struct CreditsScreen: View {
    private let text = Bundle.main.url(forResource: "Credits", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        ScrollView { Text(text).font(.footnote).padding().frame(maxWidth: .infinity, alignment: .leading) }
            .navigationTitle("Credits")
    }
}
