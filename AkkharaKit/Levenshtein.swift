//
//  Levenshtein.swift
//  AkkharaKit
//
//  Keyboard-aware edit distance, ported from the Android Levenshtein class.
//  Substituting a character for a physically adjacent key costs 1; any other
//  substitution costs 2; insertions/deletions cost 1. This biases corrections
//  toward likely fat-finger mistakes.
//
//  Operates on Unicode scalars, not Characters: Swift graphemes cluster Khmer
//  base + combining marks (e.g. "ស្តី" is 2 Characters but 4 scalars), which
//  would both shrink edit distances and defeat the per-key neighbor table.
//  Scalars match the Android implementation's UTF-16 units for this data.
//

import Foundation

enum Levenshtein {

    /// Neighbouring keys per character (QWERTY + the Khmer layout), used to make
    /// adjacent-key substitutions cheap.
    private static let neighbors: [Unicode.Scalar: Set<Unicode.Scalar>] = build([
        // QWERTY
        ("q", "wa"), ("w", "esaq"), ("e", "rdsw"), ("r", "tfde"), ("t", "ygfr"),
        // "y"/"i" aren't QWERTY-adjacent, but they're the same cheap
        // substitution in Khmer romanisation ("-dey" vs "-di" style endings
        // are used interchangeably for the same vowel), so treat them as
        // neighbors here too.
        ("y", "uhgti"), ("u", "ijhy"), ("i", "okjuy"), ("o", "plki"), ("p", "lo"),
        ("a", "qwsz"), ("s", "wedxza"), ("d", "erfcxs"), ("f", "rtgvcd"), ("g", "tyhbvf"),
        ("h", "yujnbg"), ("j", "uikmnh"), ("k", "iolmj"), ("l", "opk"),
        ("z", "asx"), ("x", "sdcz"), ("c", "dfvx"), ("v", "fgbc"), ("b", "ghnv"),
        ("n", "hjmb"), ("m", "jkn"),
        // Khmer — main layer
        ("ំ", "េាៃ"), ("េ", "ំាៃែស"), ("ែ", "េៃសដរ"), ("រ", "ែសដងត"), ("ត", "រដងយទ"),
        ("យ", "តងទុ្"), ("ុ", "យទ្ញិ"), ("ិ", "ុ្ញីក"), ("ី", "ិញកល់"), ("់", "ីកល"),
        ("ា", "ំេៃ"), ("ៃ", "ាំេែសើ"), ("ស", "ៃេែើដរច"), ("ដ", "សែរចងតជ"), ("ង", "ដរតជយទព"),
        ("ទ", "ងតយពុ្ប"), ("្", "ទយុបញិន"), ("ញ", "្ុិនីកម"), ("ក", "ញិីមល់"), ("ល", "កី់"),
        ("ើ", "ៃសច"), ("ច", "ើសដជ"), ("ជ", "ចដងព"), ("ព", "ជងទប"), ("ប", "ពទ្ន"),
        ("ន", "ប្ញម"), ("ម", "នញក"),
        // Khmer — shift layer
        ("ឈ", "ឆៀឿ"), ("ឆ", "ឈៀឿឹឌ"), ("ឹ", "ឆឿឌឺធ"), ("ឺ", "ឹឌធួថ"), ("ួ", "ឺធថូអ"),
        ("ូ", "ួថដោះ"), ("ោ", "ូដះៅហ"), ("ៅ", "ោះហភគ"), ("ភ", "ៅហគផឡ"), ("ផ", "ភគឡ"),
        ("ៀ", "ឈឆឿ"), ("ឿ", "ៀឈឆឹឌឋ"), ("ឌ", "ឿឆឹឋឺធឍ"), ("ធ", "ឌឹឺឍួថខ"), ("ថ", "ធឺួខូអឃ"),
        ("អ", "ថួូឃោះវ"), ("ះ", "អូោវៅហណ"), ("ហ", "ះោៅណភគឲ"), ("គ", "ហៅភឲផឡ"), ("ឡ", "គភផ"),
        ("ឋ", "ឿឌឍ"), ("ឍ", "ឋឌធខ"), ("ខ", "ឍធថឃ"), ("ឃ", "ខថអវ"), ("វ", "ឃអះណ"),
        ("ណ", "វះហឲ"), ("ឲ", "ណហគ"),
        // Khmer — look-alikes, confused in real text as often as neighbouring
        // keys (subscript ្ឋ / ្ធ, ស៊ី typed សុី, ៍ / ៏ / ៌). Mined from web
        // text by tools/khmer_ngrams/mine_typos.py.
        ("ឋ", "ធ"), ("៊", "៉ុ"), ("ណ", "ន"), ("ិ", "ឹ"), ("ត", "ថ"), ("ឧ", "ឩ"), ("៍", "៏៌"), ("៏", "៌"),
        // Latin accents: a missing or wrong accent is one slip (etait, ca,
        // dèjà), like a neighbouring key. Mirrored in tools/latin_ngrams/evaluate.py.
        ("é", "eèêë"), ("è", "eéêë"), ("ê", "eéèë"), ("ë", "eéèê"),
        ("à", "aâä"), ("â", "aàä"), ("ä", "aàâ"), ("ç", "c"),
        ("ù", "uûü"), ("û", "uùü"), ("ü", "uùû"), ("î", "iï"), ("ï", "iî"),
        ("ô", "oö"), ("ö", "oô"), ("ÿ", "y"), ("ñ", "n"),
    ])

    private static func build(_ pairs: [(Character, String)]) -> [Unicode.Scalar: Set<Unicode.Scalar>] {
        var map: [Unicode.Scalar: Set<Unicode.Scalar>] = [:]
        for (key, chars) in pairs {
            map[key.unicodeScalars.first!] = Set(chars.unicodeScalars)
        }
        // Symmetrise: the hand-written Khmer layers list many pairs in only one
        // direction, which made the distance asymmetric. BK-tree pruning relies
        // on a true metric, so ensure a↔b for every listed pair. (This diverges
        // from the Android table on purpose — the asymmetry there is a bug that
        // silently drops valid correction candidates.)
        for (key, chars) in map {
            for other in chars {
                map[other, default: []].insert(key)
            }
        }
        return map
    }

    /// The keys next to `character` (one slip away), in a fixed order.
    static func neighbours(of character: Character) -> [Character] {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return [] }
        return (neighbors[scalar] ?? []).map(Character.init).sorted()
    }

    private static func costOfSubstitution(_ a: Unicode.Scalar, _ b: Unicode.Scalar) -> Int {
        if a == b { return 0 }
        if neighbors[a]?.contains(b) == true { return 1 }
        return 2
    }

    /// Edit distance between two words using the keyboard-aware substitution cost.
    static func distance(_ lhs: [Unicode.Scalar], _ rhs: [Unicode.Scalar]) -> Int {
        if lhs == rhs { return 0 }
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }

        let lhsLength = lhs.count + 1
        var cost = Array(0..<lhsLength)
        var newCost = Array(repeating: 0, count: lhsLength)

        for i in 1..<(rhs.count + 1) {
            newCost[0] = i
            for j in 1..<lhsLength {
                let replace = cost[j - 1] + costOfSubstitution(lhs[j - 1], rhs[i - 1])
                let insert = cost[j] + 1
                let delete = newCost[j - 1] + 1
                newCost[j] = min(insert, delete, replace)
            }
            swap(&cost, &newCost)
        }
        return cost[lhsLength - 1]
    }

    /// How many typos turn `word` into `typed`: `distance`, except that two
    /// neighbouring letters typed in swapped order ("teh" for "the") count
    /// as one typo, not two. Not a metric (the triangle inequality can
    /// fail), so it ranks candidates a BK-tree search found but never
    /// drives the search itself.
    static func typoDistance(_ typed: [Unicode.Scalar], _ word: [Unicode.Scalar]) -> Int {
        if typed == word { return 0 }
        if typed.isEmpty { return word.count }
        if word.isEmpty { return typed.count }
        let columns = word.count + 1
        var table = Array(repeating: Array(repeating: 0, count: columns), count: typed.count + 1)
        for i in 0...typed.count { table[i][0] = i }
        for j in 0...word.count { table[0][j] = j }
        for i in 1...typed.count {
            for j in 1...word.count {
                var best = min(table[i - 1][j] + 1, table[i][j - 1] + 1,
                               table[i - 1][j - 1] + costOfSubstitution(typed[i - 1], word[j - 1]))
                if i > 1, j > 1, typed[i - 1] == word[j - 2], typed[i - 2] == word[j - 1],
                   typed[i - 1] != typed[i - 2] {
                    best = min(best, table[i - 2][j - 2] + 1)
                }
                table[i][j] = best
            }
        }
        return table[typed.count][word.count]
    }
}
