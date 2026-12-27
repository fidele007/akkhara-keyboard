# Khmer dictation cleanup

Both apps clean a new decode before it joins earlier phrases. They keep user edits
and original spacing outside deleted spans. The shared Swift implementation in
`AkkharaKit/KhmerTranscriptCleanup.swift` returns UTF-16 ranges. Each client
shifts surviving confidence highlights and drops acoustic review candidates
for an edited phrase because the candidates refer to the original text.

The existing sound filter handles explicit noise tags and standalone sounds.
For likely Khmer fillers or a repeated pronoun, the dictionary segmenter reads the
whole run, including text beyond the typing window. Its lexicon uses KhmerWords
and the Khmer LSTM vocabulary, with inverse vocabulary rank as a frequency
estimate. This keeps the iOS host independent of the extension's SQLite database.

The model compares the log probability of the **same next one or two words**
with and without the candidate, using up to five preceding words. This avoids
rewarding deletions simply because the result is shorter. A filler needs a
gain above 0.5. A restart needs a gain above −1, after the check below.
Unknown neighbours and several common name contexts block edits.
These are the stage 2 thresholds. Stage 3 can adjust them using the recording.

## Restarts and meaningful repetitions

ខ្ញុំ, វា, គេ, គាត់ and យើង repeat for two reasons. A speaker restarts
(ថាវា វា ខូច), or one clause ends with the pronoun and the next begins with it
(ជួយគាត់ គាត់…, របស់ខ្ញុំ ខ្ញុំ…). Khmer writes both the same way.

The word before the first copy decides. Repeats are **kept by default** and
collapse to the last copy only where a clause begins, because there the first
copy can only be a subject. That means the start of the text, after
punctuation, or after ក៏, ថា, ព្រោះ, ហើយ, តែ, ប៉ុន្តែ, ពេល, ដែល, an
interjection (អូ, បាទ, អញ្ចឹង…) or a filler. After Latin text or digits
the pronoun may be an object, so it stays. បើ is left out on purpose:
បើខ្ញុំ ខ្ញុំ… (“as for me, I…”) is a normal construction.

Results are in the [conversation benchmark](KHMER_CONVERSATION_BENCHMARK.md).
The stage 2 and 3 tables below were measured before this rule.

## Stage 3 — timing and hesitation detection

The Khmer Omnilingual decoder retains the same beam output and confidence
values. For potential cleanup cases, `DictationTiming.swift` uses Viterbi
alignment to find the first emitting frame of each cluster along a valid CTC
path. A frame is 20 ms. Offsets follow the text through space collapsing and
sound removal. They are discarded before live phrases join or go to review.

Both platforms compare the time between the candidate and the next word
with the energy of the intervening audio. A quiet run is at least 20 dB below
the loudest 20 ms frame in that interval. The default rules are as follows.

- For a rapid restart (60–240 ms between emissions) or a sustained sound
  (360–700 ms with less than 120 ms of continuous quiet), allow a
  restart to be removed when the context gain exceeds −1.5.
- For a sustained hesitation, lower the filler threshold to −0.5. Laughter
  keeps its existing threshold.

An earlier rule kept any repeat with 400 ms of quiet between the copies. It was
removed because speakers also pause before restarting (720 ms in one benchmark
clip), and the clause check now protects the repeats it was meant for.

The same dictionary, name and context protections still apply. The timing
check uses estimates of word onsets. It cannot identify laughter that the
decoder has already turned into a different word. Missing or invalid alignment,
greedy fallback, multi-piece decodes and the legacy Whisper path use stage 2.

### Stage 3 compared with stage 2

The same 84 recordings and references were used on each platform. Raw decodes
and stage 2 text matched the previous run on every clip. On iOS, the comparison
replayed the captured alignment with the same PCM audio. On Android, both
versions ran directly after each ONNX decode. Twelve recordings per platform
triggered alignment, including possible matches inside legitimate words.

| Character error rate | Stage 2 | Stage 3 |
|---|---:|---:|
| iOS, all 84 | 15.17% | 14.99% |
| Android, all 84 | 14.81% | 14.63% |
| iOS, 22 cleanup targets | 27.47% | 26.57% |
| Android, 22 cleanup targets | 26.93% | 26.03% |

Each platform had five fewer character errors out of 2,789 reference scalars.
Both removed one extra ខ្ញុំ in clip 12032, where the emissions were 560 ms
apart and the audio stayed active. Android also removed a duplicate in personal
clip 40. The reference contained a different missing word, so edit distance
stayed the same. No clip had a higher error count. All 12 preservation cases
remained unchanged. The thresholds were developed using these recordings.
One improved clip is too little evidence to predict gains on unseen speakers.

## Stages 1 and 2 benchmark on 84 recordings

Each clip was decoded once per platform at 16 kHz, using the iOS Simulator
(Core ML int8) and an arm64 Android emulator (ONNX int8), with the shared CTC
character language model. Each cleanup variant saw the same raw output for
its platform. The two decoders produced different text on 25 clips.

Character error rate (CER) is total Unicode scalar edit distance divided by
reference length. Scoring ignores whitespace and punctuation and maps ្ដ to ្ត.
Lower is better. The 84 references contained 2,789 scored scalars.

| Platform and subset | Previous cleanup | Segmentation only | Segmentation + context |
|---|---:|---:|---:|
| iOS, all 84 | 15.53% | 14.99% | 15.17% |
| Android, all 84 | 15.17% | 14.81% | 14.81% |
| iOS, 50 personal | 6.59% | 6.88% | 6.59% |
| Android, 50 personal | 6.36% | 6.65% | 6.36% |
| iOS, 22 cleanup targets | 29.26% | 25.67% | 27.47% |
| Android, 22 cleanup targets | 28.73% | 26.03% | 26.93% |
| iOS, 12 preservation cases | 31.76% | 31.76% | 31.76% |
| Android, 12 preservation cases | 31.15% | 31.15% | 31.15% |

On each platform the combined rules improved two clips (870 and 2103) and
left 82 unchanged against the previous cleanup. Segmentation alone improved
four iOS clips and three Android clips, but damaged personal clip 22 on both.
There the two occurrences of ខ្ញុំ serve different roles in successive clauses.
The default prioritizes preserving that meaning.

For a separate text-only check, both apps processed both sets of 84 raw
decodes and all 84 source transcripts. Their final outputs matched on all 252
inputs. On the 22 source transcripts marked for cleanup, previous rules matched
11 normalized targets, segmentation alone matched 22, and combined rules
matched 17. Segmentation alone damaged three of the other 62 source transcripts.
Combined rules preserved all 62.

### Sample and limitations

- Personal samples are own_voice3 clips 01–50 with their existing references.
- Conversational samples are local kmcorpus records, indexed from 1 across
  sorted training parquet shards. Cleanup targets use the existing transcripts
  with អឺ, repeated ហា laughter or the first of two consecutive ខ្ញុំ removed.
  IDs are 221, 561, 591, 870, 881, 1111, 2103, 4506, 4560, 4778, 4938, 5129,
  5204, 10305, 10340, 11363, 11677, 12032, 12260, 13203, 13593 and 13925.
- Preservation IDs are 495, 699, 816, 1114, 1838, 2053, 9094, 11451, 11772,
  11966, 13136 and 13509. Their source transcripts were left intact.
- This is a targeted development sample. Cleanup labels reflect editorial
  judgments and the sample informed threshold selection. It cannot estimate
  performance on unseen speakers. Some fillers never reached the text stage.
  Laughter decoded as an ordinary word remained unchanged.
