import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("neural_confidence", Path(__file__).with_name("neural-confidence-decoder.py"))
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


def row(rival_lm=2., original_lm=0.):
    return {"hypotheses": {"greedy": "ab"}, "words": [{"peak": .2}],
            "nbest": [{"text": "ab", "ctc": 0., "lm": original_lm, "edits_from_greedy": 0, "affected_words": []},
                      {"text": "ac", "ctc": -1., "lm": 10., "edits_from_greedy": 1, "affected_words": [0]},
                      {"text": "ad", "ctc": -1., "lm": rival_lm, "edits_from_greedy": 1, "affected_words": [0]}]}


class MarginTests(unittest.TestCase):
    policy = {"mode": "combined", "audio_threshold": .55, "original_gap": 4., "rival_gap": 2.}

    def test_agreement_with_large_margins_accepts_without_reference(self):
        self.assertEqual(n.choose(row(), self.policy), "ac")

    def test_close_rival_or_original_abstains(self):
        self.assertEqual(n.choose(row(rival_lm=9.), self.policy), "ab")
        self.assertEqual(n.choose(row(original_lm=7.), self.policy), "ab")

    def test_neural_and_combined_winners_must_agree(self):
        r = row(rival_lm=11.)
        r["nbest"][2]["ctc"] = -3.
        self.assertEqual(n.evidence(r, .55)["text"], "ac")
        self.assertEqual(n.choose(r, self.policy), "ab")

    def test_confident_word_and_missing_distinct_rival_abstain(self):
        r = row()
        r["words"][0]["peak"] = .9
        self.assertEqual(n.choose(r, self.policy), "ab")
        r = row()
        r["nbest"].pop()
        self.assertEqual(n.choose(r, self.policy), "ab")

    def test_punctuation_equivalent_is_not_a_separate_rival(self):
        r = row()
        r["nbest"][2]["text"] = "ac!"
        self.assertEqual(n.evidence(r, .55)["reason"], "no_distinct_rival")

    def test_digit_and_acoustic_protections_remain(self):
        r = row()
        r["nbest"][1]["text"] = "a3"
        self.assertEqual(n.choose(r, self.policy), "ab")
        r = row()
        r["nbest"][1]["ctc"] = -5.
        self.assertEqual(n.choose(r, self.policy), "ab")


if __name__ == "__main__":
    unittest.main()
