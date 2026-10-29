# Dictation model comparison — 2026-10-29

Keep the current Android model. The available fine-tuned replacement does not
improve either fresh evaluation set. The larger 1B model improves FLEURS read
speech in prior evaluations, but regresses on personal everyday messages.

## Fresh comparison

Both models use the same Android Khmer-only CTC greedy decoder, four CPU threads
on this Mac, complete recordings, 30-second chunking and identical character
error scoring. Whitespace, zero-width separators and punctuation are excluded;
Khmer spellings such as ្ដ and ្ត are **not** folded together. These are accuracy
checks, not Android latency or microphone measurements.

| Model | Personal messages: 50 clips | Separate FLEURS subset: 100 clips |
| --- | ---: | ---: |
| Current ONNX int8 | **7.17%** (125 / 1,744 edits/chars) | **11.47%** (1,540 / 13,428) |
| Fine-tuned `omni1`, float32 | 7.97% (139 / 1,744) | 11.54% (1,550 / 13,428) |

The separate subset selects one recording per unique normalized sentence from
335 eligible FLEURS test sentences. Selection is fixed by SHA-256 of
`20261029:<normalized reference>`, before examining model outputs. None of its
references overlap the local training manifest. The personal references also
have zero text overlap with the local training and donation manifests. This
does not establish that upstream pretrained models never saw these benchmarks.
The FLEURS difference is small; it provides no demonstrated gain for `omni1`.

`omni1` fixes `មេឃ` in personal clip 11, but still writes `ឆាត្រ` instead of
`ឆ័ត្រ` and adds more errors elsewhere. Selecting a replacement using this one
example would miss the broader regression. Full clip 14 is correct in both.

## Broader cached evaluations

These are existing hypotheses, rescored consistently here, **not fresh runs**.
Every cached file identity and reference was checked against the current test
inputs. Raw cache hashes are recorded with the results. The base row is an
earlier float-model run; it is not the shipped ONNX int8 measurement above.

| Model | Personal messages: 50 clips | All FLEURS test: 771 clips |
| --- | ---: | ---: |
| Base 300M, Khmer-only | **7.28%** | 11.55% |
| Fine-tuned `omni1`, Khmer-only | 7.97% | 11.83% |
| 1B CTC, Khmer-only | 8.08% | **10.34%** |
| Whisper `turbo1` | 8.60% | 14.01% |
| Qwen 0.6B Khmer | 14.79% | 16.90% |

The cached 1B model is a tradeoff, not an overall winner for everyday dictation;
it would also need an Android export and device testing. No candidate was
exported, uploaded, published or installed during this comparison.

## Reproduce

```sh
ASR=../akkhara-asr
"$ASR/build/khmer_asr/coreml-venv/bin/python" android/tools/compare-dictation.py \
  --asr "$ASR" \
  --own "$HOME/Sync/Projects/Akkhara Keyboard/gboard_manual/own_voice3" \
  --output /tmp/akkhara-model-comparison.json
```

The script requires the existing local checkpoints, cached evaluations, NumPy,
ONNX Runtime, PyTorch, SoundFile and safetensors. It writes per-clip outputs and
aggregate scores; compact committed evidence, selected test filenames and cache
hashes are in `evaluation/model-comparison-2026-10-29.json`.

For further accuracy work, test language-aware decoding on these same two sets
before changing production behavior. Keep the model-level vowel example as a
diagnostic, rather than a replacement acceptance test by itself.
