//
//  LearnedWordsView.swift
//  AkkharaKeyboard
//
//  The words the keyboard learned from typing, listed so the user can remove
//  any of them. The keyboard mirrors them into the App Group when it saves
//  (SharedStore.learnedWords); removals go back the same way and the keyboard
//  applies them the next time it opens.
//

import SwiftUI

struct LearnedWordsView: View {
    /// Most-used first; kept words (no count) last.
    @State private var words = SharedStore.learnedWords
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        .map(\.key)
    @State private var query = ""

    private var shown: [String] {
        query.isEmpty ? words : words.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                // Neither .onDelete nor a .destructive role: on iOS 27 both let
                // UIKit drop the row before SwiftUI diffs the list, and the two
                // item counts disagree (UICollectionView crash). A plain red
                // button leaves the removal to the data change alone.
                ForEach(shown, id: \.self) { word in
                    Text(word)
                        .swipeActions {
                            Button { remove(word) } label: { Label("Delete", systemImage: "trash") }
                                .tint(.red)
                        }
                }
            } footer: {
                Text(words.isEmpty
                     ? "Nothing learned yet. As you type Khmer, the words you use appear here."
                     : "Swipe a word to remove it. The keyboard forgets it the next time it opens. Saved roman spellings live in the custom dictionary.")
            }
        }
        .searchable(text: $query, prompt: "Search learned words")
        .navigationTitle("Learned Words")
    }

    private func remove(_ word: String) {
        words.removeAll { $0 == word }
        SharedStore.learnedWordRemovals.append(word)
        var mirror = SharedStore.learnedWords
        mirror[word] = nil
        SharedStore.learnedWords = mirror
    }
}

#Preview {
    NavigationStack {
        LearnedWordsView()
    }
}
