import SwiftUI

struct FlashcardsScreen: View {
    let words: [SavedWord]
    @State private var index = 0
    @State private var isRevealed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if index < words.count { card(words[index]) } else {
                    ContentUnavailableView("All done", systemImage: "checkmark.circle",
                                           description: Text("\(words.count) reviewed"))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    if index < words.count { Text("\(index + 1) of \(words.count)").foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func card(_ word: SavedWord) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Text(word.reading).font(.title2).foregroundStyle(.secondary).opacity(isRevealed ? 1 : 0)
            Text(word.term).font(.system(size: 52, weight: .semibold)).minimumScaleFactor(0.4).lineLimit(1)
            Text(word.sentence).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(word.meaning).multilineTextAlignment(.center).opacity(isRevealed ? 1 : 0)
            Spacer()
            if isRevealed {
                HStack(spacing: 12) {
                    answer("Again", remembered: false).buttonStyle(.bordered)
                    answer("Got it", remembered: true).buttonStyle(.borderedProminent)
                }
            } else {
                Button { isRevealed = true } label: { Text("Show answer").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .padding(24)
        .contentShape(.rect)
        .onTapGesture { isRevealed = true }
    }

    private func answer(_ title: String, remembered: Bool) -> some View {
        Button {
            words[index].review(remembered: remembered)
            isRevealed = false
            index += 1
        } label: { Text(title).frame(maxWidth: .infinity) }
    }
}
