# Khmer cleanup on held-out FLEURS speech

**Context scoring prevented the only harmful edit on both platforms.** After
context scoring, every transcript matched its own raw decode exactly. Timing
made no further edits. These recordings test whether cleanup damages read
speech. They contain no confirmed cleanup targets, so this run cannot measure
how many genuine hesitations the system removes.

## Results

Character error rate is lower when fewer edits separate a transcript from
its reference. Each platform processed all 200 clips without empty outputs.

| Cumulative processing | iOS errors | iOS CER | Android errors | Android CER |
|---|---:|---:|---:|---:|
| Raw recognition | 2,550 | 9.620% | 2,542 | 9.590% |
| Basic sound filter | 2,550 | 9.620% | 2,542 | 9.590% |
| Stage 1 · Khmer segmentation | 2,552 | 9.628% | 2,544 | 9.597% |
| Stage 2 · Context scoring | 2,550 | 9.620% | 2,542 | 9.590% |
| Stage 3 · Timing and audio energy | 2,550 | 9.620% | 2,542 | 9.590% |

The two raw decoders differed on 91 clips, counting spacing differences.
Cleanup decisions agreed on every clip. Four clips on each platform triggered
alignment. Only prompt 1859 (clip 155) changed at any stage.

| Prompt 1859, first word | Text |
|---|---|
| Reference | អឺរ៉ុប |
| Raw recognition | អឺរ៉ុក |
| Segmentation alone | រ៉ុក |
| Context and timing | អឺរ៉ុក |

Both recognizers misspelled the word for Europe. Segmentation then mistook
the first two scalars for a hesitation. Context scoring prevented the extra
deletion while leaving the original recognition error in place.

Keep the context check enabled. The [previous 84-clip development benchmark](KHMER_TRANSCRIPT_CLEANUP.md)
included conversational restarts and informed threshold choices. Its overall
error rate and this test's rate come from different speech and references.
A separate speaker-disjoint conversational set with human-marked fillers and
intentional repetitions would be needed to confirm the timing benefit.

[Per-clip scores and change flags](khmer-cleanup-fleurs.tsv) are in run order.
The file contains identifiers and metrics only.

## How the sample was selected

The [FLEURS paper](https://simran-khanuja.github.io/assets/fleurs_slt.pdf#page=2)
describes separate speakers for training, development and test. The
[Omnilingual Khmer model card](https://huggingface.co/Darayut/Omnilingual-ASR-Khm)
lists FLEURS as a held-out evaluation. The Khmer test metadata provides prompt
IDs and gender labels, without individual speaker IDs. The speaker holdout
therefore relies on the published split. The 200 clips represent 200 prompts.
The number of distinct speakers is unknown. Neither the earlier conversational
sample nor the upstream pretraining records support an independent check of
speaker identity across corpora.

1. Start with the 771 recordings in the Khmer FLEURS test split. Keep single
   clips up to 30 seconds. Exclude normalized references present in the local
   train, conv and valid manifests or the previous 84-clip development sample.
   No references overlapped those sources.
2. Prioritize prompts containing អឺ, អ៊ឹម, ហាហា or consecutive ខ្ញុំ. This
   includes four prompts containing អឺរ៉ុប and one containing ក្រអឺតក្រទម.
   Sort next by the dataset label (FEMALE first), then by the hexadecimal
   SHA-256 of `akkhara-holdout-v1:` followed by the original WAV filename.
   Keep one clip per prompt ID and normalized sentence, up to 100 per label.
3. Convert each full clip to 16 kHz mono PCM16. All 200 audio hashes were
   distinct. The audio and reference files on the host and emulator matched
   byte for byte. Total duration was 3,105.06 seconds, spanning 5.04 to 29.22
   seconds per clip. No artificial fillers, splices or repetitions were added.
4. Run the int8 Omnilingual Core ML model on an iPhone 17 simulator and the
   int8 ONNX model on an arm64 Android emulator. Use the shared CTC beam and
   each platform's bundled Khmer language model. Decode once per platform per
   clip. Compare the original text, basic sound filtering, segmentation without
   contextual validation, segmentation with validation, and full cleanup with
   audio timing. Keep the rules and thresholds from the development run fixed.
5. Count Unicode scalar edits after removing whitespace, zero-width spaces
   and punctuation and folding ្ដ to ្ត. Divide total edits by the 26,507
   normalized reference scalars. The text-change flags compare exact outputs
   before scoring normalization. The alignment flags indicate a possible
   match screened by the decoder, not a confirmed hesitation.
