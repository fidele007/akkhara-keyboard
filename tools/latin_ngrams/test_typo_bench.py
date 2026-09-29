import random
import unittest

import typo_bench as tb


class TypoTests(unittest.TestCase):

    def test_unaccent_keeps_the_letters(self):
        self.assertEqual(tb.unaccent("déjà ça"), "deja ca")

    def test_slips_stay_one_keystroke_from_the_word(self):
        rng = random.Random(3)
        for _ in range(200):
            typo = tb.slip("because", rng)
            self.assertLessEqual(tb.ev.typo_distance(typo, "because"), 1, typo)

    def test_accents_and_apostrophes_go_missing(self):
        rng = random.Random(0)
        typos = {tb.make_typo("don't", rng) for _ in range(50)}
        self.assertIn("dont", typos)
        typos = {tb.make_typo("était", rng) for _ in range(50)}
        self.assertIn("etait", typos)


if __name__ == "__main__":
    unittest.main()
