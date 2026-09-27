import unittest

from text_tokens import sentences


class TokenizeTests(unittest.TestCase):

    def test_keeps_apostrophes_and_hyphens_inside_words(self):
        self.assertEqual(list(sentences("I don't want a long-term plan")),
                         [["I", "don't", "want", "a", "long-term", "plan"]])

    def test_folds_curly_apostrophes(self):
        self.assertEqual(list(sentences("It’s fine")), [["It's", "fine"]])

    def test_numbers_become_one_token_with_their_suffix(self):
        # The old corpus split "5th" into "5" + "th", and "th" then beat "the".
        self.assertEqual(list(sentences("On the 5th, 1,000 people paid 3.5")),
                         [["On", "the", "<num>", "<num>", "people", "paid", "<num>"]])

    def test_splits_sentences_on_terminal_punctuation(self):
        self.assertEqual(list(sentences("Hello there. How are you? Fine!")),
                         [["Hello", "there"], ["How", "are", "you"], ["Fine"]])

    def test_drops_markup_dashes_and_quotes(self):
        self.assertEqual(list(sentences('- <i>"Hey," she said.</i> {\\an8}')),
                         [["Hey", "she", "said"]])

    def test_leading_and_trailing_apostrophes_are_not_part_of_words(self):
        self.assertEqual(list(sentences("'Cause we're rockin'")),
                         [["Cause", "we're", "rockin"]])

    def test_sentences_that_lost_their_apostrophes_are_skipped(self):
        # ~2% of OpenSubtitles lines read "don t" / "he s"; kept, they make
        # "t" and "s" words and "don" → "t" a prediction.
        self.assertEqual(list(sentences("I don t want any. Fine. He s here! I m sure. We ll see.")),
                         [["Fine"]])
        # Lines cut mid-word ("'t laugh") and lone initials ("S. Birman") too.
        self.assertEqual(list(sentences("'t laugh, Lucienne.")), [])
        self.assertEqual(list(sentences("S. Birman")), [["Birman"]])
        # A tail joined by its apostrophe, or inside a hyphenated word, is fine.
        self.assertEqual(list(sentences("I don't want a t-shirt")),
                         [["I", "don't", "want", "a", "t-shirt"]])

    def test_french_elisions_split_after_the_apostrophe(self):
        self.assertEqual(list(sentences("J'ai vu l'homme qu'il aime jusqu'à aujourd'hui.", "fr")),
                         [["J'", "ai", "vu", "l'", "homme", "qu'", "il", "aime", "jusqu'", "à", "aujourd'hui"]])
        self.assertEqual(list(sentences("C’est-à-dire d'accord", "fr")),
                         [["C'", "est-à-dire", "d'", "accord"]])

    def test_accents_are_composed(self):
        self.assertEqual(list(sentences("e\u0301te\u0301", "fr")), [["\u00e9t\u00e9"]])

    def test_english_keeps_elision_like_words_whole(self):
        self.assertEqual(list(sentences("d'you know", "en")), [["d'you", "know"]])

    def test_french_sentences_that_lost_their_apostrophes_are_skipped(self):
        self.assertEqual(list(sentences("Je vois l homme. C est bon. Oui.", "fr")), [["Oui"]])
        # English tails are fine in French: "a-t-il" is one word, "s" isn't a tail alone.
        self.assertEqual(list(sentences("Où va-t-il ?", "fr")), [["Où", "va-t-il"]])

    def test_blank_lines_yield_nothing(self):
        self.assertEqual(list(sentences("  ... ")), [])


if __name__ == "__main__":
    unittest.main()
