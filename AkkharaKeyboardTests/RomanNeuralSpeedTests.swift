import CoreML
import XCTest
@testable import AkkharaKeyboard

/// What the Khmer model costs per keystroke of roman typing: RomanRanker over
/// the shipped dictionary with and without the model's fit, as AkkharaCorrector
/// calls it, and the next words after each word. Prints the timings.
final class RomanNeuralSpeedTests: XCTestCase {

    func testRankingCostPerKeystroke() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: root.appendingPathComponent(
            "AkkharaKeyboardExtension/akkhara.sqlite").path))
        let folder = root.appendingPathComponent("AkkharaKit/NeuralLM")
        let model = try NeuralLM.khmer ?? XCTUnwrap(NeuralLM(
            model: MLModel.compileModel(at: folder.appendingPathComponent("KhmerWordLSTM.mlpackage")),
            vocabulary: folder.appendingPathComponent("KhmerWordLSTM_vocab.txt")))

        var entries: [(roman: String, word: String)] = []
        var unigrams: [String: Int] = [:]
        dictionary.forEachUnigram(lang: AkkharaDictionary.langKhmer) { word, other, count in
            unigrams[word] = count
            for variant in other.split(separator: ",") {
                let roman = variant.trimmingCharacters(in: .whitespaces).lowercased()
                if !roman.isEmpty { entries.append((roman, word)) }
            }
        }
        let ranker = RomanRanker(entries: entries, counts: unigrams)
        let counts: ([String], Int32) -> [String: Int] = {
            dictionary.counts(for: $0, gram: $1, lang: AkkharaDictionary.langKhmer)
        }

        // "I want to go to the market with my two friends."
        let sentence: [(roman: String, word: String)] = [
            ("knhom", "ខ្ញុំ"), ("chong", "ចង់"), ("tov", "ទៅ"), ("phsar", "ផ្សារ"), ("jea", "ជា"),
            ("moy", "មួយ"), ("mit", "មិត្ត"), ("pi", "ពីរ"), ("neak", "នាក់"),
        ]
        var plain: [Double] = [], fitted: [Double] = [], next: [Double] = []
        func time(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }
        var left: [String] = []
        var firstModelStep: Double?
        for (roman, word) in sentence {
            let (one, two) = (left.count >= 2 ? left[left.count - 2] : "<s>", left.last ?? "<s>")
            for end in 1...roman.count {
                let typed = String(roman.prefix(end))
                let fuzzy = ranker.isSpelling(typed) ? [(roman: typed, distance: 0)] : []
                plain.append(time {
                    _ = ranker.rank(typed, fuzzy: fuzzy, prevOne: one, prevTwo: two, counts: counts, limit: nil)
                })
                let elapsed = time {
                    _ = ranker.rank(typed, fuzzy: fuzzy, prevOne: one, prevTwo: two, counts: counts,
                                    fit: { model.probabilities(of: $0, after: left) ?? [:] }, limit: nil)
                }
                if firstModelStep == nil { firstModelStep = elapsed } else { fitted.append(elapsed) }
            }
            left.append(word)
            next.append(time { _ = model.nextWords(after: left, limit: 20) })
        }

        func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }
        func line(_ name: String, _ xs: [Double]) -> String {
            String(format: "%@: median %.2f ms, max %.2f ms over %d", name, median(xs), xs.max() ?? 0, xs.count)
        }
        print("RomanNeuralSpeed " + line("n-gram ranking", plain))
        print("RomanNeuralSpeed " + line("with the model", fitted))
        print("RomanNeuralSpeed " + String(format: "first keystroke with the model (loads it): %.1f ms", firstModelStep ?? 0))
        print("RomanNeuralSpeed " + line("next words", next))
        // A keystroke must stay well inside a frame or two.
        XCTAssertLessThan(median(fitted), 30)
    }
}
