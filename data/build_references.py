"""Build selected English references. Run from repo root with the verified input directory."""
import csv
import hashlib
import json
import re
import sys
import zipfile
from collections import defaultdict
from pathlib import Path

source = Path(sys.argv[1])
assets = Path("iOS/Resources")
expected = {
    "deriv": "5920edacc1888b14464fc5cd96beea0a721221d56d1dc0e49de22f4c7c537c50",
    "ecdict": "d1ecbdf9ee2b920afb6f430ca6b6bb9f559588cf0dff86e04bd255f9390843cc",
    "wn.zip": "cbda5ea6eef7f36a97a43d4a75f85e07fccbb4f23657d27b4ccbc93e2646ab59",
}
for name, digest in expected.items():
    if hashlib.sha256((source / name).read_bytes()).hexdigest() != digest:
        raise ValueError(name)
lex = json.loads((assets / "StudyLexicon.json").read_bytes())
terms = set(lex)
for entry in lex.values():
    terms.update(entry.get("s", []))
    terms.update(entry.get("f", {}).values())
terms = {w for w in terms if re.fullmatch("[a-z'-]+", w)}
links = defaultdict(set)
for row in (source / "deriv").read_text(encoding="utf8").splitlines():
    base, word, _, _, affix, kind = row.split("\t")
    if not (base.isalpha() and len(base) >= 3 and base.islower() and affix.isalpha()):
        continue
    if kind == "prefix" and word == affix + base:
        links[word].add((affix, base, ""))
    elif kind == "suffix" and word == base + affix:
        links[word].add(("", base, affix))
roots = {}
for word in sorted(terms):
    if len(links[word]) != 1:
        continue
    pre, base, post = next(iter(links[word]))
    if len(links[base]) == 1:
        p, b, s = next(iter(links[base]))
        if (p and not pre) or (s and not post):
            pre, base, post = pre + p, b, s + post
    assert pre + base + post == word
    roots[word] = [pre, base, post]

notes = defaultdict(dict)
with (source / "ecdict").open(encoding="utf8") as handle:
    for row in csv.DictReader(handle):
        word = row["word"]
        if word not in terms:
            continue
        tr = row["translation"].replace("\\n", "\n").strip()
        if re.search("[一-龥]", tr):
            notes[word]["zh"] = tr[:600]
with zipfile.ZipFile(source / "wn.zip") as archive:
    for part in ("noun", "verb", "adj", "adv"):
        for line in archive.read("wordnet/data." + part).decode().splitlines():
            if not line[0].isdigit():
                continue
            header, gloss = line.split("|", 1)
            fields = header.split()
            words = [w.partition("(")[0] for w in fields[4:4 + 2 * int(fields[3], 16):2] if w in terms]
            if not words:
                continue
            examples = re.findall(r'"([^"]+)"', gloss)
            for word in words:
                for example in examples:
                    if 12 <= len(example) <= 160 and re.search(r"\b" + re.escape(word) + r"\b", example, re.I):
                        notes[word].setdefault("use", example)
                        notes[word].setdefault("pos", part)
                        break
for name, data in [("WordSources", notes), ("MorphyNet", roots)]:
    (assets / (name + ".json")).write_bytes((json.dumps(data, sort_keys=True, ensure_ascii=False,
                                                      separators=(",", ":")) + "\n").encode())
    print(name, len(data))
print("zh", sum("zh" in r for r in notes.values()), "examples", sum("use" in r for r in notes.values()))
