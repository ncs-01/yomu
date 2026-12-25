import SwiftUI
import Translation

/// Keeps one translation session warm and remembers results, so moving between words is instant.
@MainActor
final class SentenceTranslator {
    static let shared = SentenceTranslator()
    static let source = Locale.Language(identifier: "ja"), target = Locale.Language(identifier: "en")
    private var session: TranslationSession?
    private var cache: [String: String] = [:]

    /// Does nothing until the Japanese download is on the phone; the view asks for that.
    func prepare() async {
        guard session == nil else { return }
        let candidate = TranslationSession(installedSource: Self.source, target: Self.target)
        guard await candidate.isReady else { return }
        try? await candidate.prepareTranslation()
        session = candidate
    }

    /// Nil if there is no ready session yet.
    func translation(of sentence: String) async -> String? {
        if let known = cache[sentence] { return known }
        await prepare()
        guard let text = try? await session?.translate(sentence).targetText else { return nil }
        remember(text, for: sentence)
        return text
    }

    func remember(_ text: String, for sentence: String) {
        if cache.count > 300 { cache.removeAll() }
        cache[sentence] = text
    }
}

/// The sentence around a word, translated on device by Apple's Translation framework.
/// iOS offers to download Japanese the first time.
struct SentenceTranslation: View {
    let sentence: String
    @State private var translation: String?
    @State private var failed = false
    /// Set only when the languages aren't installed yet: this route can offer the download.
    @State private var download: TranslationSession.Configuration?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(sentence).font(.footnote).foregroundStyle(.secondary)
            if let translation {
                Text(translation).font(.callout).textSelection(.enabled)
            } else if failed {
                Text("Translation isn’t available right now.").font(.callout).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task {
            if let text = await SentenceTranslator.shared.translation(of: sentence) {
                translation = text
            } else if !Task.isCancelled {
                download = .init(source: SentenceTranslator.source, target: SentenceTranslator.target)
            }
        }
        .translationTask(download) { session in
            do {
                let text = try await session.translate(sentence).targetText
                SentenceTranslator.shared.remember(text, for: sentence)
                translation = text
            } catch {
                failed = !Task.isCancelled
            }
        }
    }
}
