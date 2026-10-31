import unittest
from collections import defaultdict
from types import SimpleNamespace

from comparison import dictionary_ranker as baseline
from comparison import phonetic_ranker as experiment


def dictionary(entries, literal=()):
    romans = defaultdict(set)
    for roman, word in entries:
        romans[roman].add(word)
    return SimpleNamespace(roman_to_words=romans, literal_only=set(literal), suggest_only=set(),
                           generated=defaultdict(dict), romans=sorted(romans),
                           unigram={w: i + 1 for i, (_, w) in enumerate(entries)},
                           lm=lambda word, p1, p2: 1.0)


class PhoneticRankerTests(unittest.TestCase):
    def test_dropped_vowel_reaches_a_word_outside_the_fuzzy_results(self):
        d = dictionary([("knhom", "ខ្ញុំ")])
        self.assertEqual(baseline.rank(d, "khnm", "<s>", "<s>", []), [])
        ranked = experiment.rank(d, "khnm", "<s>", "<s>", [])
        self.assertEqual(ranked[0][0], "ខ្ញុំ")
        self.assertFalse(experiment.safe_auto_commit(ranked))

    def test_known_spelling_keeps_its_original_ranking_and_auto_commit(self):
        d = dictionary([("khnm", "known"), ("knhom", "phonetic")])
        args = (d, "khnm", "<s>", "<s>", [("khnm", 0), ("knhom", 1)])
        self.assertEqual(experiment.rank(*args), baseline.rank(*args))
        self.assertTrue(experiment.safe_auto_commit(experiment.rank(*args)))

    def test_literal_aliases_and_short_queries_do_not_create_phonetic_guesses(self):
        d = dictionary([("knhom", "ខ្ញុំ")], literal=[("knhom", "ខ្ញុំ")])
        self.assertEqual(experiment.Index(d).candidates("khnm"), {})
        normal = experiment.Index(dictionary([("knhom", "ខ្ញុំ")]))
        self.assertEqual(normal.candidates("kn"), {})
        self.assertEqual(normal.candidates("123"), {})

    def test_expensive_consonant_changes_do_not_pass_as_vowel_omissions(self):
        self.assertLess(experiment.distance("knhm", "knhom"), experiment.MAX_DISTANCE)
        self.assertGreater(experiment.distance("zzzz", "knhom"), experiment.MAX_DISTANCE)

    def test_retrieval_is_bounded_and_keeps_frequent_candidates(self):
        d = dictionary([("knam", f"word-{i}") for i in range(100)])
        index = experiment.Index(d)
        candidates = index.candidates("knm")
        self.assertEqual(len(candidates), experiment.BUCKET_LIMIT)
        self.assertIn("word-99", candidates)
        self.assertNotIn("word-0", candidates)


if __name__ == "__main__":
    unittest.main()
