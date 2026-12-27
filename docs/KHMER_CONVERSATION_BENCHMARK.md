# Khmer cleanup on spontaneous conversations

**The clause rule for restarts fixes every ខ្ញុំ and វា restart it can tell
apart, and no longer deletes a meaningful repeat.** The 32 clips and both
platforms' raw transcripts are the same as in the first run.

| | First run | With the clause rule |
|---|---:|---:|
| iOS errors (CER) | 325 (31.93%) | **310 (30.45%)** |
| Android errors (CER) | 329 (32.32%) | **312 (30.65%)** |
| Restarts collapsed, of the 6 in the raw text (021–026) | 3 | **5** |
| Meaningful repeats damaged, of 5 controls | 1 | **0** |
| Clips better / worse than raw, iOS | 4 / 1 | 6 / 0 |
| Clips better / worse than raw, Android | 3 / 1 | 6 / 0 |

- **Fixed.** 023 (ក៏ខ្ញុំខ្ញុំ), 025 (វា វា វាដូច) and 026 (ថាវា វា ខូច).
  031 (បើខ្ញុំខ្ញុំធ្វើបាន) keeps both words.
- **Given up.** 022 decodes to the same បើខ្ញុំខ្ញុំ as 031, though the
  speaker restarted there. The rule keeps both, which costs one character in
  022 and saves five in 031.
- **Incidental.** 020 loses a second ខ្ញុំ on both platforms. The audible restart
  in that clip was អត់.

**These clips are now a development set.** The rule was designed after seeing
their failures, so the numbers above do not predict accuracy on new speakers.

Three wider checks looked for new deletions:

- **214 other transcripts** with a repeated pronoun, from kmcorpus and
  the podcast and training text, excluding these clips. The rule edits 25. Read
  one by one, all 25 look like restarts or recognizer loops. The old
  rule edited 21, including meaningful repeats such as
  ដល់ម៉ាក់ខ្ញុំ ខ្ញុំអរគុណ. ពេល joined
  the rule after this reading showed it was missing. The judgments come from text
  without audio, by the assistant that wrote the rule.
- **200 read-speech clips** ([FLEURS](KHMER_CLEANUP_HOLDOUT.md)). No edits on
  either platform. The final word list was replayed on their saved decodes.
- **84 earlier clips.** Each platform has five more errors than the previous
  rule (iOS 14.99% → 15.17%, Android 14.63% → 14.81%), all from clip 12032,
  មកកៀកខ្ញុំ ខ្ញុំគិត… (“close to me, I thought…”). Its reference was made by
  deleting the first ខ្ញុំ automatically, so the reference looks wrong and was
  left unchanged.

# First run, before the clause rule

Both apps corrected **three of four audible ខ្ញុំ restarts** and removed one
meaningful ខ្ញុំ in five repetition controls. All edits involved repeated
ខ្ញុំ. Neither app directly removed a hesitation or laughter in this sample.
The raw decoders often skipped these sounds or produced ordinary words
instead. An unchanged transcript alone cannot establish recognition quality.

## Results

32 clips from 12 Rothnak podcast videos, 132.65 seconds of audio. Each row
includes preceding stages. Better and worse count clips with fewer or more
character errors than raw recognition on the same platform.

| Processing | iOS errors | iOS CER | Better / worse | Android errors | Android CER | Better / worse |
|---|---:|---:|---:|---:|---:|---:|
| Raw | 331 | 32.51% | — | 332 | 32.61% | — |
| Basic sound filter | 331 | 32.51% | 0 / 0 | 332 | 32.61% | 0 / 0 |
| 1 · Segmentation | 325 | 31.93% | 5 / 2 | 329 | 32.32% | 4 / 2 |
| 2 · Context | 328 | 32.22% | 3 / 1 | 329 | 32.32% | 3 / 1 |
| 3 · Timing and energy | 325 | 31.93% | 4 / 1 | 329 | 32.32% | 3 / 1 |

Both native tests passed with 32 nonempty transcripts each. Nine raw
transcripts differed across platforms, including spacing. Both decoders
generated alignments for the same nine clips.

- **Restarts.** Stage 1 collapsed ខ្ញុំ in 021–024. Context preserved the
  restart in 023 by mistake. Timing left it in place. In 025 and 026 both
  apps retained repeated វា. The other non-ខ្ញុំ restarts were already
  absent or misrecognized in the raw text.
- **Meaningful repetition.** Context protected ដូចខ្ញុំ ខ្ញុំ in 033. In 031
  the speaker said របស់ខ្ញុំ ខ្ញុំធ្វើបានប្រាំបី (“my … I did eight”).
  Both decoders misheard របស់ as បើ. All three stages then deleted one
  ខ្ញុំ, losing the distinction between possessor and subject.
- **Timing.** The only change from stage 2 was iOS clip 020. Timing removed
  a spurious second ខ្ញុំ, saving three character errors. The audible restart
  was អត់, so this improvement does not count as a corrected spoken restart.
  Android kept the extra ខ្ញុំ. The raw prefixes differed (អូយ versus អូ).
- **Laughter and hesitation.** No raw transcript had a literal អឺ or
  ហាហា marker. In 011 laughter preceded two spoken “OK”s and both raw
  outputs contained only one. In 035 a trailing អា remained. These clips
  give little evidence about removal of explicit sound markers.

## Sample and limits

The [per-clip results](khmer-cleanup-conversations.tsv) include Rothnak
source links, original clip numbers and times, clean references, outputs,
alignment flags and edit counts. The source videos are credited to Rothnak
under Creative Commons Attribution. References are edited transcriptions.
No audio is distributed here.

I used automatic transcripts and YAMNet laughter scores to find candidates,
then listened and wrote clean references before running either app. Labels
overlap. H marks filled pauses (20 clips), L laughter (9), R stutter-like
repetitions or restarts (10), and C intentional repetition controls (5).
R describes audible behavior only. References omit fillers, laughter and
involuntary repeats while keeping meaningful repetitions and spoken repairs.
These are single-pass judgments. Overlapping voices, English spellings and
Khmer spelling variants affect absolute CER. This small targeted set cannot
estimate everyday error rates.

**Speaker separation is provisional.** The videos share no source IDs with
the local kmcorpus, YODAS2 or agreement sets. No normalized reference matched
the local train, conv, valid or test manifests or either prior benchmark.
I compared each candidate's whole-clip CAM++ speaker embedding against
up-to-four-second segments from all 284 prior benchmark recordings and
184 samples from iAny and OpenSLR42. Before decoding I excluded clips 008,
012 and 030 from 35 candidates using a maximum cosine similarity cutoff
of 0.55. This heuristic is uncalibrated for Khmer and mixed voices. Hosts
recur across episodes. Cross-corpus speaker IDs and upstream pretraining
membership are unavailable, so the screen cannot guarantee unseen speakers.

## Procedure

Both platforms processed the same full, unspliced mono 16 kHz PCM16 clips.
The iPhone 17 simulator ran int8 Core ML and the arm64 Android emulator ran
int8 ONNX. Each platform decoded once per clip using the existing Omnilingual
pipeline and [cleanup rules](KHMER_TRANSCRIPT_CLEANUP.md). No thresholds
were tuned for the first run. As in the [read-speech benchmark](KHMER_CLEANUP_HOLDOUT.md),
CER is the sum of Unicode scalar Levenshtein distances divided by 1,018
reference scalars after stripping whitespace, zero-width spaces and
punctuation and folding ្ដ to ្ត.
