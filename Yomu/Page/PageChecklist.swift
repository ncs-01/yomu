import SwiftData
import SwiftUI

/// Every kanji word on the page, to check off the ones already learnt.
struct PageChecklist: View {
    let session: PageSession
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.kanjiWords) { word in
                        let isKnown = session.isKnown(word)
                        Button { session.setKnown(!isKnown, word, in: context) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(word.lemma).font(.title3.weight(.medium)).foregroundStyle(Color.primary)
                                Text(word.lemmaReading).foregroundStyle(Color.secondary)
                                Spacer()
                                Image(systemName: isKnown ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isKnown ? Color.accentColor : Color.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .accessibilityLabel("\(word.lemma), \(word.lemmaReading)")
                        .accessibilityAddTraits(isKnown ? .isSelected : [])
                    }
                } footer: {
                    Text("Words you check lose their furigana. On later pages they get a dot: tap one to test yourself.")
                }
            }
            .navigationTitle("Kanji on this page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
