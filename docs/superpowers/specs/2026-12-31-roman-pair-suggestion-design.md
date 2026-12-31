# Roman run suggestion

**Status:** built on iOS and Android, 2026-12-31. First tested for two words, then extended to runs of up to six.

## Why

Space leaves an ambiguous roman word in Latin. The next word often settles
it, but nothing goes back: the user has to fix the first word by hand. At a
sentence start the leftover Latin word also stops Space from converting the
next one (`TypingRules.isLatinContext`). Mid-sentence, Khmer among the last
two words lets the next word convert, but two leftovers in a row block
everything after them.

## What

While a word after leftover roman words is typed, the bar offers them all as
Khmer: one suggestion that replaces the run.

- Suggestion only. Space never commits the run.
- Two to six words, no phrase table. Same ranking as today (spelling weight ×
  0.8 Khmer LSTM + 0.2 n-grams), applied to the words together.
- Every word a whole spelling, and the best reading at least 70% of the
  score of all readings kept (`RomanRanker.runShare`).
- Only when the run starts at a sentence start or straight after Khmer, is
  nothing but letters and spaces, and no word of it was kept by the user.
- Not when two neighbours read as an enabled Latin language.
- iOS and Android: ranking in the shared engine, plus replacing the run
  on each. Mid-sentence the first word is glued to the Khmer before it (ខ្ញុំneak tov);
  only `neak tov` is replaced.
- A pick teaches each word for its own spelling, never the phrase.

Non-goals: runs over six words (not measured), auto-commit, new spellings.

## Approaches

1. **Rank the words together (chosen).** Works for any run, nothing to
   maintain. Costs a few extra model steps per keystroke.
2. A phrase dictionary. Precise, but only knows listed phrases, each in many
   spellings.
3. Correct `w1` silently after `w2`, as English does (form the → from the).
   Fewer taps, but a wrong guess changes text already typed. Possible later.

## Pass marks

Set before any result was seen. `ml/roman2khmer/comparison/compare_pairs.py`,
display threshold tuned on half the sentences, judged on the other half,
second word typed whole:

| Measure | Pass |
|---|---|
| Offered pairs that are exactly right | at least 80% |
| Offers that are wrong and push the right second word out of the top two | at most 5% |
| English sentences given a false Khmer pair | at most 1% |
| Right offers per 100 words of everyday text (Tatoeba) | at least 1 |

## Results, 2026-12-31

All four marks met with random stored spellings. Threshold from the dev half:
0 (always offer). Test half, second word typed whole:

| | Tatoeba | YouTube speech | kmcorpus | Pass |
|---|---|---|---|---|
| Pair exactly right | 85.4% | 82.2% | 88.3% | 80% |
| Crowds out the right second word | 2.6% | 3.4% | 1.8% | 5% |
| Right offers per 100 words | 16.3 | 20.8 | 19.8 | 1 |

English sentence openings with a false pair: 0.9% of 3,000 (pass: 1%).

- **The second word helps.** Word 1 right: 74.5 / 71.6 / 81.9% alone, 91.9 /
  89.4 / 93.8% with word 2. Both right: 69.5 / 66.2 / 77.4% ranked one after
  the other, 85.4 / 82.2 / 88.3% together.
- **With each word's first listed spelling** (Tatoeba) far fewer words are left
  over (10.4%, not 25.1%), and at threshold 0.3 the pair is right 78.7% of
  the time: just under the mark.
- **English after Khmer** gets a false pair 1.4% of the time (no mark was set).
- **Half-typed second word:** right only 40-53%. Offer only once word 2 is
  a whole spelling.

Threshold 0.7 fixes the weak spots: 92 / 92 / 95% right, 88% with first
listed spellings, 0.5% false on English in both places, and still 5 to 18
right offers per 100 words. It was picked after seeing these numbers.

Limits: spellings are sampled from the dictionary, not from real typing, so
the offer rates are estimates; the words before are assumed right; French
wasn't tested; the personal counts, the user's kept words and speed on a
phone aren't simulated.

## Longer runs, 2026-12-31

Typing on with no picks, 71 to 84% of the stuck words sit in runs of three or
more. The run read as built (0.7, whole spellings only, `Typist.run`):

| Words | Tatoeba | First listed spelling | YouTube speech |
|---|---|---|---|
| 2 | 93% | 91% | 92% |
| 3 | 92% | 94% | 91% |
| 4 | 93% | 90% | 91% |
| 5 | 90% | 91% | 93% |
| 6 | 86% | 95% | 90% |

Offered in 73 to 87% of the chances. The longest rows are small (22 to 51
offers in the first two columns). Not split into tuning and test halves; 0.7
was fixed before.

False offers on English: 17 of 5,126 two-word openings, 1 of 4,960 at three
words, 1 of 4,703 at four, none of 8,310 at five or six. French isn't measured.

A common English word that starts a run (ta) lets English autocorrect change
the next one (neak → neal), which breaks the run: 8 of 646 stuck words are
open to it. Left as it is.
