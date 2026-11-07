import os
import sqlite3
import tempfile
import unittest
from collections import Counter

import build
from text_tokens import sentences

CORPUS = [
    "I don't know. Do you want me to go?",
    "Do you want tea? I do.",
    "We watched TV in London. Then I went home at 5.",
]

NUMBERS = "zero one two three four five six seven eight nine".split()


def corpus():
    return (tokens for line in CORPUS for tokens in sentences(line))


class BuildTests(unittest.TestCase):

    def rows(self, max_rows=100):
        words, forms, total, sentence_count = build.count_words(corpus())
        vocab = {w for w in words if w != "<num>"}
        bigrams, trigrams = build.count_ngrams(corpus(), vocab)
        rows = build.build_rows(build.select_vocab(words, max_rows), words, forms, total, sentence_count,
                                bigrams, trigrams, max_rows)
        return {(k, g): (c, o) for k, c, g, o in rows}, total

    def test_sentence_start_rows_hold_the_totals(self):
        rows, total = self.rows()
        scale = build.TARGET_TOTAL / total
        self.assertEqual(rows[("<s>", 1)][0], build.TARGET_TOTAL)
        self.assertEqual(rows[("<s> <s>", 2)][0], round(6 * scale))  # six sentences
        self.assertEqual(rows[("<s> <s> <s>", 3)][0], round(6 * scale))

    def test_counts_are_scaled_to_the_target_total(self):
        rows, total = self.rows()
        scale = build.TARGET_TOTAL / total
        self.assertEqual(rows[("you", 1)][0], round(2 * scale))
        self.assertEqual(rows[("do you", 2)][0], round(2 * scale))
        self.assertEqual(rows[("<s> do you", 3)][0], round(2 * scale))
        self.assertEqual(rows[("<s> <s> do", 3)][0], round(2 * scale))

    def test_keywords_are_lowercase_with_the_usual_form_in_other(self):
        rows, _ = self.rows()
        self.assertEqual(rows[("i", 1)][1], "I")
        self.assertEqual(rows[("tv", 1)][1], "TV")
        self.assertEqual(rows[("london", 1)][1], "London")
        self.assertEqual(rows[("want", 1)][1], "")
        # Only ever seen first in a sentence: no evidence it's capitalised.
        self.assertEqual(rows[("then", 1)][1], "")

    def test_numbers_are_context_but_never_predicted(self):
        rows, _ = self.rows()
        self.assertNotIn(("<num>", 1), rows)
        self.assertNotIn(("at <num>", 2), rows)

    def test_ngrams_outside_the_vocabulary_are_skipped(self):
        words, forms, total, sentence_count = build.count_words(corpus())
        bigrams, trigrams = build.count_ngrams(corpus(), {"do", "you", "want"})
        self.assertEqual(set(bigrams), {"<s> do", "do you", "you want"})
        self.assertEqual(set(trigrams), {"<s> <s> do", "<s> do you", "do you want"})

    def test_max_rows_keeps_the_most_frequent(self):
        rows, _ = self.rows(max_rows=2)
        unigrams = {k for k, g in rows if g == 1 and k != "<s>"}
        self.assertEqual(unigrams, {"i", "do"})  # 3× each; every other word ≤ 2×

    def test_words_past_the_checked_head_need_the_spell_checker(self):
        words = Counter({"the": 9, "and": 8, "thr": 7, "thisis": 6, "lantern": 5, "kettle": 4, "<num>": 99})
        accepts = lambda ws: {w: w not in ("thr", "thisis") for w in ws}
        self.assertEqual(build.select_vocab(words, 4, checked_beyond=2, accepts=accepts),
                         ["the", "and", "lantern", "kettle"])
        self.assertEqual(build.select_vocab(words, 3), ["the", "and", "thr"], "unchecked: the commonest")

    def test_prune_halves_the_tables_dropping_the_rarest(self):
        # Entries seen twice fill the cap: dropping only singletons would leave
        # it full and re-scan all of it after every sentence.
        bigrams = Counter({f"b{i}": 2 for i in range(30)} | {"do you": 9})
        trigrams = Counter({f"t{i}": 1 for i in range(30)} | {"<s> do you": 7})
        build.prune([bigrams, trigrams], max_entries=40)
        self.assertLessEqual(len(bigrams) + len(trigrams), 20)
        self.assertEqual(bigrams["do you"], 9)
        self.assertEqual(trigrams["<s> do you"], 7)

    def test_memory_bound_keeps_the_frequent_and_stays_under_the_cap(self):
        sents = [["do", "you", "want"]] * 50 + [[f"a{i}", f"b{i}"] for i in range(200)]
        vocab = {w for s in sents for w in s}
        bigrams, trigrams = build.count_ngrams(iter(sents), vocab, max_entries=40)
        self.assertLessEqual(len(bigrams) + len(trigrams), 40)
        self.assertEqual(bigrams["do you"], 50)
        self.assertEqual(trigrams["<s> do you"], 50)

    def test_every_nth_line_samples_the_whole_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = os.path.join(tmp, "corpus.txt")
            with open(text, "w") as f:
                f.write("\n".join(f"{w} here" for w in NUMBERS))
            got = [s[0] for s in build.corpus_sentences([text], sample_every=3)]
            self.assertEqual(got, ["zero", "three", "six", "nine"])
            got = [s[0] for s in build.corpus_sentences([text], max_sentences=2, sample_every=3)]
            self.assertEqual(got, ["zero", "three"])

    def test_write_replaces_english_and_keeps_khmer(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.executemany("INSERT INTO ngram VALUES (?, ?, ?, ?, ?)",
                           [("ខ្ញុំ", 5, 1, 0, ""), ("old", 9, 1, 1, "")])
            db.commit()
            db.close()
            build.write_language(path, [("new", 3, 1, "New")])
            db = sqlite3.connect(path)
            self.assertEqual(sorted(db.execute("SELECT keyword, count, gram, lang, other FROM ngram")),
                             [("new", 3, 1, 1, "New"), ("ខ្ញុំ", 5, 1, 0, "")])
            db.close()

    def test_rare_accent_variants_are_dropped(self):
        words = Counter({"était": 1000, "ètait": 5, "etait": 19, "la": 800, "là": 100, "des": 1000, "dès": 25})
        build.drop_rare_accent_variants(words)
        self.assertEqual(set(words), {"était", "la", "là", "des", "dès"})

    def test_corpus_junk_is_dropped(self):
        words = Counter({"you": 194340, "yοu": 25, "l": 842, "a": 116355, "i": 158470,
                         "l'm": 148, "i'm": 34355, "cat": 90, "<num>": 500})
        build.drop_junk(words, "en")
        self.assertEqual(set(words), {"you", "a", "i", "i'm", "cat", "<num>"})

    def test_junk_is_judged_per_language(self):
        # The I/l confusion runs the other way in French, where l' is a word
        # and i' is the scan of one; y and à are French one-letter words.
        self.assertTrue(build.is_junk("i'ai", "fr"))
        self.assertFalse(build.is_junk("l'ai", "fr"))
        self.assertTrue(build.is_junk("l'm", "en"))
        self.assertFalse(build.is_junk("i'm", "en"))
        self.assertFalse(build.is_junk("y", "fr"))
        self.assertTrue(build.is_junk("y", "en"))
        self.assertFalse(build.is_junk("h", "fr"))   # 20 h 30, km/h
        self.assertTrue(build.is_junk("h", "en"))
        self.assertTrue(build.is_junk("ãªtre", "fr"))
        self.assertFalse(build.is_junk("être", "fr"))

    def test_write_french_keeps_english(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.executemany("INSERT INTO ngram VALUES (?, ?, ?, ?, ?)", [("old", 9, 1, 1, ""), ("vieux", 4, 1, 2, "")])
            db.commit()
            db.close()
            build.write_language(path, [("neuf", 3, 1, "")], build.LANGS["fr"])
            db = sqlite3.connect(path)
            self.assertEqual(sorted(db.execute("SELECT keyword, lang FROM ngram")), [("neuf", 2), ("old", 1)])
            db.close()

    def test_main_builds_from_a_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = os.path.join(tmp, "corpus.txt")
            with open(text, "w") as f:
                f.write("\n".join(CORPUS))
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.close()
            build.main(["--db", path, text])
            db = sqlite3.connect(path)
            self.assertEqual(db.execute("SELECT count FROM ngram WHERE keyword = '<s>'").fetchone(),
                             (build.TARGET_TOTAL,))
            db.close()

    def test_never_predict_keeps_the_word_but_drops_ngrams_that_predict_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = os.path.join(tmp, "corpus.txt")
            with open(text, "w") as f:
                f.write("\n".join(CORPUS + ["Tea is good."]))
            excluded = os.path.join(tmp, "exclude.txt")
            with open(excluded, "w") as f:
                f.write("Tea\n\nlong phrase\n")
            path = os.path.join(tmp, "test.sqlite")
            db = sqlite3.connect(path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.close()
            build.main(["--db", path, "--never-predict", excluded, text])
            db = sqlite3.connect(path)
            # Still a word: typing it isn't "corrected", and its typos are fixed.
            self.assertEqual(db.execute("SELECT COUNT(*) FROM ngram WHERE keyword = 'tea'").fetchone(), (1,))
            # Never offered after other words ("want tea", "you want tea")…
            self.assertEqual(db.execute("SELECT COUNT(*) FROM ngram WHERE keyword LIKE '% tea'").fetchone(), (0,))
            # …but still usable as context for the words after it.
            self.assertEqual(db.execute("SELECT COUNT(*) FROM ngram WHERE keyword = 'tea is'").fetchone(), (1,))
            db.close()

if __name__ == "__main__":
    unittest.main()


class MergeBrandsTests(unittest.TestCase):

    def test_adds_raises_and_cases(self):
        import merge_brands
        with tempfile.TemporaryDirectory() as d:
            db_path, tsv = os.path.join(d, "t.sqlite"), os.path.join(d, "b.tsv")
            db = sqlite3.connect(db_path)
            db.execute("CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT)")
            db.execute("INSERT INTO ngram VALUES ('oppo', 6, 1, 1, '')")
            db.commit(); db.close()
            open(tsv, "w").write("# c\nOppo\t20\nShopee\t40\n")
            self.assertEqual(merge_brands.merge(db_path, tsv), (1, 1))
            rows = dict((k, (c, o)) for k, c, o in sqlite3.connect(db_path).execute(
                "SELECT keyword, count, other FROM ngram"))
            self.assertEqual(rows, {"oppo": (20, "Oppo"), "shopee": (40, "Shopee")})
