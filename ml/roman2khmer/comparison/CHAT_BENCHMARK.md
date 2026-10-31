# Chat benchmark

`chat_benchmark.jsonl` freezes 103 cases with explicit provenance:

- 70 existing typing-log events, including 68 accepted targets and two
  declined corrections; the original casing and context are preserved.
- The ten mappings supplied by the project owner, labeled coverage checks.
- Five authored ambiguity/mixed-context regressions, including `te`/`teas`
  and `yu`/`yy`. The `yu` example is explicitly a partial input.
- Six authored Latin-preservation checks.
- Twelve authored phonetic challenges, split into six development and six
  evaluation targets. They are not claimed to be observed typing errors.

The logged dev/test split groups by target word so repeated words cannot
appear in both groups. Constructed phonetic dev/test targets are also
disjoint. The dictionary knows target words; this is a ranking evaluation,
not an unseen-vocabulary or independent language-model training test.
Existing log events can disagree about a preferred conversion in the same
context; positive and negative events remain separate rather than rewriting
the user's history to make the benchmark consistent.

## Run

From `ml/roman2khmer/` with the existing numpy/rapidfuzz dependencies:

```sh
python -m comparison.build_chat_benchmark
python -m comparison.chat_benchmark --out /tmp/chat-current.json
```

`--db` selects a database; `--ranker` selects a Python reference snapshot.
`chat_baseline.json` records the state after the 802-alias import, before
the phonetic experiment. Preserve it when running subsequent comparisons.

The evaluator normalizes casing/apostrophes and context tokens as the Swift
engine does. With English and French enabled, it preserves common Latin
words (count >= 2000), and rarer words supported by an attested bigram when
the preceding context is confidently in that language. Khmer context takes
precedence. Automatic
conversion is evaluated only for complete inputs. It does not model personal
learning, custom overrides, the neural language model, or English suggestion
interleaving; results are not a full keyboard UI accuracy score.

## Baseline, 2026-10-31

| Group | Intended first | Intended in first two |
| --- | --- | --- |
| Observed log dev | 15/18 | 18/18 |
| Observed log test | 40/50 | 45/50 |
| Supplied mappings | 7/10 | 9/10 |
| Ambiguity regressions | 3/5 | 5/5 |
| Authored phonetic dev | 4/6 | 4/6 |
| Authored phonetic test | 5/6 | 5/6 |

All supplied targets remain selectable, including the low-frequency អេះ.
Neither logged declined correction is auto-committed, and none of the
accepted log targets is incorrectly auto-committed in this configuration.
The Latin checks expose one existing failure: `ban` after `lift the` can
convert to បាន because its English corpus count is below the current guard
threshold. This is recorded as a failure, not removed from the benchmark.
The other five Latin checks pass. Dataset size is too small for broad
accuracy claims; coverage and authored challenges are reported separately.

## Mixed-language fix, 2026-10-31

`chat_mixed_language_fix.json` records the new guard. `ban` after `lift the`
is now preserved: both context words read as English and `the ban` occurs
in the English bigram table. All six Latin-preservation checks pass. The
other 102 cases keep exactly the same ranked suggestions and auto-commit
decisions; only the `ban` case's automatic conversion changes.

The guard requires a known phrase, so incidental English unigram noise for
a roman spelling such as `tov` does not by itself block a language switch.
Khmer context (e.g. ខ្ញុំ ចង់ `ban`) still allows បាន when the normal
ranking and ambiguity checks approve it. Explicit custom mappings retain
their existing priority. Disabled Latin languages do not provide evidence.
Swift tests cover these boundaries, casing/punctuation, French context,
and the shipped English/Khmer counts.
