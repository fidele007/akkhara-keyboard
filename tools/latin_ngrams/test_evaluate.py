import os
import sqlite3
import tempfile
import unittest

import evaluate as ev


def make_db(tmp, rows):
    path = os.path.join(tmp, "test.sqlite")
    db = sqlite3.connect(path)
    db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
    db.executemany("INSERT INTO ngram VALUES (?, ?, ?, 1, ?)", rows)
    db.commit()
    db.close()
    return path


class EvaluateTests(unittest.TestCase):

    def test_distance_is_keyboard_aware(self):
        self.assertEqual(ev.distance("yui", "yui"), 0)
        self.assertEqual(ev.distance("tp", "to"), 1)    # p and o are neighbours
        self.assertEqual(ev.distance("tq", "to"), 2)    # q and o are not
        self.assertEqual(ev.distance("dont", "don't"), 1)
        self.assertEqual(ev.distance("thsi", "this"), 2)  # a swap is two edits here…

    def test_swaps_are_offered_as_one_edit(self):
        self.assertIn("this", ev.adjacent_swaps("thsi"))  # …and one edit here
        self.assertNotIn("thsi", ev.adjacent_swaps("thsi"))

    def test_context_decides_between_corrections(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = make_db(tmp, [
                ("<s>", 100000, 1, ""), ("<s> <s>", 100, 2, ""),
                ("yo", 50000, 1, ""), ("you", 2000, 1, ""), ("do", 50, 1, ""),
                ("<s> do", 40, 2, ""), ("<s> do you", 30, 3, ""),
            ])
            model = ev.Model(path)
            # "yoi" is one typo from both "you" (i → u) and "yo" (a dropped i).
            self.assertEqual(ev.top_correction(model, "<s>", "do", "yoi"), "you")
            # Without a known context the commoner "yo" wins.
            self.assertEqual(ev.top_correction(model, "x", "y", "yoi"), "yo")

    def test_an_unclear_winner_is_left_alone(self):
        with tempfile.TemporaryDirectory() as tmp:
            # "yoi" is one typo from both; "yo" (a letter short, so halved)
            # leads, but not by 3x.
            model = ev.Model(make_db(tmp, [("<s>", 100000, 1, ""), ("yo", 9000, 1, ""), ("you", 4000, 1, "")]))
            self.assertIsNone(ev.top_correction(model, "x", "y", "yoi", margin=3))
            # The keyboard's own margin corrects to the leader, however narrowly it leads.
            self.assertEqual(ev.top_correction(model, "x", "y", "yoi"), "yo")

    def test_an_accent_only_difference_beats_a_commoner_slip(self):
        with tempfile.TemporaryDirectory() as tmp:
            model = ev.Model(make_db(tmp, [("<s>", 1000, 1, ""), ("très", 10, 1, ""), ("tes", 400, 1, "")]))
            self.assertEqual(ev.top_correction(model, "<s>", "<s>", "tres"), "très")

    def test_next_words_take_trigrams_then_bigrams(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = make_db(tmp, [
                ("thank you", 50, 2, ""), ("thank god", 60, 2, ""), ("thank goodness", 5, 2, ""),
                ("<s> thank you", 40, 3, ""), ("<s> thank u", 1, 3, ""),
                ("thank you very", 9, 3, ""),  # longer continuations are ignored
            ])
            model = ev.Model(path)
            self.assertEqual(ev.top_next_words(model, "<s>", "thank"), ["you", "u", "god"])
            self.assertEqual(ev.top_next_words(model, "x", "thank"), ["god", "you", "goodness"])

    def test_scores_count_passes_and_report_failures(self):
        with tempfile.TemporaryDirectory() as tmp:
            model = ev.Model(make_db(tmp, [("<s>", 1000, 1, ""), ("you", 200, 1, ""), ("thank you", 5, 2, "")]))
            passed, failures = ev.evaluate_typos(model, [("x", "y", "yuo", "you"), ("x", "y", "zzzz", "the")])
            self.assertEqual((passed, failures), (1, [(("x", "y", "zzzz", "the"), None)]))
            passed, failures = ev.evaluate_next_words(model, [("<s>", "thank", "you|u"), ("how", "are", "you")])
            self.assertEqual((passed, failures), (1, [(("how", "are", "you"), [])]))

    def test_the_shipped_case_files_parse(self):
        for lang in ev.LANGS:
            self.check_case_files(*ev.case_files(lang))

    def check_case_files(self, typo_path, next_path):
        typos = ev.load_cases(typo_path)
        nexts = ev.load_cases(next_path)
        self.assertGreaterEqual(len(typos), 30)
        self.assertTrue(all(len(c) == 4 for c in typos))
        self.assertGreaterEqual(len(nexts), 20)
        self.assertTrue(all(len(c) == 3 for c in nexts))


if __name__ == "__main__":
    unittest.main()
