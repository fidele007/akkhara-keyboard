//
//  LearnedWordsView.swift
//  AkkharaKeyboard
//
//  The words the keyboard learned from typing, and the corrections picks from
//  the bar taught it, listed so the user can remove any of them. The keyboard mirrors them into the App Group when it saves
//  (SharedStore.learnedWords); removals go back the same way and the keyboard
//  applies them the next time it opens.
//

import SwiftUI

struct LearnedWordsView: View {
    /// Most-used first; kept words (no count) last.
    @State private var words = SharedStore.learnedWords
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        .map(\.key)
    @State private var corrections = SharedStore.learnedCorrections.sorted { $0.key < $1.key }
        .map { Correction(typed: $0.key, word: $0.value) }
    @State private var query = ""

    private struct Correction: Identifiable {
        let typed, word: String
        var id: String { text }
        var text: String { "\(typed) → \(word)" }
    }

    private var shownCorrections: [Correction] {
        query.isEmpty ? corrections : corrections.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private var shown: [String] {
        query.isEmpty ? words : words.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if !shownCorrections.isEmpty {
                Section {
                    ForEach(shownCorrections) { Text(verbatim: $0.text) }
                        .onDelete(perform: removeCorrections)
                } header: {
                    Text("Learned corrections")
                } footer: {
                    Text("Corrections you taught by picking a word from the bar. Undoing one while typing removes it too.")
                }
            }
            Section {
                ForEach(shown, id: \.self) { word in
                    Text(word)
                }
                .onDelete(perform: remove)
            } footer: {
                Text(words.isEmpty
                     ? "Nothing learned yet. Words you type that aren't in the dictionary appear here."
                     : "Swipe a word to remove it. The keyboard forgets it the next time it opens. Saved roman spellings live in the custom dictionary.")
            }
        }
        // A fresh list per search: on iOS 27, once the search filters rows out
        // of a live list, the next swipe-delete is applied twice (UIKit drops
        // the row, then SwiftUI's diff deletes it again) and the app crashes.
        .id(query)
        .searchable(text: $query, prompt: "Search learned words")
        .navigationTitle("Learned Words")
    }

    private func removeCorrections(at offsets: IndexSet) {
        let removed = offsets.map { shownCorrections[$0].typed }
        corrections.removeAll { removed.contains($0.typed) }
        SharedStore.learnedCorrectionRemovals += removed
        SharedStore.learnedCorrections = SharedStore.learnedCorrections.filter { !removed.contains($0.key) }
    }

    private func remove(at offsets: IndexSet) {
        let removed = offsets.map { shown[$0] }
        words.removeAll(where: removed.contains)
        SharedStore.learnedWordRemovals += removed
        var mirror = SharedStore.learnedWords
        for word in removed { mirror[word] = nil }
        SharedStore.learnedWords = mirror
    }
}

#Preview {
    NavigationStack {
        LearnedWordsView()
    }
}
