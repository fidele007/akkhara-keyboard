# Latin keyboard languages: add French

Goal: the Latin (roman) layout serves a user-chosen set of languages
(English, French; more later). With several on, suggestions,
auto-correction, completions, next-word prediction and swipe draw on all
of them at once, the way iOS multilingual typing does, leaning to the
language the sentence is being written in. Roman→Khmer stays a separate
toggle and keeps working alongside. The layout stays QWERTY.

## Where English is hard-wired today

| Place | What |
|---|---|
| `AkkharaKit/AkkharaDictionary.swift` | `langEnglish = 1`; `nextWords(lang:)` takes one language; `ranked` blends the user's **Khmer** counts into every language that isn't English — French (lang 2) would wrongly get them |
| `AkkharaKeyboardExtension/AkkharaCorrector.swift` | one `english` BK-tree and one `specialCases` map; `englishCorrections`; `isEnglishContext`; `tokenize` treats only `a…z` as a word; sentence-start capitalisation only for English |
| `AkkharaKeyboardExtension/SuggestionProvider.swift` | UITextChecker hard-coded to `"en_US"` for completions, guesses and auto-correction |
| `AkkharaKeyboardExtension/KeyboardViewController.swift` | swipe bigram lookups use `langEnglish`; Latin next-word predictions are unfiltered by language |
| `AkkharaKeyboardExtension/SwipeEngine.swift` | Latin swipe lexicon is English only; words with letters off the keys (`café`) are silently dropped |
| `AkkharaKit/TypingRules.swift` | `isEnglishContext` (English vs roman Khmer) |
| `SharedStore` (both copies) | `englishCorrectionEnabled` |
| `AkkharaKeyboard/ContentView.swift`, `SuggestionBarView.swift` | "English suggestions" toggle and "English" chip |
| `AkkharaKit/KeyboardLayouts.swift` | Latin letters have no long-press accents |

`KeyboardLanguage.english` means "the Latin layout". It stays as is (renaming
touches every file for no behaviour change). The space bar is blank and the
mode key is an icon, so no key label needs a language name.

## Decisions (defaults — change before step 1 if needed)

1. **French data.** A script builds it and adds it to `akkhara.sqlite` as
   `lang = 2` rows. The rows use the same shape as English: lowercase
   `keyword`, the cased form in `other` when it differs, and 1-, 2- and
   3-grams, keeping the top ~30k of each. The script is stdlib-only
   Python (urllib, bz2, sqlite3), with source URLs and SHA-256 pinned so
   it re-runs the same way.
   - **Unigram counts:** hermitdave/FrequencyWords `fr_50k` (OpenSubtitles
     2018, CC BY-SA 4.0). It's conversational, which suits a keyboard. It
     already splits elisions the way the keyboard does (`c'`, `l'`, `qu'`
     separate, `aujourd'hui` whole). It's all lowercase.
   - **Bi/trigrams:** Tatoeba's 733,800 French sentences (CC BY 2.0 FR),
     a 9.7 MB download.
   - **Cased forms** (`paris` → `Paris`): a word's most common mid-sentence
     spelling in Tatoeba, stored in `other` only when it's capitalised.
   - **Licences:** both can ship in this GPL-3.0 app (CC BY-SA 4.0 → GPLv3
     is one-way compatible). NOTICE credits both.
   - **One count scale.** `correctBy` divides by the language's
     `<s>`, `<s> <s>` and `<s> <s> <s>` rows. So the FrequencyWords counts
     are rescaled to Tatoeba's token total, and those three rows are
     Tatoeba's sentence count.
   - **Tatoeba's house names.** Tatoeba overuses "Tom" and "Mary", so
     n-grams containing them are dropped, or openers would be "Tom".
   - **Tokenisation must match the keyboard.** Words split on whitespace
     and after an elision (`l' d' j' qu' n' s' c' m' t' jusqu' lorsqu'
     puisqu'`): `l'homme` → `l'` `homme`. That's what `trailingWord` plus
     `previousTwoWords` produce. `aujourd'hui` stays one word.
   - **Size:** roughly +4–5 MB on the 15 MB database.
2. **Settings model.** `SharedStore.latinLanguages: [String]` holds
   ordered codes (`["en"]`, `["en","fr"]`).
   - **First read:** it migrates the old flag, so it becomes
     `englishCorrectionEnabled ? ["en"] : []`. If the device's preferred
     languages include French, `"fr"` is added too, so a French user gets
     French without opening settings.
   - **Empty list:** the Latin layout offers only roman→Khmer, today's
     "English off".
3. **Picking the language per word.** There's no per-word ML.
   - **With context:** the words before the cursor decide.
     `TypingRules.contextLanguage` returns the enabled language whose
     unigram counts know every preceding word best. It generalises
     `isEnglishContext` and keeps its roman-Khmer guard.
   - **Without context** (a new sentence): use the language of the last
     word you committed, else the first language in your list. That's what
     keeps a French writer in French across sentences, as on iOS.
   - **In the bar:** the chosen language's candidates lead, and the others
     interleave behind.
4. **Accents.** Users type `etait`, `tres`, `ca`.
   - **Scoring:** a candidate that differs from the typed word only by
     accents (`LatinText.fold`, diacritic- and case-insensitive) scores
     just under an exact match (0.99 against 1.0). So `était` beats real
     one-letter edits, but a word that's already right (`a`) still beats
     its accented twin (`à`).
   - **Left out of v1:** accent-insensitive *prefix* completion
     (`tre` → `très`). It needs a folded, indexed column; add it if the
     French benchmark (step 1) shows it's worth it.
5. **Auto-correction.** A word is corrected only if UITextChecker flags it
   as misspelled in **every** enabled language (`en_US`, `fr_FR`), and no
   enabled dictionary has it.
   - **Which correction:** the context language's best candidate, else the
     next language's, else the checker's top guess.
   - **Result:** `bonjour` isn't "corrected" to English, and `the` isn't
     touched in French.
   - **Whole token:** the check runs on the whole space-separated token, so
     the `hui` of `aujourd'hui` or the `ai` of `j'ai` is never judged
     alone.
   - **Missing checker:** a language whose checker isn't in
     `UITextChecker.availableLanguages` is judged by the dictionary alone.

## Memory budget

Measured on the iPhone 17e simulator, 2026-09-28:

| | Memory |
|---|---|
| Keyboard today, trees built, swipe off | 59 MB (peak 64.5 MB) |
| English BK-tree, 30k words | 6.4 MB |
| English swipe lexicon | 4.2 MB |
| Khmer BK-tree, 22.6k words | 2.7 MB |

Apple doesn't document the extension limit (reported ~66–70 MB on current
devices), and simulator numbers aren't device numbers. French as the trees
stand would add 6.4–10.6 MB, plus a doubled peak while a rebuild swaps
trees. Step 0 makes room first. Take a device baseline (Xcode memory
gauge) before step 0 and after step 3.

## Steps (one commit each, tests green after each)

Engine first, settings UI last, so no build ever shows a French switch
that does nothing.

### 0. Compact BK-tree
- `BKTree` becomes flat arrays: `words: [String]`, `others: [String]`, and
  `firstChild`, `nextSibling`, `distanceToParent` as `[Int32]`/`[UInt8]`.
  This replaces a class instance plus a `[Int: BKTreeNode]` dictionary per
  node (~220 B/word) with ~40 B/word.
- Same `add` / `search` API and results. The existing correction and
  roman-ranker tests guard it; add one test that an old-style and a
  flat tree return identical results for a sample of queries.
- Record the before/after footprint in PROGRESS.md. English should go from
  ~6.4 MB to ~1–1.5 MB, which pays for French several times over.
- Swipe lexicon: store `keys` as `[UInt8]`, not `[Int]` (fewer than 40
  keys), for about a 4× smaller key storage.

### 1. French data and a French benchmark
- `tools/build_latin_ngrams.py` as in decision 1. It deletes old `lang = 2`
  rows first, so it can re-run, then runs `VACUUM`. `tools/README.md` says
  how to run it. Run it and commit the regenerated `akkhara.sqlite`.
- NOTICE: data sources, licences, attribution.
- `AkkharaKeyboardTests/LatinDataTests.swift`, against the real DB:
  - French unigrams exist (`être`, `français`) with cased forms in `other`
    (`paris` → `Paris`).
  - The three `<s>` context rows exist for lang 2.
  - `completions(prefix: "bonj", lang: 2)` contains `bonjour`.
  - `nextWords` after `je` is non-empty.
  - No bi- or trigram contains `tom`.
- French keystroke benchmark: about 30 original everyday French sentences
  (`TypingBenchmarkText.fr.txt`) replayed through the existing
  `TypingBenchmarkTests` model, one tap per letter. Record the baseline in
  PROGRESS.md; it is how later data or ranking tweaks are judged.

### 2. `LatinLanguage` and the dictionary fix (AkkharaKit)
- `enum LatinLanguage: String, CaseIterable { case english = "en", french = "fr" }`
  with `dbLang` (1, 2), `checkerLocale` (`en_US`, `fr_FR`), `displayName`.
- `LatinText.fold(_:)`.
- `TypingRules.contextLanguage(previous:enabled:count:isRomanSpelling:) -> LatinLanguage?`.
  `isEnglishContext` becomes "`contextLanguage` is non-nil" at its call site.
- `AkkharaDictionary`:
  - `nextWords` takes `langs: [Int32]?` instead of one lang.
  - Personal blending runs only for `langKhmer`, which fixes the French leak.
- `SharedStore.latinLanguages`, both copies, with the decision 2 migration.
  No UI yet.
- Tests:
  - `fold`.
  - `contextLanguage`: `je suis` → fr, `I am` → en, `neak mean` → nil,
    English-only enabled.
  - Existing `isEnglishContext` cases pass unchanged.
  - French completions carry no Khmer personal counts.

### 3. Corrector and provider use every enabled language
- `AkkharaCorrector`:
  - `english: BKTree` → `latin: [LatinLanguage: BKTree]`, and
    `specialCases` per language. Trees are built only for enabled
    languages, because the extension's memory limit is tight.
  - A changed language list triggers a rebuild. The check goes next to
    the custom-mappings version check in `refreshCustomMappingsIfNeeded`;
    the old trees serve until the new ones swap in.
  - `correct`: `correctBy` per enabled language, ordered by decision 3 and
    interleaved; then the existing roman/Latin interleave.
  - `correctBy`: the 0.99 accent rule. `tokenize` accepts any Latin letter
    for a Latin language (`école`). Sentence-start capitalisation applies
    to every Latin language.
  - `englishCorrections` → `latinCorrections(word:language:…)`.
- `SuggestionProvider`:
  - `completions`: dictionary prefix completions and UITextChecker
    completions/guesses per enabled language, the chosen language first.
  - `autocorrection`: decision 5.
  - Remembers the language of the last committed Latin word (decision 3).
- Next-word predictions are limited to Khmer plus the enabled Latin
  languages.
- Pure pieces (ordering, the misspelled-in-all rule taking checker results
  as input) go in AkkharaKit with tests.

### 4. Swipe
- `SwipeEngine`: one Latin lexicon holding every enabled language's words.
  Each word is keyed by its folded key sequence (`était` swipes as
  e-t-a-i-t) and commits accented. Rebuilt when the language list changes.
- `didSwipe`: the bigram lookup uses the chosen language.
- Test: `SwipeLexicon` accepts an accented word and decodes it from the
  folded path.

### 5. Long-press accents on the Latin layout
- As on iOS, whichever languages are on:
  - e: é è ê ë ē
  - a: à â æ á ä
  - c: ç
  - u: ù û ü ú
  - i: î ï í
  - o: ô œ ó ö
  - y: ÿ
  - n: ñ

  The shift page gets the uppercase forms. This uses the existing
  `Key.alternates` popup.
- Test in `KeyAlternatesTests`: `e` offers `é`, and shifted `E` offers `É`.

### 6. Settings UI
- ContentView: the "English suggestions" toggle becomes a NavigationLink,
  "Latin keyboard languages". It opens a checkmark list (English,
  Français), reorderable, where the first entry is the no-context default.
- Suggestion-bar chips: one chip per available language (EN, FR) replaces
  the "English" chip.
- Localizable strings (en, km).

### 7. Wrap up
- README, App Store listing, PROGRESS.md log line.
- Device check with English + French on:
  - `je suis tres content` → `très`
  - `I think tht` → `that`
  - `bonjour` and `aujourd'hui` untouched
  - swiping `était`
  - after a French sentence, the next sentence's first word is corrected
    as French
  - `sok sabay` still → Khmer
  - the first-launch tree build stays around its current time

## Out of scope for now
- Learning French/English words (PersonalNgrams is Khmer-only today).
- French typography: `« »` smart quotes, non-breaking space before `? ! : ;`.
- Accent-insensitive prefix completion (decision 4).
