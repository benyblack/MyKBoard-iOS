import MyKBoardCore
import SwiftUI

/// Every word the keyboard has learned, to forget one at a time.
struct WordsView: View {
    @State private var words: [LearnedWord]?
    @State private var wanted = ""
    @State private var asking: LearnedWord?

    private var shown: [LearnedWord] {
        (words ?? []).filter { wanted.isEmpty || $0.word.localizedStandardContains(wanted) }
    }

    var body: some View {
        List(shown) { word in
            Button { asking = word } label: {
                HStack {
                    Text(word.word).fontWeight(word.own ? .semibold : .regular)
                    Spacer()
                    Text("\(word.lang.label) · \(word.count)").foregroundStyle(.secondary).font(.footnote)
                }
            }
            .foregroundStyle(.primary)
        }
        .overlay {
            if words == nil { ProgressView() } else if shown.isEmpty {
                ContentUnavailableView(wanted.isEmpty ? "No words yet" : "No such word", systemImage: "text.book.closed",
                                       description: wanted.isEmpty ? Text("Words you type appear here if the keyboard has full access. Those in bold are suggested only because you use them.") : nil)
            }
        }
        .searchable(text: $wanted)
        .navigationTitle("Learned words")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog(asking.map { Shared.forgetMessage($0.word, own: $0.own) } ?? "",
                            isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, titleVisibility: .visible, presenting: asking) { word in
            Button("Forget", role: .destructive) {
                Task {
                    try? await WordStore.shared.forget(word)
                    await load()
                }
            }
        }
    }

    private func load() async { words = (try? await WordStore.shared.words()) ?? [] }
}
