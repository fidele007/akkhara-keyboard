"""python3 tools/khmer_ngrams/test_build.py"""
from build import NUM, OTH, START, UNK, Segmenter, count, sentences, strip_wikitext

seg = Segmenter({"ខ្ញុំ": 100, "ទៅ": 90, "ផ្សារ": 50, "ផ្ស": 1, "សារ": 40})

# The segmenter prefers whole words and marks what no word covers.
assert seg.segments("ខ្ញុំទៅផ្សារ") == [("ខ្ញុំ", False), ("ទៅ", False), ("ផ្សារ", False)]
assert seg.segments("ខ្ញុំកទៅ") == [("ខ្ញុំ", False), ("ក", True), ("ទៅ", False)]

# Sentences end at ។ and newlines; spaces, punctuation and ZWSP cut words;
# numbers and Latin words become context tokens; េា is normalized to ោ.
got = list(sentences("ខ្ញុំ​ទៅ ផ្សារ ១០ Facebook។ ទេា\nខ្ញុំ", seg))
assert got == [["ខ្ញុំ", "ទៅ", "ផ្សារ", NUM, OTH], [UNK], ["ខ្ញុំ"]], got

words, bigrams, trigrams, total, n = count([["ខ្ញុំ", "ទៅ", OTH, "ផ្សារ"], ["ទៅ", UNK, "ផ្សារ"]])
assert total == 5 and n == 2 and words["ទៅ"] == 2
assert bigrams[f"{START} ខ្ញុំ"] == 1 and bigrams[f"{OTH} ផ្សារ"] == 1
assert f"ទៅ {OTH}" not in bigrams              # never predicted
assert f"{UNK} ផ្សារ" not in bigrams and trigrams[f"{START} {START} ទៅ"] == 1
assert not any("None" in k for k in list(bigrams) + list(trigrams))

# A known misspelling counts as its standard form; ស្រ្ត is stored ស្ត្រ.
assert list(sentences("ធ្វើអោយ ស្រ្តី", Segmenter({"ធ្វើ": 9, "អោយ": 5, "ឱ្យ": 5, "ស្ត្រី": 5}))) == [["ធ្វើ", "ឱ្យ", "ស្ត្រី"]]

assert strip_wikitext("{{a|{{b}}}}[[ទំព័រ|ផ្សារ]] '''ទៅ'''<ref>x</ref>") == "ផ្សារ ទៅ"
print("ok")
