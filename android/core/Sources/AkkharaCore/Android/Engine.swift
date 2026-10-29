//
//  Engine.swift
//  AkkharaCore (Android)
//
//  The engine's requests from the Kotlin keyboard, as JSON: JNI.swift
//  passes each one here. Threads as on iOS: "suggest" and "settled" run on
//  the keyboard's suggestion thread, everything else on the main thread,
//  where AkkharaCorrector keeps its main-thread-only state.
//

import Foundation

enum Engine {
    static let typing = TypingEngine()

    /// The newest suggestion request; older ones stop at their next check
    /// (SearchCancellation), as a keystroke supersedes the last on iOS.
    private static var latest: Int64 = 0
    private static let latestLock = NSLock()

    static func supersede(by generation: Int64) {
        latestLock.withLock { latest = generation }
    }

    private static func isCurrent(_ generation: Int64) -> Bool {
        latestLock.withLock { latest == generation }
    }

    struct Request: Decodable {
        let op: String
        var settings: SharedStore.Settings?
        var before: String?
        var language: String?
        var page: String?
        var midWord: Bool?
        var correctable: Bool?
        var generation: Int64?
        var picked: [String]?
        var applied: String?
        var words: [String]?
        var word: String?
        var prevOne: String?
        var prevTwo: String?
        var correction: String?
        var text: String?
        var after: String?
        var areNextWords: Bool?
        var learns: Bool?
        var pendingWord: String?
        var pendingCorrection: String?
        var revertWord: String?
        var revertCorrection: String?
        var settledWord: String?
        var settledCorrection: String?
    }

    static func handle(_ data: Data) -> Data {
        do {
            let request = try JSONDecoder().decode(Request.self, from: data)
            return try JSONSerialization.data(withJSONObject: respond(to: request))
        } catch {
            return Data(#"{"error":"\#(error)"}"#.utf8)
        }
    }

    private static func respond(to request: Request) throws -> Any {
        let before = request.before ?? ""
        let language: KeyboardLanguage = request.language == "english" ? .english : .khmer
        switch request.op {
        case "configure":
            if let settings = request.settings { SharedStore.settings = settings }
            KeyboardLayouts.khmerLayout = SharedStore.selectedLayout
            AkkharaCorrector.shared.refreshIfNeeded()
            return [:]

        case "grid":
            let page: KeyboardPage = switch request.page {
            case "shift": .shift
            case "symbol": .symbol
            case "symbolShift": .symbolShift
            case "number": .number
            default: .normal
            }
            // The diacritic key follows the letter before the cursor.
            let mark = TypingRules.diacriticMark(before: before)
            return KeyboardLayouts.grid(language: language, page: page).map { row in
                row.map { (language == .khmer && page == .normal ? TypingRules.adaptingDiacritic($0, to: mark) : $0).json }
            }

        case "shortcut":
            // What a key does to the text before it (handle(action:)): ា ា
            // → ាំ, ញ ំ → ខ្ញុំ, ។ ។ → ៕, and a second space → ". " or "។ ".
            let text = request.text ?? ""
            let shortcut: (replacing: Int, with: String)? = text == " "
                ? TypingRules.isPeriodShortcut(before: before) ? (1, language == .english ? ". " : "។ ") : nil
                : language == .khmer ? TypingRules.khmerShortcut(text, before: before) : nil
            return shortcut.map { ["replacing": $0.replacing, "with": $0.with] } ?? [:]

        case "emoji":
            return EmojiCatalog.categories.map { ["name": $0.name, "emoji": $0.emoji.map(\.text)] }

        case "suggest":
            // As KeyboardViewController.updateSuggestions decides it.
            let generation = request.generation ?? 0
            let allows = (request.correctable ?? true) && SharedStore.autoCorrectionEnabled && request.midWord != true
            let autocorrects = (english: allows && language == .english, khmer: allows,
                                roman: allows && SharedStore.romanCorrectionEnabled)
            let (suggestions, areNextWords, autocorrection) = SearchCancellation.run({ !isCurrent(generation) }) {
                typing.computeSuggestions(before: before, language: language, midWord: request.midWord ?? false,
                                          autocorrects: autocorrects, isCancelled: { !isCurrent(generation) })
            }
            var out: [String: Any] = ["nextWords": areNextWords, "current": isCurrent(generation)]
            // The bar as scheduleSuggestions lays it out: the typed Latin word
            // first, or the typed word in quotes then its correction.
            let typed = areNextWords ? "" : typing.composingContext(before: before).word
            var bar: [String]
            if let autocorrection {
                out["autocorrection"] = ["word": autocorrection.word, "correction": autocorrection.correction,
                                         "before": autocorrection.before]
            }
            if let autocorrection, !KhmerAutocorrect.looksSame(autocorrection.word, autocorrection.correction) {
                bar = [autocorrection.word, autocorrection.correction]
                    + suggestions.filter { $0 != autocorrection.correction }
                out["quote"] = autocorrection.word
                out["highlight"] = autocorrection.correction
            } else {
                let offersTyped = !TypingEngine.containsKhmer(typed) && typed.contains(where: \.isLetter)
                bar = offersTyped ? [typed] + suggestions.filter { $0 != typed } : suggestions
                // Backspace removed the space after an auto-correction:
                // lead with the word as first typed, to go back to it.
                if let word = request.revertWord, !areNextWords, typed == request.revertCorrection {
                    bar = [word] + bar.filter { $0 != word }
                }
                // An as-you-type fix leads with the text as typed, in quotes.
                if !areNextWords, let restore = settledRestore(before: before, request) {
                    bar = [restore.typed] + bar.filter { $0 != restore.typed }
                    out["quote"] = restore.typed
                    out["restore"] = ["typed": restore.typed, "corrected": restore.corrected]
                }
            }
            if request.correctable != false, case let emoji = EmojiCatalog.suggestions(for: typed), !emoji.isEmpty {
                bar = bar.filter { !emoji.contains($0) }
                bar.insert(contentsOf: emoji, at: min(2, bar.count))
            }
            out["bar"] = bar
            out["typed"] = typed
            return out

        case "settled":
            guard SharedStore.autoCorrectionEnabled,
                  TypingEngine.containsKhmer(TypingEngine.trailingWord(in: before)),
                  let fix = typing.khmerAutocorrection(before: before, settled: true) else { return [:] }
            return ["word": fix.word, "correction": fix.correction]

        case "pick":
            return pick(request, before: before)

        case "autocorrect":
            return autocorrect(request, before: before)

        case "context":
            let context = typing.composingContext(before: before)
            return ["word": context.word, "prevOne": context.prevOne, "prevTwo": context.prevTwo]

        case "learnPick":
            AkkharaCorrector.shared.learnWord(request.word ?? "", prevOne: request.prevOne ?? "<s>",
                                              prevTwo: request.prevTwo ?? "<s>")
            return [:]

        case "learnRun":
            _ = typing.learnFinishedRun(before: before, picked: request.picked ?? [])
            return [:]

        case "learnLatinWord":
            _ = typing.learnFinishedLatinWord(before: before, applied: request.applied)
            return [:]

        case "learnLatin":
            typing.learnLatin(request.words ?? [], after: Substring(before))
            return [:]

        case "nextWords":
            // After a pick: its words as the context, exactly, rather than
            // re-segmenting the joined run (KeyboardViewController.finishCommit).
            return typing.suggestionProvider.nextWords(prevOne: request.prevOne ?? "<s>",
                                                       prevTwo: request.prevTwo ?? "<s>", sentence: before)

        case "reject":
            AkkharaCorrector.shared.reject(request.correction ?? "", of: request.word ?? "")
            return [:]

        case "layouts":
            return KhmerLayout.builtIns.map(\.name)

        case "keep":
            AkkharaCorrector.shared.keep(request.word ?? "")
            return [:]

        case "save":
            AkkharaCorrector.shared.savePersonal()
            return [:]

        case "forget":
            // "Forget learned words", as the iOS app asks for it.
            SharedStore.learnedWordsResetCount += 1
            AkkharaCorrector.shared.syncPersonalWithApp()
            return [:]

        default:
            throw EngineError.unknownOp(request.op)
        }
    }

    /// The last as-you-type fix while it's still in the run before the
    /// cursor (KeyboardViewController.settledRestore).
    private static func settledRestore(before: String, _ request: Request) -> (typed: String, corrected: String)? {
        guard let word = request.settledWord, let correction = request.settledCorrection else { return nil }
        let run = Array(TypingEngine.trailingWord(in: before).unicodeScalars)
        let fixed = Array(correction.unicodeScalars)
        guard fixed.count <= run.count,
              let start = (0...(run.count - fixed.count)).last(where: { Array(run[$0..<($0 + fixed.count)]) == fixed })
        else { return nil }
        let rest = String(String.UnicodeScalarView(run[(start + fixed.count)...]))
        return (word + rest, correction + rest)
    }

    /// A word picked from the bar, learned as KeyboardViewController's
    /// suggestionBar(_:didSelect:) and finishCommit learn it. Returns the
    /// edit for Kotlin to make: `replacing` scalars before the cursor become
    /// `insertion`, and for a Khmer pick the context of the predictions to follow.
    private static func pick(_ request: Request, before: String) -> [String: Any] {
        let suggestion = request.word ?? ""
        let areNextWords = request.areNextWords ?? false
        let learns = request.learns ?? false
        let corrector = AkkharaCorrector.shared
        let ctx = typing.composingContext(before: before)
        // Undo an as-you-type fix, and never make it again.
        if let restore = settledRestore(before: before, request), suggestion == restore.typed {
            corrector.keep(restore.typed)
            return ["replacing": restore.corrected.unicodeScalars.count, "insertion": restore.typed, "undid": true]
        }
        // Keeping the typed word over its correction teaches it.
        if suggestion == request.pendingWord {
            suggestion.split(separator: " ").forEach { corrector.keep(String($0)) }
        }
        // Picking a word for a misspelling teaches the keyboard to correct it that way.
        if !areNextWords, learns, !TypingEngine.containsKhmer(suggestion) {
            let typed = ctx.word, lower = typed.lowercased(), picked = suggestion.lowercased()
            if typed.count > 1, !TypingEngine.containsKhmer(typed), typed.allSatisfy({ $0.isLetter || $0 == "'" }),
               suggestion != typed, picked == lower || !picked.hasPrefix(lower), EmojiCatalog.byText[suggestion] == nil {
                let isMisspelled = corrector.isKept(typed)
                    || typing.suggestionProvider.isMisspelled(typed, prevOne: ctx.prevOne, prevTwo: ctx.prevTwo)
                corrector.learnCorrection(of: typed, as: suggestion, isRealWord: !isMisspelled)
            }
        }
        // Picking Khmer for a roman word teaches the keyboard that spelling.
        if !areNextWords, SharedStore.romanCorrectionEnabled, TypingEngine.containsKhmer(suggestion),
           !TypingEngine.containsKhmer(ctx.word) {
            corrector.learn(roman: ctx.word, khmer: suggestion)
        }
        var pending = request.pendingWord.map { (word: $0, correction: request.pendingCorrection ?? "") }
        var reverted = false
        if let word = request.revertWord, let correction = request.revertCorrection, suggestion == word,
           ctx.word == correction {
            reverted = true
            corrector.reject(correction, of: word)
            pending = (word: correction, correction: word)
        }
        var replacing = suggestion == pending?.word || suggestion == pending?.correction ? pending?.word : nil
        // The word with ៗ stands for the doubled word before the cursor.
        if replacing == nil, !areNextWords, SharedStore.khmerRepeatEnabled, suggestion.hasSuffix("ៗ") {
            replacing = TypingRules.repeatedKhmerWord(before: before, word: String(suggestion.dropLast()),
                                                      previous: ctx.prevTwo, typed: ctx.word)?.span
        }
        // finishCommit: Khmer is joined without spaces; Latin and emoji
        // for Latin get a trailing space unless one follows.
        let isKhmerPick = TypingEngine.containsKhmer(suggestion)
        let word = areNextWords ? nil : replacing ?? ctx.word
        let spaceFollows = request.after?.first?.isWhitespace == true
        let spaced = !spaceFollows
            && (EmojiCatalog.byText[suggestion] != nil ? !TypingEngine.containsKhmer(word ?? "") : !isKhmerPick)
        let context = areNextWords && !ctx.word.isEmpty ? (one: ctx.prevTwo, two: ctx.word) : (one: ctx.prevOne, two: ctx.prevTwo)
        let sentence = TypingEngine.currentSentence(in: TypingEngine.dropping(word ?? "", from: before)) + suggestion
        if isKhmerPick, learns { corrector.learnWord(suggestion, prevOne: context.one, prevTwo: context.two) }
        if !isKhmerPick, learns, EmojiCatalog.byText[suggestion] == nil,
           suggestion.allSatisfy({ $0.isLetter || $0 == "'" || $0 == " " }) {
            typing.learnLatin(suggestion.split(separator: " ").map(String.init),
                              after: before.dropLast(word?.count ?? 0))
        }
        var out: [String: Any] = ["replacing": word?.unicodeScalars.count ?? 0,
                                  "insertion": spaced ? suggestion + " " : suggestion,
                                  "spaced": spaced, "reverted": reverted, "learnedKhmer": isKhmerPick && learns]
        if isKhmerPick { out["next"] = ["prevOne": context.two, "prevTwo": suggestion, "sentence": sentence] }
        return out
    }

    /// The pending auto-correction applied as `text` (space or punctuation)
    /// is typed (KeyboardViewController.applyAutocorrection).
    private static func autocorrect(_ request: Request, before: String) -> [String: Any] {
        let word = request.pendingWord ?? "", correction = request.pendingCorrection ?? ""
        let suffix = request.text ?? " "
        // Khmer is written without spaces, so the space that converts a roman
        // word to Khmer only commits it, as on a pinyin keyboard.
        let isRoman = !TypingEngine.containsKhmer(word) && TypingEngine.containsKhmer(correction)
        let inserted = correction + (isRoman && suffix == " " ? "" : suffix)
        let ctx = typing.composingContext(before: before)
        let context = request.areNextWords == true && !ctx.word.isEmpty
            ? (one: ctx.prevTwo, two: ctx.word) : (one: ctx.prevOne, two: ctx.prevTwo)
        var out: [String: Any] = ["replacing": word.unicodeScalars.count, "insertion": inserted,
                                  "applied": String(before.dropLast(word.count)) + correction,
                                  "revertable": !KhmerAutocorrect.looksSame(word, correction)]
        guard isRoman else { return out }
        if request.learns == true {
            AkkharaCorrector.shared.learnWord(correction, prevOne: context.one, prevTwo: context.two)
            out["learnedKhmer"] = true
        }
        if inserted == correction {
            let sentence = TypingEngine.currentSentence(in: TypingEngine.dropping(word, from: before)) + correction
            out["next"] = ["prevOne": context.two, "prevTwo": correction, "sentence": sentence]
        }
        return out
    }

    enum EngineError: Error {
        case unknownOp(String)
    }
}

extension Key {
    /// What the Kotlin keyboard draws and does for this key.
    var json: [String: Any] {
        var out: [String: Any] = ["label": label, "width": Double(width), "special": isSpecial,
                                  "repeats": isRepeatable, "fontScale": Double(fontScale),
                                  "gapBefore": Double(gapBefore), "gapAfter": Double(gapAfter)]
        if let subLabel { out["sub"] = subLabel }
        if !alternates.isEmpty { out["alternates"] = alternates }
        if let icon { out["icon"] = icon }
        switch action {
        case .character(let text): out["action"] = "character"; out["text"] = text
        case .backspace: out["action"] = "backspace"
        case .shift: out["action"] = "shift"
        case .unshift: out["action"] = "unshift"
        case .symbols: out["action"] = "symbols"
        case .symbolsShift: out["action"] = "symbolsShift"
        case .symbolsUnshift: out["action"] = "symbolsUnshift"
        case .numberShift: out["action"] = "numberShift"
        case .alphabet: out["action"] = "alphabet"
        case .modeChange: out["action"] = "modeChange"
        case .emoji: out["action"] = "emoji"
        case .space: out["action"] = "space"
        case .enter: out["action"] = "enter"
        }
        return out
    }
}
