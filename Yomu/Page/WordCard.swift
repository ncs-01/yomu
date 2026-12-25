import SwiftData
import SwiftUI

struct WordCard: View {
    let word: PageWord
    let session: PageSession
    let onClose: () -> Void
    @Environment(\.modelContext) private var context
    @Query private var sameSpelling: [SavedWord]
    /// Stays on from word to word until switched off.
    @AppStorage("translatesSentences") private var translatesSentences = false
    @State private var entries: [DictionaryEntry]?
    /// Set when a checked-off word turns up on a new page.
    @State private var test: TestStage?
    @State private var drag: CGFloat = 0
    @State private var isAtTop = true
    /// Decided when a drag over the definitions begins: does it move the card or scroll the text?
    @State private var dragMovesCard: Bool?

    private enum TestStage { case question, verdict }

    init(word: PageWord, session: PageSession, onClose: @escaping () -> Void) {
        self.word = word
        self.session = session
        self.onClose = onClose
        _test = State(initialValue: session.isTest(word) ? .question : nil)
        let term = word.lemma
        _sameSpelling = Query(filter: #Predicate { $0.term == term })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    if test == .question {
                        Text("Do you remember this one?").font(.subheadline).foregroundStyle(.secondary)
                    } else if headReading != word.lemma { Text(headReading).font(.subheadline).foregroundStyle(.secondary) }
                    Text(word.lemma).font(.title.weight(.semibold))
                    if word.surface != word.lemma, test != .question {
                        Text("On page: \(word.surface)（\(word.reading)）").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if test == nil {
                    if word.isKanjiWord {
                        let isKnown = session.isKnown(word)
                        Button { session.setKnown(!isKnown, word, in: context) } label: {
                            Image(systemName: isKnown ? "checkmark.circle.fill" : "checkmark.circle")
                                .font(.title3)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityLabel(isKnown ? "Unmark as known" : "Mark as known")
                        .sensoryFeedback(.success, trigger: isKnown) { _, now in now }
                    }
                    Button { translatesSentences.toggle() } label: {
                        Image(systemName: "translate")
                            .font(.title3)
                            .foregroundStyle(translatesSentences ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                        .accessibilityLabel(translatesSentences ? "Hide sentence translation" : "Translate sentence")
                    Button(action: toggleSaved) {
                        Image(systemName: saved.isEmpty ? "bookmark" : "bookmark.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                        .accessibilityLabel(saved.isEmpty ? "Save word" : "Remove saved word")
                        .disabled(entries == nil)
                        .sensoryFeedback(.success, trigger: saved.isEmpty) { _, isEmpty in !isEmpty }
                }
            }
            .contentShape(.rect)
            // High priority, so a swipe that starts on a button doesn't also press it.
            .highPriorityGesture(swipe(fromText: false))
            if test == .question {
                question
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if translatesSentences { SentenceTranslation(sentence: word.sentence) }
                        if let entries {
                            if entries.isEmpty { Text("No dictionary entry").foregroundStyle(.secondary) }
                            ForEach(entries.prefix(4)) { entry in
                                VStack(alignment: .leading, spacing: 6) {
                                    if entry.reading != headReading { Text(entry.reading).font(.subheadline.weight(.semibold)) }
                                    senses(entry)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(drag > 0)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { isAtTop = $1 }
                .simultaneousGesture(swipe(fromText: true))
            }
            if test == .verdict { verdict }
        }
        .padding(18)
        .frame(height: 270)
        .background {
            RoundedRectangle(cornerRadius: 28)
                .fill(Color(.secondarySystemGroupedBackground))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        }
        .overlay(alignment: .top) {
            Capsule().fill(.tertiary).frame(width: 36, height: 5).padding(.top, 7).accessibilityHidden(true)
        }
        .offset(y: drag)
        .accessibilityAction(.escape, onClose)
        .task {
            entries = await TextAnalyzer.shared.lookup(lemma: word.lemma, surface: word.surface, reading: word.reading,
                                                          wordClass: word.wordClass)
        }
    }

    private var question: some View {
        VStack(alignment: .leading) {
            Text(word.sentence).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            Spacer()
            Button {
                test = .verdict
                session.endTest(word)
            } label: { Text("Show answer").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }

    private var verdict: some View {
        HStack(spacing: 12) {
            Button {
                session.setKnown(false, word, in: context)
                test = nil
            } label: { Text("Forgot").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
            Button {
                session.confirm(word, in: context)
                onClose()
            } label: { Text("Still know it").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
        }
    }

    private func swipe(fromText: Bool) -> some Gesture {
        // Global coordinates: the card itself moves with the finger.
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                let t = value.translation
                let moves = dragMovesCard ?? (t.height > abs(t.width) && (!fromText || isAtTop))
                dragMovesCard = moves
                if moves { drag = max(0, t.height) }
            }
            .onEnded { value in
                defer { dragMovesCard = nil }
                guard dragMovesCard == true else { return }
                if value.translation.height > 70 || value.predictedEndTranslation.height > 180 {
                    onClose()
                } else {
                    withAnimation(.snappy) { drag = 0 }
                }
            }
    }

    private func senses(_ entry: DictionaryEntry) -> some View {
        ForEach(Array(entry.senses.prefix(6).enumerated()), id: \.offset) { i, sense in
            VStack(alignment: .leading, spacing: 1) {
                if i == 0 || sense.pos != entry.senses[i - 1].pos {
                    Text(sense.pos.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(i + 1). \(sense.gloss.joined(separator: "; "))").font(.callout)
            }
        }
    }

    private var headReading: String {
        word.surface == word.lemma ? word.reading : entries?.first?.reading ?? " "
    }

    private var savedReading: String { headReading.trimmingCharacters(in: .whitespaces) }

    /// 角 (かど) and 角 (つの) are different words, so the spelling alone isn't enough.
    private var saved: [SavedWord] { sameSpelling.filter { $0.reading == savedReading } }

    private func toggleSaved() {
        if saved.isEmpty {
            let meaning = entries?.first?.senses.prefix(3).map { $0.gloss.joined(separator: "; ") }.joined(separator: "\n") ?? ""
            context.insert(SavedWord(term: word.lemma, reading: savedReading,
                                     meaning: meaning, sentence: word.sentence))
        } else {
            saved.forEach(context.delete)
        }
    }
}
