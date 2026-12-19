"""Rebuild frequency-only paper metadata and UK IPA from local, verified inputs."""
import ast, hashlib, json, re, sys
from collections import Counter
from pathlib import Path

root = Path(__file__).resolve().parents[1]
src = Path(sys.argv[1])
out = root / "iOS/Resources"
tree = json.loads((src / "tree.json").read_bytes())
assert tree["sha"] == "3e3887de4ebc797c0ed812f304b4f8fb04b191ac"
blobs = {x["path"]: x["sha"] for x in tree["tree"]}
codes = ast.literal_eval((root / "data/build_study_lexicon.py").read_text("utf8").split("papers = ")[1].split("counts =")[0].strip())
lex = json.loads((out / "StudyLexicon.json").read_bytes())
histories = {}
for level, ids in codes.items():
    total = Counter()
    for code in ids.split():
        b = (src / f"cet{level}-{code}.json").read_bytes()
        assert hashlib.sha1(("blob %d\0" % len(b)).encode()+b).hexdigest() == blobs[f"content/cet{level}/papers/{code}.json"]
        doc = json.loads(b)
        assert doc["examId"] == f"cet{level}" and doc["id"] == code
        table = Counter()
        for key in ("matching", "reading-1", "reading-2"):
            raw = re.split(r"\s(?:46|51)\.\s", doc["passages"][key]["raw"])[0]
            raw = re.sub(r"\b(?:P\d+|[A-Z]\))\s*", " ", raw)
            table.update(re.findall(r"[a-z]+(?:['’][a-z]+)?", raw.lower()))
        total.update(table)
        histories[f"{level}-{code}"] = table
    assert all(entry.get("c", [0, 0])[level == 6] == total[key] for key, entry in lex.items())
ipa = (src / "uk.txt").read_bytes()
assert hashlib.sha256(ipa).hexdigest() == "221394caef0cf723b4f2df81a98ac33191293257b88aed5b1fb89466d3a0dc77"
uk = {}
for line in ipa.decode().splitlines():
    parts = line.split("\t")
    if len(parts) == 2 and parts[0] in lex:
        uk.setdefault(parts[0], parts[1].split(",")[0].strip())
assert len(histories) == 26 and len(uk) > 9000
for name, obj in [("PaperCounts", histories), ("BritishIPA", uk)]:
    (out / (name+".json")).write_text(json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",",":"))+"\n", encoding="utf8", newline="\n")
    print(name, len(obj))
