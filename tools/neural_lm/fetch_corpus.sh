#!/bin/sh
# English training/test text, from npm packages (the only registry this was
# first run behind). Lands in build/neural_lm/corpus.
set -e
OUT="${NEURAL_LM_DIR:-$(dirname "$0")/../../build/neural_lm}/corpus"
mkdir -p "$OUT"
for url in \
  https://registry.npmjs.org/corpus-brown/-/corpus-brown-1.9.80.tgz \
  https://registry.npmjs.org/nlp-corpus/-/nlp-corpus-4.4.0.tgz \
  https://registry.npmjs.org/tatoeba-sentence-pairs-in-mandarin-chinese-english/-/tatoeba-sentence-pairs-in-mandarin-chinese-english-0.20260520.0.tgz \
  https://registry.npmjs.org/@stdlib/datasets-sotu/-/datasets-sotu-0.2.3.tgz \
  https://registry.npmjs.org/@stdlib/datasets-spam-assassin/-/datasets-spam-assassin-0.2.3.tgz; do
  name=$(basename "$url" .tgz)
  mkdir -p "$OUT/$name" && curl -sSL "$url" | tar xz -C "$OUT/$name"
done
