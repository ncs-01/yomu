import SwiftData
import SwiftUI

@MainActor @Observable
final class PageSession: Identifiable {
    enum Status { case reading, ready, empty, failed }
    let id = UUID()
    let image: CGImage
    private(set) var status = Status.reading
    private(set) var words: [PageWord] = []
    var selection: PageWord?
    private var print: PageReader.Print?
    /// Goes up when the print or the corrections change, which makes analysis under way out of date.
    private var version = 0

    private var help = KnownWords()
    /// Words that joined the list from this page, by `PageWord.knownKey`.
    private var added: Set<String> = []
    private(set) var knownIDs: Set<Int> = []

    init(image: CGImage) { self.image = image }

    func isKnown(_ word: PageWord) -> Bool { help.known.contains(word.knownKey) }

    func setKnown(_ isKnown: Bool, _ word: PageWord, in context: ModelContext) {
        let key = word.knownKey
        entry(for: word, in: context).isKnown = isKnown
        try? context.save()
        if isKnown { help.known.insert(key); help.studying.remove(key) } else { help.known.remove(key); help.studying.insert(key) }
        updateIDs()
    }

    /// Opening a kanji word puts it on the study list, so it gets furigana from then on even within
    /// the kanji level. A word already marked known stays known.
    func lookedUp(_ word: PageWord, in context: ModelContext) {
        guard word.surface.containsKanji else { return }
        let entry = entry(for: word, in: context)
        entry.lookedUpAt = .now
        if entry.isKnown { try? context.save() } else { setKnown(false, word, in: context) }
    }

    func describe(_ word: PageWord, meaning: String, japanese: String?, in context: ModelContext) {
        guard let entry = LookedUpWord.find(word.knownKey, in: context) else { return }
        entry.meaning = meaning
        entry.japanese = japanese ?? ""
        try? context.save()
    }

    private func entry(for word: PageWord, in context: ModelContext) -> LookedUpWord {
        if let known = LookedUpWord.find(word.knownKey, in: context) { return known }
        let new = LookedUpWord(key: word.knownKey, term: word.lemma, reading: word.lemmaReading, phrase: word.phrase)
        context.insert(new)
        added.insert(word.knownKey)
        return new
    }

    func setLevel(_ level: KanjiLevel) {
        help.level = level
        updateIDs()
    }

    /// Fixes a reading here and wherever the page has the same word read the same way, and remembers it.
    func correct(_ word: PageWord, to reading: String, in context: ModelContext) async {
        guard reading != word.lemmaReading else { return }
        forget(word.knownKey, in: context)
        // A second fix in the same place replaces the first: that was a slip.
        let lemma = word.lemma
        for old in (try? context.fetch(FetchDescriptor<ReadingCorrection>(predicate: #Predicate { $0.lemma == lemma }))) ?? []
        where old.neighbours == word.neighbours { context.delete(old) }
        context.insert(ReadingCorrection(lemma: lemma, reading: reading, neighbours: word.neighbours))
        try? context.save()
        await ReadingCorrection.load(from: context)
        version += 1
        // The closer look may arrive meanwhile, so always finish with the latest print.
        while let print {
            let started = version, fresh = await PageReader.words(in: print)
            guard started == version else { continue }
            words = fresh
            break
        }
        updateIDs()
        if selection != nil { selection = self.word(inPlaceOf: word) }
    }

    private func word(inPlaceOf old: PageWord) -> PageWord? {
        guard let center = old.boxes.first?.center else { return nil }
        return words.first { $0.boxes.contains { $0.bounds.contains(center) } }
    }

    private func updateIDs() {
        let kanji = words.filter(\.isKanjiWord)
        knownIDs = Set(kanji.filter(help.covers).map(\.id))
    }

    private func show(_ reading: PageReader.Reading) {
        print = reading.print
        version += 1
        var fresh = reading.words
        PageLayout.keepSizes(of: words, in: &fresh) { $0 }
        words = fresh
        updateIDs()
    }

    /// Takes a misread word off the list, unless it was there before this page.
    private func forget(_ key: String, in context: ModelContext) {
        guard added.remove(key) != nil, let wrong = LookedUpWord.find(key, in: context), !wrong.isKnown else { return }
        context.delete(wrong)
        help.studying.remove(key)
        try? context.save()
    }

    /// The closer look may turn an open 主目 into 主目的: the card moves to the word now in its place.
    private func followSelection(in context: ModelContext) {
        // Every word opened so far may have been misread, not just the open one.
        let present = Set(words.map(\.knownKey))
        added.filter { !present.contains($0) }.forEach { forget($0, in: context) }
        updateIDs()
        if let old = selection { selection = word(inPlaceOf: old) }
    }

    /// Shows a first reading at once, then a closer one of the same photo.
    func read(knownFrom context: ModelContext) async {
        do {
            let first = try await PageReader.print(in: image)
            help = KnownWords(from: context)
            show(.init(print: first, words: await PageReader.words(in: first)))
            status = words.isEmpty ? .empty : .ready
            guard !words.isEmpty else { return }
            let second = try await PageReader.reread(image, first)
            while true {
                let started = version, words = await PageReader.words(in: second)
                try Task.checkCancellation()
                // A reading fixed meanwhile must be in it.
                guard started == version else { continue }
                show(.init(print: second, words: words))
                break
            }
            followSelection(in: context)
        } catch is CancellationError {
        } catch {
            if words.isEmpty { status = .failed }   // a failed second look leaves the first in place
        }
    }
}

enum ReadingMode: String { case reading, learning }

struct PageScreen: View {
    @Bindable var session: PageSession
    let onClose: () -> Void
    @AppStorage("readingMode") private var mode = ReadingMode.reading

    /// Called with true when a swipe to leave starts, false if it is abandoned.
    let onPeek: (Bool) -> Void
    @AppStorage("rubySize") private var rubySize = RubyGeometry.defaultSize
    @AppStorage("allowsOverlap") private var allowsOverlap = false
    @AppStorage("translatesSentences") private var translatesSentences = false
    @Environment(\.modelContext) private var context
    @AppStorage(KanjiLevel.key) private var level = KanjiLevel.none
    @State private var showsTextSize = false
    @State private var drag = CGSize.zero
    @State private var isLeaving = false

    var body: some View {
        page
            .overlay(alignment: .top) { topBar.opacity(isDragging ? 0 : 1) }
            .overlay(alignment: .bottom) {
                if let word = session.selection, !isDragging {
                    WordCard(word: word, session: session) { select(nil) }
                        .id("\(word.surface) \(word.lemma) \(word.reading)")   // a fresh card for a new word or a fixed reading
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.15), value: isDragging)
            .task { await session.read(knownFrom: context) }
            .onChange(of: level) { session.setLevel(level) }
            .task { if translatesSentences { await SentenceTranslator.shared.prepare() } }
            .sensoryFeedback(.selection, trigger: session.selection?.id)
            .accessibilityAction(.escape, onClose)
    }

    private var isDragging: Bool { drag != .zero }

    private var page: some View {
        PageCanvas(image: session.image, words: session.words, showsAllRuby: mode == .reading,
                   rubySize: rubySize, allowsOverlap: allowsOverlap, knownIDs: session.knownIDs,
                   selection: session.selection, onTap: select, onSwipe: swipe)
            .clipShape(.rect(cornerRadius: isDragging ? 40 : 0))
            .scaleEffect(1 - min(max(drag.height, 0) / 2400, 0.2))
            .offset(drag)
            .ignoresSafeArea()
    }

    private func select(_ word: PageWord?) {
        withAnimation(.snappy(duration: 0.25)) {
            session.selection = word?.id == session.selection?.id ? nil : word
        }
    }

    private func swipe(_ swipe: PageCanvasView.Swipe) {
        guard !isLeaving else { return }
        switch swipe {
        case .began: onPeek(true)
        case .moved(let translation): drag = translation
        case .cancelled:
            withAnimation(.snappy) { drag = .zero }
            onPeek(false)
        case .finished:
            isLeaving = true
            withAnimation(.easeIn(duration: 0.2)) { drag.height = 1200 } completion: { onClose() }
        }
    }

    private var textSizeButton: some View {
        Button("Furigana options", systemImage: "textformat.size") { showsTextSize = true }
            .labelStyle(.iconOnly)
            .font(.headline)
            .buttonStyle(GlassButtonStyle(width: 44))
            .popover(isPresented: $showsTextSize) {
                VStack(spacing: 8) {
                    Text("Kanji I can already read").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Picker("Kanji I can already read", selection: $level) {
                        ForEach(KanjiLevel.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Furigana appears only on words beyond this. Tap a bare word and it gets furigana from then on.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider().padding(.vertical, 4)
                    HStack(spacing: 14) {
                        Text("あ").font(.footnote)
                        Slider(value: $rubySize, in: RubyGeometry.sizes, step: 0.05) { Text("Furigana size") }
                        Text("あ").font(.title2)
                    }
                    Toggle("Allow overlap", isOn: $allowsOverlap).font(.subheadline)
                    Text(allowsOverlap ? "Large furigana may cover the next line." : "Kept clear of the next line.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Reset") { (rubySize, allowsOverlap) = (RubyGeometry.defaultSize, false) }
                        .font(.footnote)
                        .disabled(rubySize == RubyGeometry.defaultSize && !allowsOverlap)
                }
                .padding(18)
                .frame(width: 290)
                .presentationCompactAdaptation(.popover)
            }
    }

    private var topBar: some View {
        HStack {
            Button("Close page", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .font(.headline)
                .buttonStyle(GlassButtonStyle(width: 44))
            Spacer()
            statusPill
            Spacer()
            textSizeButton
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var statusPill: some View {
        switch session.status {
        case .reading: pill { ProgressView().controlSize(.small) }
        case .ready: EmptyView()
        case .empty: pill { Text("No Japanese text found") }
        case .failed: pill { Text("Couldn’t read this page") }
        }
    }

    private func pill(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .glassEffect(.regular, in: .capsule)
    }
}
