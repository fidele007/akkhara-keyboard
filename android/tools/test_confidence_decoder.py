import importlib.util
from pathlib import Path
import unittest

import numpy as np

spec = importlib.util.spec_from_file_location("confidence", Path(__file__).with_name("confidence-decoder.py"))
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)


class ConfidenceTests(unittest.TestCase):
    def test_confidence_matches_ctc_collapse_and_peak(self):
        p = np.array([[.1, .8, .1], [.2, .7, .1], [.9, .05, .05], [.1, .6, .3]])
        text, features = c.token_confidence([np.log(p)], ["", "ក", "ខ"], np.ones(3, bool))
        self.assertEqual(text, "កក")
        self.assertEqual(len(features), 2)
        self.assertAlmostEqual(features[0]["peak"], .8)
        self.assertAlmostEqual(features[1]["peak"], .6)
        self.assertGreater(features[0]["entropy"], features[1]["entropy"])

    def test_chunk_spaces_match_existing_decoder(self):
        logits = np.array([[0., 5., 0.], [0., 0., 5.]])
        pieces = ["", "a", " "]
        allowed = np.ones(3, bool)
        text, features = c.token_confidence([logits, logits], pieces, allowed)
        self.assertEqual(text, "".join(c.d.check.greedy(x, pieces, allowed) for x in [logits, logits]))
        self.assertEqual(len(features), len(c.d.check.clean(text)))

    def test_entropy_uses_competing_distribution(self):
        # Same selected-token probability; diffuse competitors have more entropy.
        p = np.array([[.49, .5, .005, .005], [.2, .5, .15, .15]])
        _, a = c.token_confidence([np.log(p[:1])], ["", "ក", "ខ", "គ"], np.ones(4, bool))
        _, b = c.token_confidence([np.log(p[1:])], ["", "ក", "ខ", "គ"], np.ones(4, bool))
        self.assertAlmostEqual(a[0]["peak"], b[0]["peak"])
        self.assertGreater(a[0]["entropy"], b[0]["entropy"])

    def test_alignment_and_insertion_boundary_protection(self):
        words = [{"start": 0, "end": 2}, {"start": 2, "end": 4}]
        self.assertEqual(c.alignment("abcd", "abxcd"), [(2, 2)])
        self.assertEqual(c.affected(words, [(2, 2)]), [0, 1])
        self.assertEqual(c.affected(words, [(1, 2)]), [0])
        self.assertEqual(c.affected(words, [(0, 0)]), [0])
        self.assertEqual(c.affected(words, [(4, 4)]), [1])
        for a, b in [("aab", "ab"), ("ab", "ba"), ("", "aa"), ("aa", ""), ("កខគ", "កឃគ")]:
            self.assertEqual(len(c.alignment(a, b)), c.d.check.edits(a, b))

    def test_auc_direction_ties_and_single_class(self):
        self.assertEqual(c.auc([True, False], [.1, .9]), 1.)
        self.assertEqual(c.auc([True, False], [.9, .1]), 0.)
        self.assertEqual(c.auc([True, False], [.5, .5]), .5)
        self.assertIsNone(c.auc([False, False], [.1, .9]))

    def test_word_offsets_preserve_spaces_and_removed_punctuation(self):
        from types import SimpleNamespace
        seg = SimpleNamespace(is_khmer_letter=lambda ch: "ក" <= ch <= "៓",
                              _segmenter=SimpleNamespace(segments=lambda text: [(text, False)]))
        words = c.word_spans("កខ គ។ 12!", seg)
        self.assertEqual([(w["text"], w["start"], w["end"]) for w in words],
                         [("កខ", 0, 2), ("គ", 2, 3), ("12", 3, 5)])

    def test_confidence_gate_still_checks_numbers_audio_and_score(self):
        policy = {"mode": "restricted", "metric": "peak", "threshold": .4, "min_gain_per_edit": 2.}
        for source, target, acoustic, neural in [("12", "13", -1., 100.),
                                                  ("ab", "ac", -5., 100.),
                                                  ("ab", "ac", -1., 5.)]:
            row = {"hypotheses": {"greedy": source}, "words": [{"peak": .1}],
                   "nbest": [{"text": source, "ctc": 0., "lm": 0., "edits_from_greedy": 0, "affected_words": []},
                             {"text": target, "ctc": acoustic, "lm": neural,
                              "edits_from_greedy": 1, "affected_words": [0]}]}
            self.assertEqual(c.choose(row, policy), source)

    def test_neural_ranking_cannot_change_confident_words_or_read_labels(self):
        row = {"hypotheses": {"greedy": "abcd"},
               "words": [{"peak": .2}, {"peak": .95}],
               "nbest": [{"text": "abcd", "ctc": 0., "lm": 0., "edits_from_greedy": 0, "affected_words": []},
                         {"text": "axcd", "ctc": -1., "lm": 20., "edits_from_greedy": 1, "affected_words": [0]},
                         {"text": "abcx", "ctc": -1., "lm": 100., "edits_from_greedy": 1, "affected_words": [1]}]}
        policy = {"mode": "restricted", "metric": "peak", "threshold": .4, "min_gain_per_edit": 0.}
        self.assertEqual(c.choose(row, policy), "axcd")
        # Insertion at the boundary touches both words and is rejected.
        row["nbest"][1]["affected_words"] = [0, 1]
        self.assertEqual(c.choose(row, policy), "abcd")


if __name__ == "__main__":
    unittest.main()
