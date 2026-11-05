import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("calibrate", Path(__file__).with_name("calibrate-decoder.py"))
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)


def row(greedy="ab", alternative="ac", reference="ac", lm=20., acoustic=-1.):
    return {"file": "test.wav", "audio_sha256": "test", "reference": reference,
            "hypotheses": {"greedy": greedy},
            "nbest": [{"text": greedy, "ctc": 0., "lm": 0., "edits_from_greedy": 0},
                      {"text": alternative, "ctc": acoustic, "lm": lm,
                       "edits_from_greedy": c.d.check.edits(greedy, alternative)}]}


class GateTests(unittest.TestCase):
    policy = {"mode": "gated", "max_edits": 1, "min_gain_per_edit": 2.}

    def test_choice_never_needs_reference(self):
        r = row()
        del r["reference"]
        self.assertEqual(c.choose(r, self.policy), "ac")

    def test_low_margin_large_changes_and_audio_conflict_fall_back(self):
        for r in (row(lm=5.), row(alternative="cd"), row(lm=50., acoustic=-5.)):
            self.assertEqual(c.choose(r, self.policy), r["hypotheses"]["greedy"])

    def test_numbers_are_preserved(self):
        self.assertEqual(c.choose(row("a12", "a13", lm=50.), self.policy), "a12")
        self.assertEqual(c.choose(row("a១២", "a១៣", lm=50.), self.policy), "a១២")

    def test_no_eligible_calibration_rule_uses_greedy(self):
        # Every potential correction damages a previously correct phrase.
        policy, grid = c.select([row(reference="ab", lm=50.)])
        self.assertEqual(policy, {"mode": "greedy"})
        self.assertTrue(all(not g["eligible"] for g in grid))

    def test_calibration_chooses_gate_that_preserves_correct_phrase(self):
        # At gain 4.5 accept the real error; reject the correct phrase's gain 1.5.
        policy, _ = c.select([row(), row(reference="ab", lm=10.)])
        result = c.evaluate([row(), row(reference="ab", lm=10.)], policy)
        self.assertEqual(result["summary"]["strict"]["edits"], 0)
        self.assertEqual(policy["min_gain_per_edit"], 4.)
        self.assertEqual(policy["max_edits"], 1)


if __name__ == "__main__":
    unittest.main()
