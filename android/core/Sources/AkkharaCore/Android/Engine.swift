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
        var byWord: Bool?
        var language: String?
        var page: String?
        var midWord: Bool?
        var correctable: Bool?
        var sumsOnly: Bool?
        var generation: Int64?
        var picked: [String]?
        /// The text up to the last auto-correction, and the word it replaced.
        var applied: String?
        var appliedWord: String?
        var words: [String]?
        var word: String?
        var prevOne: String?
        var prevTwo: String?
        var correction: String?
        var text: String?
        var emissionMs: [Int]?
        var framePower: [Float]?
        var after: String?
        var areNextWords: Bool?
        var learns: Bool?
        var pendingWord: String?
        var pendingCorrection: String?
        var revertWord: String?
        var revertCorrection: String?
        var settledWord: String?
        var settledCorrection: String?
        // Swipes and taps, in the keyboard view's pixels.
        var points: [[Double]]?
        var forced: [[Double]]?
        /// Each finger's own stroke ([x, y, seconds] points) when several fingers swiped one word in turn.
        var strokes: [[[Double]]]?
        /// "nintype": decode `strokes` (every touch, taps as one-point strokes) with NintypeDecoder; otherwise the Current decoder.
        var engine: String?
        /// With "nintype": the user's typical pause before continuing a word (s), Nintype's autospace time f T.
        var mergeGap: Double?
        /// continuesWord: seconds since the last lift (`points` = [press, lift], `centres` = letter keys).
        var pause: Double?
        /// isSimpleTap and "nintype" swipes with Nintype touches: Nintype pixels per view pixel and its UI scale (NinScale.kt).
        var density: Double?
        var uiScale: Double?
        /// "Record two-finger swipes" is on and more than one finger swiped: log this decode (SwipeLog).
        var logSwipe: Bool?
        /// logSwipePick: the logged swipe's id and where the picked word was in its answer.
        var id: String?
        var rank: Int?
        var fingers: Int?
        var turns: Bool?
        var board: [Double]?
        var centres: [[Double]]?
        var letterCentres: [String: [Double]]?
        var letters: [String]?
        var pitch: Double?
        var capsLocked: Bool?
        /// Letters tapped right after a swipe, pinning the word's end.
        var suffix: String?
        var query: String?
        var items: String?
        var index: Int?
        var pinned: Bool?
        var smart: Bool?
        var deadKey: String?
        var periodShortcut: Bool?
        var tablet: Bool?
        var split: Bool?
        /// Characters of dictated `text` the voice model was unsure of: location, length (UTF-16).
        var unsure: [[Int]]?
        var reviewEvidence: [DictationReviewEvidence]?
        /// The lexicon's entries: [typed, replacement].
        var pairs: [[String]]?
        /// "Record corrections" is on for this field: log what the request does with a correction (TypingLog).
        var log: Bool?
        /// The bar's words, for a roman word turned Khmer to log where its correction ranked.
        var offered: [String]?
        var asYouType: Bool?
        /// The kind of a "logCorrection" request: applied, undone, declined or picked.
        var kind: String?
        var typed: String?
        var on: Bool?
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
        case "khmerCleanup":
            // Stateless dictation worker request. The model serializes its own inference.
            return KhmerTranscriptCleanup.cuts(in: request.text ?? "", emissionMs: request.emissionMs ?? [],
                                              power: request.framePower ?? []).map { [$0.lowerBound, $0.upperBound] }
        case "dragDeleteChunk":
            return ["text": TypingRules.dragDeleteChunk(before: before, byWord: request.byWord ?? false)]
        case "configure":
            let old = SharedStore.settings
            if let settings = request.settings { SharedStore.settings = settings }
            KeyboardLayouts.khmerLayout = SharedStore.selectedLayout
            KeyboardLayouts.latinLayout = LatinLayout(rawValue: SharedStore.settings.latinLayout) ?? .qwerty
            // Swipe lexicons index keys by position on the layout they were built for.
            if old.layout != SharedStore.settings.layout || old.customLayouts != SharedStore.settings.customLayouts
                || old.latinLayout != SharedStore.settings.latinLayout {
                SwipeEngine.shared.invalidate()
            }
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
            if let tablet = request.tablet { KeyboardLayouts.isTablet = tablet }
            if let split = request.split { KeyboardLayouts.isSplit = split }
            KeyboardLayouts.splitKey = true
            // A named Khmer layout (the Khmerism tips draw Khmerism whatever the user's layout is).
            let named = language == .khmer && (page == .normal || page == .shift)
                ? (KhmerLayout.builtIns + SharedStore.settings.customLayouts).first { $0.name == request.word } : nil
            let rows = named.map { KeyboardLayouts.khmerAlphabet($0, shifted: page == .shift) }
                ?? KeyboardLayouts.grid(language: language, page: page)
            return rows.map { row in
                row.map { (language == .khmer && page == .normal ? TypingRules.adaptingDiacritic($0, to: mark) : $0).json }
            }

        case "shortcut":
            // What a key does to the text before it (handle(action:)): ា ា
            // → ាំ, ញ ំ → ខ្ញុំ, ។ ។ → ៕, and a second space → ". " or "។ ".
            let text = request.text ?? ""
            // Then a French accent key merged into its letter (´ e → é), and Smart Punctuation.
            let shortcut: (replacing: Int, with: String)? = text == " "
                ? request.periodShortcut != false && TypingRules.isPeriodShortcut(before: before)
                    ? (1, TypingRules.periodMark(before: before, khmerKeyboard: language != .english)) : nil
                : language == .khmer ? TypingRules.khmerShortcut(text, before: before)
                    ?? (request.smart == true ? TypingRules.smartPunctuation(text, before: before, quotes: true, dashes: true) : nil)
                : request.deadKey.flatMap(\.first).flatMap { accent in
                    before.last == accent ? TypingRules.deadKeyComposition(accent: accent, letter: text).map { (1, $0) } : nil
                } ?? (request.smart == true ? TypingRules.smartPunctuation(text, before: before, quotes: true, dashes: true) : nil)
            return shortcut.map { ["replacing": $0.replacing, "with": $0.with] } ?? [:]

        case "emoji":
            return EmojiCatalog.categories.map { category in
                ["name": category.name, "emoji": category.emoji.map(\.text),
                 "tones": Dictionary(category.emoji.filter { !$0.skinTones.isEmpty }.map { ($0.text, $0.skinTones) },
                                     uniquingKeysWith: { first, _ in first })]
            }

        case "suggest":
            // As KeyboardViewController.updateSuggestions decides it.
            let generation = request.generation ?? 0
            // A number field gets sums and nothing else.
            if request.sumsOnly == true {
                return ["nextWords": true, "current": isCurrent(generation),
                        "bar": Calculator.suggestion(before: before).map { [$0] } ?? []]
            }
            let taps = request.points.flatMap { points in
                request.letterCentres.map { LatinRanker.Taps(points: points.map(point), centres: scalarMap($0),
                                                             pitch: CGFloat(request.pitch ?? 1)) }
            }
            let allows = (request.correctable ?? true) && SharedStore.autoCorrectionEnabled && request.midWord != true
            let autocorrects = (english: allows && language == .english, khmer: allows,
                                roman: allows && SharedStore.romanCorrectionEnabled)
            let applied = request.applied.flatMap { text in request.appliedWord.map { (text: text, word: $0) } }
            let (suggestions, areNextWords, autocorrection) = SearchCancellation.run({ !isCurrent(generation) }) {
                typing.computeSuggestions(before: before, language: language, midWord: request.midWord ?? false,
                                          autocorrects: autocorrects, taps: taps, applied: applied,
                                          isCancelled: { !isCurrent(generation) })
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
            // The letters it learned, for the touch model to check against the taps.
            let letters = typing.learnFinishedRun(before: before, picked: request.picked ?? [])
            return ["letters": letters.map { String(String.UnicodeScalarView($0)) } ?? ""]

        case "learnLatinWord":
            let letters = typing.learnFinishedLatinWord(before: before, applied: request.applied)
            return ["letters": letters.map { String(String.UnicodeScalarView($0)) } ?? ""]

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

        case "layoutDraft":
            // What the layout editor starts from (LayoutEditorView.init): the layout, the
            // digit row its switch puts back, and the keys beside the space bar.
            let layout = (KhmerLayout.builtIns + SharedStore.settings.customLayouts).first { $0.name == request.word }
                ?? .default
            let digits = layout.hasDigitRow ? layout.rows[0] : layout.withDigitRow.rows[0]
            return ["layout": try json(layout), "digitRow": try json(digits),
                    "spaceBarKeys": try json(layout.spaceBarKeys), "defaultBottomKeys": try json(KhmerLayout.defaultBottomKeys)]

        case "checkLayout":
            // A layout being edited or imported: why it can't be used, and its keys as drawn.
            guard let data = request.text?.data(using: .utf8) else { return ["error": "No layout"] }
            do {
                let layout = try JSONDecoder().decode(KhmerLayout.self, from: data)
                var out: [String: Any] = ["grid": KeyboardLayouts.khmerAlphabet(layout, shifted: false).map { $0.map(\.json) },
                                          "layout": try json(layout)]
                do { try layout.validate() } catch { out["error"] = error.localizedDescription }
                return out
            } catch {
                return ["error": String(localized: "This file isn’t a keyboard layout.")]
            }

        case "exportLayout":
            let layout = (KhmerLayout.builtIns + SharedStore.settings.customLayouts).first { $0.name == request.word } ?? .default
            return ["text": String(decoding: try layout.encoded(), as: UTF8.self)]

        case "keep":
            AkkharaCorrector.shared.keep(request.word ?? "")
            return [:]

        case "teach":
            // The Khmer the user typed for a roman word: the custom mappings it leaves, for Kotlin to keep.
            AkkharaCorrector.shared.teach(roman: request.word ?? "", khmer: request.text ?? "")
            return SharedStore.customMappings.map { ["khmer": $0.khmer, "roman": $0.roman] }

        case "save":
            AkkharaCorrector.shared.savePersonal()
            return [:]

        case "swipeBuild":
            SwipeEngine.shared.buildIfNeeded()
            return [:]

        case "swipe":
            return swipe(request, before: before, language: language)

        case "isSimpleTap":
            // Mootouch::isSimpleTap on one finished touch ("Nintype touches"): `points` [x, y, seconds], `centres` letter keys.
            let pts = request.points ?? []
            let stroke = SwipeStroke(points: pts.map(point), times: pts.map { $0.count > 2 ? $0[2] : 0 })
            return ["tap": NintypeDecoder.isSimpleTap(stroke, keyCentres: (request.centres ?? []).map(point),
                                                      density: request.density ?? 1, uiScale: request.uiScale ?? 1)]

        case "continuesWord":
            // AutospaceModule::automergeAllowanceCheck (SwipePath.continuesWord), with Nintype's learned factor.
            let pts = (request.points ?? []).map(point), centres = (request.centres ?? []).map(point)
            guard pts.count == 2, !centres.isEmpty, let pause = request.pause else { return ["continues": false] }
            let distance = hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y) / SwipePath.keyUnit(of: centres)
            let gap = request.mergeGap ?? SwipePath.startingGap
            return ["continues": SwipePath.continuesWord(pause: pause, distance: Double(distance), typicalGap: gap,
                                                         learned: Double(NinAutospace.shared.factor()))]

        case "letterCounts":
            // KeyTargeting's odds: how often each letter comes next (prefetchLetterCounts).
            guard let dictionary = AkkharaCorrector.shared.dictionary else { return [:] }
            var counts: [Unicode.Scalar: Int] = [:]
            let word = TypingEngine.trailingWord(in: before)
            if language == .khmer {
                if word.isEmpty || TypingEngine.containsKhmer(word) {
                    counts = dictionary.nextCharacterCounts(unspaced: typing.composingContext(before: before).word,
                                                            lang: AkkharaDictionary.langKhmer)
                }
            } else if case let prefix = word.lowercased(), LatinText.isLatinWord(prefix) {
                counts = dictionary.nextCharacterCounts(prefix: prefix, langs: SharedStore.latinLanguages.map(\.dbLang))
            }
            return Dictionary(uniqueKeysWithValues: counts.map { (String($0.key), $0.value) })

        case "touchShifts":
            // Where the user aims at each letter key, in key pitches from its drawn centre.
            let model = AkkharaCorrector.shared.touchModel
            return Dictionary(uniqueKeysWithValues: model.offsets.keys.compactMap { letter -> (String, [Double])? in
                guard let scalar = letter.unicodeScalars.first else { return nil }
                let shift = model.shift(of: scalar, pitch: 1)
                return (letter, [Double(shift.dx), Double(shift.dy)])
            })

        case "learnTouches":
            let taps = zip(request.letters ?? [], request.points ?? []).compactMap { letter, point in
                letter.unicodeScalars.first.map { (letter: $0, point: Self.point(point)) }
            }
            AkkharaCorrector.shared.learnTouches(taps, centres: scalarMap(request.letterCentres ?? [:]),
                                                 pitch: CGFloat(request.pitch ?? 1))
            return [:]

        case "emojiSearch":
            return EmojiCatalog.search(request.query ?? "").prefix(120).map(\.text)

        case "clipboardAdd", "clipboardPin", "clipboardDelete", "clipboardPrune":
            // The panel's list, kept as JSON by the Kotlin side.
            let items = (request.items?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([ClipboardItem].self, from: $0) } ?? []
            let updated: [ClipboardItem]
            switch request.op {
            case "clipboardAdd": updated = ClipboardHistory.adding(request.text ?? "", to: items)
            case "clipboardPin":
                updated = items.indices.contains(request.index ?? -1)
                    ? ClipboardHistory.settingPin(request.pinned ?? true, at: request.index!, in: items) : items
            case "clipboardDelete": updated = items.enumerated().filter { $0.offset != request.index }.map(\.element)
            default: updated = ClipboardHistory.pruned(items)
            }
            let json = (try? JSONEncoder().encode(updated)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            return ["items": json, "list": updated.map { ["text": $0.text, "pinned": $0.pinned] }]

        case "latinLayouts":
            return LatinLayout.allCases.map { ["id": $0.rawValue, "name": $0.name] }

        case "learnedWords":
            // Most-used first, kept words (no count) last, as the iOS app lists them.
            AkkharaCorrector.shared.syncPersonalWithApp()
            return SharedStore.learnedWords.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)

        case "learnedCorrections":
            AkkharaCorrector.shared.syncPersonalWithApp()
            return SharedStore.learnedCorrections.sorted { $0.key < $1.key }.map { ["typed": $0.key, "correction": $0.value] }

        case "removeCorrection":
            SharedStore.learnedCorrectionRemovals = request.words ?? []
            AkkharaCorrector.shared.syncPersonalWithApp()
            return [:]

        case "isLearned":
            return ["learned": AkkharaCorrector.shared.isLearned(request.word ?? "")]

        case "removeLearned":
            SharedStore.learnedWordRemovals = request.words ?? []
            AkkharaCorrector.shared.syncPersonalWithApp()
            return [:]

        case "logCorrection":
            guard let kind = TypingLog.Event.Kind(rawValue: request.kind ?? "") else { return [:] }
            logCorrection(kind, typed: request.typed ?? "", correction: request.correction ?? "", before: before, request)
            return [:]

        case "logSwipePick":
            // A runner-up picked in place of a logged swipe's word.
            var event = SwipeLog.Event(kind: .picked, id: request.id ?? "", time: SwipeLog.now())
            event.picked = request.word
            event.rank = request.rank.flatMap { $0 >= 0 ? $0 : nil }
            SwipeLog.append(event, to: diagnosticsDirectory.appendingPathComponent("swipe-fingers.jsonl"))
            return [:]

        case "timing":
            // "Record timing": the typing path's timing lines to a file the app exports (TimingLog).
            setTiming(request.on == true)
            return [:]

        case "lexicon":
            // The user's shortcuts and names, as iOS's supplementary lexicon: [input, text] pairs.
            let entries = (request.pairs ?? []).filter { $0.count == 2 }.map { UILexicon.Entry(userInput: $0[0], documentText: $0[1]) }
            typing.suggestionProvider.lexicon = UILexicon(entries: entries)
            return ["count": entries.count]

        case "mlSegment":
            // The word model's own segmentation of a spaceless run, to check it against Core ML's.
            let started = Date()
            let model = MLWordSegmenter()
            let loaded = Int(Date().timeIntervalSince(started) * 1000)
            let words = (request.words ?? []).map { model?.segment($0) ?? [] }
            return ["segments": words, "loaded": model != nil, "loadMs": loaded,
                    "ms": Int(Date().timeIntervalSince(started) * 1000)]

        case "doubtful":
            // The words of dictated text worth a second look, with what they may have been, as the
            // iOS keyboard reviews them (KeyboardViewController.moreSuggestions adds the bar's own words).
            let text = request.text ?? ""
            let spots = (request.unsure ?? []).filter { $0.count == 2 }
                .map { DictationLink.Unsure(range: NSRange(location: $0[0], length: $0[1]), instead: "") }
            let ns = text as NSString
            let experimental = AkkharaCorrector.shared.experimentalDictationSuggestions(in: text, evidence: request.reviewEvidence ?? [])
            let ordinary = AkkharaCorrector.shared.doubtfulWords(in: text, unsure: spots)
                .filter { doubt in !experimental.contains { NSIntersectionRange($0.range, doubt.range).length > 0 } }
            let doubts = (ordinary + experimental).sorted { $0.range.location < $1.range.location }.map { doubt -> [String: Any] in
                if doubt.source == "experimental" {
                    return ["location": doubt.range.location, "length": doubt.range.length, "alternatives": doubt.alternatives, "source": "experimental"]
                }
                let heard = ns.substring(with: doubt.range)
                let upTo = ns.substring(to: doubt.range.location) + heard
                let (word, prevOne, prevTwo) = typing.composingContext(before: upTo)
                let head = String(upTo.dropLast(word.count))
                let more = typing.suggestionProvider.completions(
                    for: word, language: .khmer, prevOne: prevOne, prevTwo: prevTwo,
                    isStartSentence: TypingEngine.isSentenceStart(head), sentence: TypingEngine.currentSentence(in: head))
                var alternatives = doubt.alternatives
                for candidate in more where candidate != heard && !alternatives.contains(candidate) && alternatives.count < 8 {
                    alternatives.append(candidate)
                }
                return ["location": doubt.range.location, "length": doubt.range.length, "alternatives": alternatives]
            }
            return ["doubts": doubts]

        case "neuralNextWords":
            // The language models' guesses after `before` (English or Khmer tokens, space-separated), to check them.
            let model = language == .khmer ? NeuralLM.khmer : NeuralLM.bundled
            let left = language == .khmer ? before.split(separator: " ").map(String.init) : NeuralLM.tokens(in: before)
            let start = Date()
            let words = model?.nextWords(after: left, limit: 8) ?? []
            return ["words": words, "ms": Int(Date().timeIntervalSince(start) * 1000), "loaded": model != nil]

        case "forget":
            // "Forget learned words", as the iOS app asks for it.
            SharedStore.learnedWordsResetCount += 1
            AkkharaCorrector.shared.syncPersonalWithApp()
            return [:]

        default:
            throw EngineError.unknownOp(request.op)
        }
    }

    /// `value` as JSONSerialization objects, as its Codable form.
    private static func json<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    private static func point(_ xy: [Double]) -> CGPoint { CGPoint(x: xy.first ?? 0, y: xy.count > 1 ? xy[1] : 0) }

    private static func scalarMap(_ centres: [String: [Double]]) -> [Unicode.Scalar: CGPoint] {
        Dictionary(uniqueKeysWithValues: centres.compactMap { key, xy in key.unicodeScalars.first.map { ($0, point(xy)) } })
    }

    /// A finished swipe's words, best first (KeyboardViewController.keyButton(_:didSwipe:)).
    /// `centres` are every key's, row by row, of the grid on screen.
    private static func swipe(_ request: Request, before: String, language: KeyboardLanguage) -> Any {
        let started = Date()
        let keys = KeyboardLayouts.grid(language: language, page: .normal).joined()
        // The lexicons build for seconds after the keyboard's process starts (Android ends it often)
        // or a layout change drops them: wait for them rather than type only the swipe's first letter.
        var built = SwipeEngine.shared.lexicon(for: language)
        if built == nil {
            SwipeEngine.shared.buildIfNeeded()
            let deadline = Date().addingTimeInterval(10)
            while built == nil, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
                built = SwipeEngine.shared.lexicon(for: language)
            }
        }
        guard let lexicon = built, let all = request.centres,
              all.count == keys.count, let path = request.points?.map(point) else { return ["words": []] }
        let centres = zip(keys, all).filter { SwipeLexicon.isCharacterKey($0.0) }.map { point($0.1) }
        guard centres.count == lexicon.keyCount else { return ["words": []] }
        let shifted = language == .english && request.page == "shift"
        let context = typing.composingContext(before: before)
        let previousWord = context.prevTwo
        let isKhmer = language == .khmer
        let dictionary = AkkharaCorrector.shared.dictionary
        let langCode = isKhmer ? AkkharaDictionary.langKhmer
            : typing.suggestionProvider.latinLanguages(prevOne: context.prevOne, prevTwo: context.prevTwo)
                .first?.dbLang ?? AkkharaDictionary.langEnglish
        let decoder = SwipeDecoder(lexicon: lexicon, keyCentres: centres)
        let bigramCount: (String) -> Int = { candidate in
            guard !previousWord.isEmpty, previousWord != "<s>" else { return 0 }
            return dictionary?.counts(for: ["\(previousWord) \(candidate)"], lang: langCode).values.first ?? 0
        }
        // Letters tapped before the swipe start its word; spaceless Khmer
        // lets the better-scoring decode decide.
        let suffix = request.suffix ?? ""
        let forced = (request.forced ?? []).map(point)
        // Points carry their time as a third value; where the finger paused doubles a letter.
        let times = (request.points ?? []).map { $0.count > 2 ? $0[2] : 0 }
        let pauses = SwipePath.dwells(path, times: times, radius: SwipeDecoder.pitch(of: centres) * 0.3)
        let fingers = (request.strokes ?? []).map { stroke in
            SwipeStroke(points: stroke.map(point), times: stroke.map { $0.count > 2 ? $0[2] : 0 })
        }
        // Fingers one after another keep a stroke each, with the taps as soft evidence.
        let strokes = fingers.isEmpty ? [] : fingers + forced.map { SwipeStroke(points: [$0], times: [0]) }
        let nintype = request.engine == "nintype" && !fingers.isEmpty
            ? SwipeEngine.shared.trie(for: language).map { trie -> NintypeDecoder in
                // View pixels, or Nintype's own units with "Nintype touches" (NinScale.kt).
                var d = NintypeDecoder(lexicon: lexicon, keyCentres: centres, trie: trie, density: request.density ?? 1, uiScale: request.uiScale ?? 1)
                d.params.autospaceDelay = Float(max(0.1, request.mergeGap ?? SwipePath.startingGap))
                d.autospace = .shared
                return d
            }
            : nil
        let fresh = nintype.map { $0.scored(touches: fingers, suffix: suffix, bigramCount: bigramCount) }
            ?? (strokes.isEmpty
            ? decoder.scored(path: path, suffix: suffix, pauses: pauses, forced: forced, bigramCount: bigramCount)
            : decoder.scoredStrokes(strokes, suffix: suffix, bigramCount: bigramCount))
        let prefixed = context.word.isEmpty || request.query != nil ? []
            : nintype != nil ? nintype!.scored(touches: fingers, prefix: context.word, suffix: suffix, bigramCount: bigramCount)
            : strokes.isEmpty
                ? decoder.scored(path: path, prefix: context.word, suffix: suffix, pauses: pauses, forced: forced, bigramCount: bigramCount)
                : decoder.scoredStrokes(strokes, prefix: context.word, suffix: suffix, bigramCount: bigramCount)
        let continues = prefixed.first.map { top in !isKhmer || fresh.first.map { top.score <= $0.score } ?? true } ?? false
        let words = (continues ? prefixed : fresh).map(\.word).map { word in
            guard shifted else { return word }
            return request.capsLocked == true ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
        }
        var result: [String: Any] = ["words": words, "continues": continues, "word": context.word]
        if request.logSwipe == true, let board = request.board, board.count == 2 {
            let id = SwipeLog.newID()
            let taps = (request.forced ?? []).map { SwipeStroke(points: [point($0)], times: [$0.count > 2 ? $0[2] : 0]) }
            let event = SwipeLog.decoded(
                id: id, language: language.rawValue, page: request.page ?? "normal",
                board: CGSize(width: board[0], height: board[1]), pitch: SwipeDecoder.pitch(of: centres),
                strokes: fingers, path: path, pathTimes: times, taps: taps,
                fingers: request.fingers ?? 2, turns: request.turns ?? false, words: words,
                nintype: nintype.map { _ in
                    SwipeLog.NintypeInput(touches: fingers, keys: centres, density: CGFloat(request.density ?? 1),
                                          uiScale: CGFloat(request.uiScale ?? 1), prefix: continues ? context.word : "",
                                          gap: max(0.1, request.mergeGap ?? SwipePath.startingGap),
                                          ms: Date().timeIntervalSince(started) * 1000)
                })
            SwipeLog.append(event, to: diagnosticsDirectory.appendingPathComponent("swipe-fingers.jsonl"))
            result["logId"] = id
        }
        return result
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
        // A sum's result goes in as offered: no space, nothing learned. A number
        // field wants the amount alone, so there it replaces the sum.
        if suggestion == Calculator.suggestion(before: before) {
            if request.sumsOnly == true, let edit = Calculator.replacement(before: before) {
                return ["replacing": edit.scalars, "insertion": edit.result]
            }
            return ["replacing": 0, "insertion": suggestion]
        }
        let areNextWords = request.areNextWords ?? false
        let learns = request.learns ?? false
        let corrector = AkkharaCorrector.shared
        // Roman words Space left in Latin, as the Khmer they spell together
        // (KeyboardViewController.commit(run:before:)).
        if !areNextWords, request.after?.first.map(TypingEngine.isBoundary) ?? true,
           let run = typing.romanRun(before: before), suggestion == run.khmer {
            logCorrection(.picked, typed: run.span, correction: suggestion, before: before, request)
            typing.learnPick(of: run, learnsWords: learns)
            return ["replacing": run.span.unicodeScalars.count, "insertion": suggestion, "picked": learns ? run.words : [],
                    "next": ["prevOne": run.words[run.words.count - 2], "prevTwo": run.words[run.words.count - 1],
                             "sentence": run.sentence + suggestion]]
        }
        let ctx = typing.composingContext(before: before)
        // Undo an as-you-type fix, and never make it again.
        if let restore = settledRestore(before: before, request), suggestion == restore.typed {
            corrector.keep(restore.typed)
            logCorrection(.undone, typed: restore.typed, correction: restore.corrected,
                          before: String(before.dropLast(restore.corrected.count)) + restore.typed, request, asYouType: true)
            return ["replacing": restore.corrected.unicodeScalars.count, "insertion": restore.typed, "undid": true]
        }
        // Keeping the typed word over its correction teaches it.
        if suggestion == request.pendingWord {
            suggestion.split(separator: " ").forEach { corrector.keep(String($0)) }
            logCorrection(.declined, typed: suggestion, correction: request.pendingCorrection ?? "", before: before, request)
        } else if !areNextWords {
            // A word picked for the one typed, not a completion of it.
            let typed = ctx.word
            let romanPick = !TypingEngine.containsKhmer(typed) && TypingEngine.containsKhmer(suggestion)
            if !typed.isEmpty, !suggestion.hasPrefix(typed), romanPick || suggestion != request.pendingCorrection,
               request.revertWord != suggestion {
                logCorrection(.picked, typed: typed, correction: suggestion, before: before, request)
            }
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
            logCorrection(.undone, typed: word, correction: correction, before: String(before.dropLast(correction.count)) + word, request)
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
        guard AkkharaCorrector.shared.confirmsCorrection(correction, of: word, before: before) else {
            return ["replacing": 0, "insertion": suffix, "revertable": false]
        }
        // Khmer is written without spaces, so the space that converts a roman
        // word to Khmer only commits it, as on a pinyin keyboard.
        let isRoman = !TypingEngine.containsKhmer(word) && TypingEngine.containsKhmer(correction)
        let inserted = correction + (isRoman && suffix == " " ? "" : suffix)
        let ctx = typing.composingContext(before: before)
        logCorrection(.applied, typed: word, correction: correction, before: before, request)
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

    // MARK: Diagnostics

    /// Where the app keeps the logs it exports (Diagnostics.kt reads the same folder).
    static var diagnosticsDirectory: URL {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? "/").appendingPathComponent("diagnostics")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// What the user did with a correction, for TypingLog, while the keyboard says "Record corrections" is on for this
    /// field (KeyboardViewController.logCorrection; the field checks are the keyboard's). `before` has `typed` in it.
    private static func logCorrection(_ kind: TypingLog.Event.Kind, typed: String, correction: String, before: String,
                                      _ request: Request, asYouType: Bool? = nil) {
        guard request.log == true, !KhmerAutocorrect.looksSame(typed, correction) else { return }
        let language = !TypingEngine.containsKhmer(correction) ? "latin" : TypingEngine.containsKhmer(typed) ? "km" : "roman"
        var run = TypingEngine.trailingWord(in: before)
        var (one, two) = TypingEngine.previousTwoWords(in: TypingEngine.currentSentence(in: String(before.dropLast(run.count))))
        var offered: [String]?, rank: Int?
        if language == "roman" {
            // The roman word alone, after the Khmer words before it, as the bar ranked it.
            (run, one, two) = typing.composingContext(before: before)
            offered = Array((request.offered ?? []).filter { TypingEngine.containsKhmer($0) }.prefix(6))
            rank = offered?.firstIndex(of: correction)
        }
        var event = TypingLog.Event(kind: kind, time: TypingLog.now(), language: language, typed: typed,
                                    correction: correction, run: run, prevOne: one.isEmpty ? "<s>" : one,
                                    prevTwo: two.isEmpty ? "<s>" : two, asYouType: asYouType ?? request.asYouType ?? false)
        event.offered = offered
        event.rank = rank
        TypingLog.append(event, to: diagnosticsDirectory.appendingPathComponent("typing-log.jsonl"))
    }

    private static let timingLock = NSLock()

    /// Timing lines, newest last; the file keeps its newer half past 2 MB.
    private static func setTiming(_ on: Bool) {
        guard on else { TimingLog.sink = nil; return }
        let url = diagnosticsDirectory.appendingPathComponent("timing-log.txt")
        TimingLog.sink = { line in
            timingLock.withLock {
                let entry = Data("\(TypingLog.now()) \(line)\n".utf8)
                if let handle = try? FileHandle(forWritingTo: url) {
                    defer { try? handle.close() }
                    if let end = try? handle.seekToEnd(), end > 2_000_000, let old = try? Data(contentsOf: url) {
                        try? (Data(old.suffix(1_000_000)) + entry).write(to: url, options: .atomic)
                    } else { try? handle.write(contentsOf: entry) }
                } else { try? entry.write(to: url, options: .atomic) }
            }
        }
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
        if holdsMoreCharacters { out["holdsMore"] = true }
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
        case .nextKeyboard: out["action"] = "nextKeyboard"
        case .dismissKeyboard: out["action"] = "dismissKeyboard"
        case .toggleSplit: out["action"] = "toggleSplit"
        }
        return out
    }
}
