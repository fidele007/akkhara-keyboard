// Which words the system spell checker accepts, for typo_bench.py.
//
//     swift tools/latin_ngrams/spellcheck.swift en < words.txt
//
// Reads one word per line and prints 1 (accepted) or 0 (misspelled) per line.
// macOS's NSSpellChecker uses the same dictionaries as the keyboard's
// UITextChecker, so the bench's "misspelled" matches what the keyboard would
// auto-correct.

import AppKit

let language = CommandLine.arguments.dropFirst().first ?? "en"
let checker = NSSpellChecker.shared
var output = ""
while let word = readLine() {
    let range = checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                      inSpellDocumentWithTag: 0, wordCount: nil)
    output += range.location == NSNotFound ? "1\n" : "0\n"
}
print(output, terminator: "")
