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

    /// Each kanji word once, in reading order.
    private(set) var kanjiWords: [PageWord] = []
    /// Words on this page that are checked off, by `PageWord.knownKey`.
    private var knownKeys: Set<String> = []
    /// Those due a test and not yet answered on this page.
    private var testKeys: Set<String> = []
    private(set) var knownIDs: Set<Int> = []
    private(set) var testIDs: Set<Int> = []

    init(image: CGImage) { self.image = image }

    func isKnown(_ word: PageWord) -> Bool { knownIDs.contains(word.id) }
    func isTest(_ word: PageWord) -> Bool { testIDs.contains(word.id) }

    func setKnown(_ known: Bool, _ word: PageWord, in context: ModelContext) {
        let key = word.knownKey
        try? context.delete(model: KnownWord.self, where: #Predicate { $0.key == key })
        if known { context.insert(KnownWord(key: key, term: word.lemma, reading: word.lemmaReading)) }
        try? context.save()
        if known { knownKeys.insert(key) } else { knownKeys.remove(key) }
        testKeys.remove(key)
        updateIDs()
    }

    /// The answer has been shown, so the word can't be tested again on this page.
    func endTest(_ word: PageWord) {
        testKeys.remove(word.knownKey)
        updateIDs()
    }

    func confirm(_ word: PageWord, in context: ModelContext) {
        let key = word.knownKey
        for known in (try? context.fetch(FetchDescriptor<KnownWord>(predicate: #Predicate { $0.key == key }))) ?? [] {
            known.confirmedAt = .now
            known.timesConfirmed += 1
        }
        try? context.save()
    }

    private func loadKnown(from context: ModelContext) {
        let known = (try? context.fetch(FetchDescriptor<KnownWord>())) ?? []
        var seen = Set<String>()
        kanjiWords = words.filter { $0.isKanjiWord && seen.insert($0.knownKey).inserted }
        knownKeys = seen.intersection(known.map(\.key))
        testKeys = seen.intersection(known.filter { $0.isDue() }.map(\.key))
        updateIDs()
    }

    private func updateIDs() {
        let kanji = words.filter(\.isKanjiWord).map { (id: $0.id, key: $0.knownKey) }
        knownIDs = Set(kanji.filter { knownKeys.contains($0.key) }.map(\.id))
        testIDs = Set(kanji.filter { testKeys.contains($0.key) }.map(\.id))
    }

    func read(knownFrom context: ModelContext) async {
        do {
            words = try await PageReader.read(image)
            loadKnown(from: context)
            status = words.isEmpty ? .empty : .ready
        } catch is CancellationError {
        } catch {
            status = .failed
        }
    }
}

enum ReadingMode: String, CaseIterable {
    case reading, learning
    var title: String { self == .reading ? "Read" : "Learn" }
}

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
    @State private var showsChecklist = false
    @State private var showsTextSize = false
    @State private var drag = CGSize.zero
    @State private var isLeaving = false

    var body: some View {
        page
            .overlay(alignment: .top) { topBar.opacity(isDragging ? 0 : 1) }
            .overlay(alignment: .bottom) {
                if let word = session.selection, !isDragging {
                    WordCard(word: word, session: session) { select(nil) }
                        .id(word.id)
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.15), value: isDragging)
            .task { await session.read(knownFrom: context) }
            .task { if translatesSentences { await SentenceTranslator.shared.prepare() } }
            .sensoryFeedback(.selection, trigger: session.selection?.id)
            .accessibilityAction(.escape, onClose)
    }

    private var isDragging: Bool { drag != .zero }

    private var page: some View {
        PageCanvas(image: session.image, words: session.words, showsAllRuby: mode == .reading,
                   rubySize: rubySize, allowsOverlap: allowsOverlap, knownIDs: session.knownIDs, testIDs: session.testIDs,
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
        Button("Furigana size", systemImage: "textformat.size") { showsTextSize = true }
            .labelStyle(.iconOnly)
            .font(.headline)
            .buttonStyle(GlassButtonStyle(width: 44))
            .popover(isPresented: $showsTextSize) {
                VStack(spacing: 8) {
                    HStack(spacing: 14) {
                        Text("あ").font(.footnote)
                        Slider(value: $rubySize, in: RubyGeometry.sizes, step: 0.05) { Text("Furigana size") }
                        Text("あ").font(.title2)
                    }
                    Toggle("Allow overlap", isOn: $allowsOverlap).font(.subheadline)
                    Text(allowsOverlap ? "Large furigana may cover the next line." : "Limited by the space between lines.")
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
            if !session.kanjiWords.isEmpty {
                Button("Kanji on this page", systemImage: "checklist") { showsChecklist = true }
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .buttonStyle(GlassButtonStyle(width: 44))
                    .sheet(isPresented: $showsChecklist) { PageChecklist(session: session) }
            }
            textSizeButton
            Button(mode.title, systemImage: mode == .reading ? "eye" : "eye.slash") {
                mode = mode == .reading ? .learning : .reading
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(GlassButtonStyle())
            .accessibilityLabel(mode == .reading ? "Reading Mode, furigana shown" : "Learning Mode, furigana hidden")
            .accessibilityHint("Switches modes")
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
