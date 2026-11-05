"""Tiny exhaustive CTC checks, independent of model files and evaluation audio."""
import importlib.util
import itertools
from pathlib import Path
import unittest

import numpy as np

spec = importlib.util.spec_from_file_location("decoders", Path(__file__).with_name("compare-decoders.py"))
d = importlib.util.module_from_spec(spec)
spec.loader.exec_module(d)


class CTCTest(unittest.TestCase):
    def test_forward_and_unpruned_beam_match_enumerated_alignments(self):
        probabilities = np.array([[.3, .5, .2], [.6, .1, .3], [.2, .5, .3], [.3, .4, .3]])
        expected = {}
        for path in itertools.product(range(3), repeat=4):
            seq = d.collapse(path)
            expected[seq] = expected.get(seq, 0) + np.prod([probabilities[i, t] for i, t in enumerate(path)])
        lp = np.log(probabilities)
        beam = d.beam_search(lp, np.ones(3, bool), width=100, topk=3)
        feasible = {seq for seq in beam if np.isfinite(d.ctc_score(lp, seq))}
        self.assertEqual(feasible, set(expected))
        for seq, probability in expected.items():
            self.assertAlmostEqual(np.exp(d.ctc_score(lp, seq)), probability, places=12)
        self.assertEqual(beam[0], max(expected, key=expected.get))

    def test_repeated_token_requires_blank(self):
        self.assertEqual(d.collapse([1, 1, 0, 1]), (1, 1))
        self.assertEqual(d.ctc_score(np.log(np.full((2, 2), .5)), (1, 1)), d.NEG)
        self.assertAlmostEqual(np.exp(d.ctc_score(np.log(np.full((3, 2), .5)), (1, 1))), .125)

    def test_mask_and_blank_survive_frame_pruning(self):
        lp = d.log_probs(np.array([[0., 2., 10.], [10., 2., 0.], [0., 2., 10.]]))
        result = d.beam_search(lp, np.array([True, True, False]), width=8, topk=1)
        self.assertTrue(all(2 not in seq for seq in result))
        self.assertIn((), result)
        self.assertIn((1, 1), result)

    def test_log_probs_are_stable(self):
        result = d.log_probs(np.array([[10000., 9999.], [-10000., -9999.]]))
        np.testing.assert_allclose(np.exp(result).sum(1), 1)

    def test_neural_batch_keeps_sentence_owners_and_resets_context(self):
        class FakeModel:
            def predict(self, inputs):
                tokens = inputs["token"][:, 0]
                # Distinct token and recurrent contributions expose a shifted
                # target, incorrect batch owner, or state carried across sentences.
                h = inputs["h"] + tokens[None, :, None]
                lp = -(np.arange(8)[None, :] + h[0, :, :1])
                return {"logprobs": lp, "h_out": h, "c_out": h}

        lm = d.KhmerLM.__new__(d.KhmerLM)
        lm.model = FakeModel()
        lm.tokenize = lambda text: {"a": [[3, 4], [5]], "b": [[2]], "empty": []}[text]
        scores, unknown = lm.scores(["a", "b", "empty"])
        # a: -(3+1) -(4+1+3) -(5+1); b: -(2+1).
        self.assertEqual(scores, [-18., -3., 0.])
        self.assertEqual(unknown, [0, 1, 0])


if __name__ == "__main__":
    unittest.main()
