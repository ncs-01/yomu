import SwiftData
import SwiftUI

/// Opening it is what puts a kanji word on the study list.
struct WordCard: View {
    let word: PageWord
    let session: PageSession
    let onClose: () -> Void
    @Environment(\.modelContext) private var context
    /// Stays on from word to word until switched off.
    @AppStorage("translatesSentences") private var translatesSentences = false
    @AppStorage("showsMeaning") private var showsMeaning = true
    @AppStorage("showsJapanese") private var showsJapanese = false
    @State private var japanese: String?
    @State private var entries: [DictionaryEntry]?
    @State private var alternatives: [String] = []
    @State private var asksForReading = false
    @State private var typedReading = ""
    @State private var drag: CGFloat = 0
    @State private var isAtTop = true
    /// Decided when a drag over the definitions begins: does it move the card or scroll the text?
    @State private var dragMovesCard: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headReading.isEmpty ? "Reading unknown" : headReading)
                        .font(headReading.isEmpty ? .headline : .largeTitle.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if headReading != word.lemma { Text(word.lemma).font(.title3).foregroundStyle(.secondary) }
                    if word.surface != word.lemma {
                        Text("On page: \(word.surface)（\(word.reading)）").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if word.surface.containsKanji {
                    let isKnown = session.isKnown(word)
                    Button { session.setKnown(!isKnown, word, in: context) } label: {
                        Image(systemName: isKnown ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(isKnown ? "Move back to study list" : "Mark as known")
                    .sensoryFeedback(.success, trigger: isKnown) { _, now in now }
                }
            }
            .contentShape(.rect)
            // High priority, so a swipe that starts on a button doesn't also press it.
            .highPriorityGesture(swipe(fromText: false))
            if word.surface.containsKanji { otherReadings }
            HStack {
                Button { withAnimation(.snappy) { showsMeaning.toggle() } } label: {
                    Label("Meaning", systemImage: showsMeaning ? "chevron.down" : "chevron.right").frame(minHeight: 36)
                }
                .accessibilityLabel(showsMeaning ? "Hide meaning" : "Show meaning")
                Spacer()
                if showsMeaning {
                    if japanese != nil {
                        Button("日本語") { showsJapanese.toggle() }
                            .foregroundStyle(showsJapanese ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .frame(minWidth: 44, minHeight: 36)
                            .accessibilityLabel(showsJapanese ? "Hide Japanese definition" : "Show Japanese definition")
                    }
                    Button { translatesSentences.toggle() } label: {
                        Image(systemName: "translate")
                            .foregroundStyle(translatesSentences ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .frame(width: 44, height: 36)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(translatesSentences ? "Hide sentence translation" : "Translate sentence")
                }
            }
            .font(.subheadline)
            .contentShape(.rect)
            .highPriorityGesture(swipe(fromText: false))
            if showsMeaning {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if translatesSentences { SentenceTranslation(sentence: word.sentence).id(word.sentence) }
                        if showsJapanese, let japanese { Text(japanese).font(.body) }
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
        }
        .padding(18)
        .frame(height: showsMeaning ? 330 : nil)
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
            if word.surface.containsKanji {
                alternatives = await TextAnalyzer.shared.alternatives(lemma: word.lemma, reading: word.lemmaReading)
                    .filter { FuriganaAligner.inflect(lemma: word.lemma, reading: $0, surface: word.surface) != nil }
            }
            entries = await TextAnalyzer.shared.lookup(lemma: word.lemma, surface: word.surface, reading: word.reading,
                                                          wordClass: word.wordClass)
            japanese = await TextAnalyzer.shared.japanese(lemma: word.lemma, reading: headReading)
            let meaning = entries?.first?.senses.prefix(2).map { $0.gloss.prefix(3).joined(separator: "; ") }.joined(separator: "\n") ?? ""
            // The first tap of a double tap opens the card for a moment; zooming isn't looking a word up.
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            session.lookedUp(word, in: context)
            session.describe(word, meaning: meaning, japanese: japanese, in: context)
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

    private var headReading: String { word.surface == word.lemma ? word.reading : word.lemmaReading }

    /// One tap fixes a wrong reading, here and on later pages.
    private var otherReadings: some View {
        // As many as fit. Not a scroll view, which would swallow the swipe that closes the card.
        ViewThatFits(in: .horizontal) {
            ForEach((0...alternatives.count).reversed(), id: \.self) { count in
                HStack(spacing: 8) {
                    ForEach(alternatives.prefix(count), id: \.self) { reading in
                        Button(reading) { correct(to: reading) }.accessibilityLabel("Read as \(reading)")
                    }
                    Button("Other…") { asksForReading = true }.accessibilityLabel("Type the right reading")
                }
                .fixedSize()
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .highPriorityGesture(swipe(fromText: false))
        .alert("How is \(word.lemma) read?", isPresented: $asksForReading) {
            TextField("ひらがな", text: $typedReading)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let typed = typedReading.trimmingCharacters(in: .whitespaces).hiragana
                // Must be kana, and fit around the kana in the word itself.
                if !typed.isEmpty, typed.allSatisfy(\.isKana),
                   FuriganaAligner.inflect(lemma: word.lemma, reading: typed, surface: word.surface) != nil { correct(to: typed) }
            }
        }
    }

    private func correct(to reading: String) {
        Task { await session.correct(word, to: reading, in: context) }
    }
}
