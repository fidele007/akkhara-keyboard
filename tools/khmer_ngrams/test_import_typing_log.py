"""python3 tools/khmer_ngrams/test_import_typing_log.py"""
from import_typing_log import rows, roman_rows

def event(kind, typed, correction, **kw):
    return dict(kind=kind, time="t", language=kw.get("language", "km"), typed=typed, correction=correction,
                run="មានជិវិត", prevOne="<s>", prevTwo="<s>", asYouType=kw.get("asYouType", False))

got = rows([event("applied", "ជិវិត", "ជីវិត"),
            event("applied", "អខាស", "អាស", asYouType=True), event("undone", "អខាស", "អាស", asYouType=True),
            event("declined", "ថេដ", "ថេរ"), event("picked", "សុទ្ឋ", "សុទ្ធ"),
            event("applied", "teh", "the", language="latin")])
verdicts = {(r["typed"], r["kind"]): r["verdict"] for r in got}
assert verdicts == {("ថេដ", "log: declined"): "no", ("សុទ្ឋ", "log: picked"): "yes",
                    ("ជិវិត", "log: kept on space"): "yes", ("អខាស", "log: undone as you type"): "no"}, verdicts
roman = roman_rows([dict(event("picked", "somleng", "សំឡេង", language="roman"), rank=1, offered=["សម្លេង", "សំឡេង"]),
                    event("applied", "chea", "ជា", language="roman"), event("undone", "chea", "ជា", language="roman")])
assert [(r["typed"], r["verdict"], r["rank"]) for r in roman] == [("somleng", "yes", 1), ("chea", "no", "")], roman
print("ok")
