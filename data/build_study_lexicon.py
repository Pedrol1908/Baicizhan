"""Run from repo root: python data/build_study_lexicon.py DIRECTORY_WITH_INPUTS. See StudyLexicon.md."""
from collections import Counter, defaultdict
from pathlib import Path
import csv
import hashlib
import json
import re
import sys
import zipfile

src = Path(sys.argv[1])
out = Path("iOS/Resources")
manual = {r["word"]: r for r in csv.DictReader(open("data/study-expressions.tsv", encoding="utf8"), delimiter="\t")}
four = json.loads((src / "cet4.json").read_bytes())
six = defaultdict(Counter)
for row in csv.DictReader(open("data/CET6-observations.tsv", encoding="utf8"), delimiter="\t"):
    six[row["headword"]][row["contextual_gloss"].replace("|", "、")] += 1

papers = {
    4: "2016-06-1 2016-06-3 2017-12-2 2017-12-3 2018-06-1 2018-06-2",
    6: "2020-07-1 2021-06-1 2021-06-3 2021-12-2 2022-06-1 2022-06-2 2022-09-1 2023-03-1 2023-06-1 2023-06-2 2023-06-3 2023-12-2 2023-12-3 2024-06-3 2024-12-3 2025-06-3 2025-12-1 2025-12-3 2026-06-1 2026-06-3"
}
counts = {4: Counter(), 6: Counter()}
grams = Counter()
blobs = {r['path']: r['sha'] for r in json.loads((src / "tree.json").read_bytes())["tree"]}
for level, ids in papers.items():
    for code in ids.split():
        b = (src / f"cet{level}-{code}.json").read_bytes()
        assert hashlib.sha1(("blob %d\0" % len(b)).encode() + b).hexdigest() == blobs[f"content/cet{level}/papers/{code}.json"]
        doc = json.loads(b)
        assert doc["examId"] == f"cet{level}" and doc["id"] == code
        for segment in ("matching", "reading-1", "reading-2"):
            raw = doc["passages"][segment]["raw"]
            raw = re.split(r"\s(?:46|51)\.\s", raw)[0]
            raw = re.sub(r"\b(?:P\d+|[A-Z]\))\s*", " ", raw)
            assert len(raw) > 1000
            for line in re.split(r"[,.?!;:。]", raw.lower()):
                words = re.findall(r"[a-z]+(?:['’][a-z]+)?", line)
                counts[level].update(words)
                for size in (2, 3, 4):
                    grams.update(" ".join(words[i:i+size]) for i in range(len(words)-size+1))

def rank(r):
    return min(int(r[k] or 0) or 999999 for k in ("bnc","frq"))

entries = {}
phrases = defaultdict(list)
for row in csv.DictReader((src / "ecdict.csv").open(encoding="utf8")):
    w = row["word"]
    if re.fullmatch("[a-z]+", w) and (rank(row) <= 22000 or w in manual or w in four or w in six
            or set(row["tag"].split()) & {"cet4", "cet6", "zk", "gk", "ky", "ielts", "toefl"}):
        entries[w] = row
    elif " " in w and grams[w] and re.fullmatch("[a-z ]+", w):
        for key in w.split():
            if len(key) >= 3:
                phrases[key].append(w)
for w, x in four.items():
    for pair in x["phr"]:
        for key in pair["p"].lower().split():
            if len(key) >= 3:
                phrases[key].append(pair["p"]+" "+pair["zh"])

wn = zipfile.ZipFile(src / "wn.zip")
synsets, main, specific = {}, defaultdict(list), defaultdict(list)
for kind in ["verb","noun","adj","adv"]:
    for line in wn.read("wordnet/index."+kind).decode().splitlines():
        if not line or line.startswith(" "):
            continue
        x = line.split()
        if x[0] in entries:
            main[x[0]].append((x[1], x[-int(x[2])]))
    for line in wn.read("wordnet/data."+kind).decode().splitlines():
        if not line or line.startswith(" "):
            continue
        x = line.split("|")[0].split()
        k = (x[2].replace("s","a"), x[0])
        count = int(x[3],16)
        names = [v.split("(")[0] for v in x[4:4+count*2:2]]
        synsets[k] = names
        start = 4+count*2
        for i in range(start+1,start+1+4*int(x[start]),4):
            token,dst,pos,indices = x[i:i+4]
            if token in ("!", "+") and indices != "0000":
                word = names[int(indices[:2],16)-1]
                if word in entries:
                    specific[word].append((token,(pos,dst),int(indices[2:],16)-1))
        if kind == "verb":
            for name in names:
                parts = name.split("_")
                if len(parts)==2 and parts[1] in ("up","in","off","out","on","through","away","over","down","into","back","about","from","with","for","to","at","by","against"):
                    phrases[parts[0]].append(" ".join(parts))

ipa = {x.split("\t")[0]: x.split("\t")[1].split(",")[0] for x in (src/"ipa.txt").read_text(encoding="utf8").splitlines() if "\t" in x}
ipa.update({"affect":"/əˈfekt/","effect":"/ɪˈfekt/","notice":"/ˈnoʊtɪs/"})
def related(items,w):
    words = {x for x in items if x in entries and x!=w and rank(entries[x]) < 22001}
    return sorted(words,key=lambda x:(rank(entries[x]),x))[:4]

def components(w, family):
    for affix, gloss in (("ness","状态"),("less","缺少"),("ment","过程或结果"),("ful","充满"),("able","能够"),("ly","副词"),("tion","名词"),("ity","性质"),("er","人或物"),("ive","具有…性质"),("al","…的"),("ous","…的")):
        if not w.endswith(affix):
            continue
        stem = w[:-len(affix)]
        for base in family:
            if len(stem)>=3 and (base == stem or base == stem+"e" or (stem.endswith("i") and base==stem[:-1]+"y")):
                return [base+" 词基",affix+" "+gloss]
    return []

result = {}
for w in sorted(set(entries) | set(manual) | set(counts[4]) | set(counts[6]) | set(six) | set(four)):
    if not re.fullmatch("[a-z]+",w):
        continue
    row = entries.get(w,{})
    m = manual.get(w,{})
    forms = {k:v for k,v in (x.split(":",1) for x in row.get("exchange","").split("/") if ":" in x)
             if k in ["0","s","p","d","i","3","r","t"] and (v!=w or k in ("p","d","s"))}
    syn = related((n for k in main[w] for n in synsets.get(k,[])),w)
    ant, family = [], []
    for token,k,index in specific[w]:
        names = synsets.get(k,[])
        if not 0 <= index < len(names):
            continue
        other = names[index]
        if token=="!":
            ant.append(other)
        elif w[:3] == other[:3]:
            family.append(other)
    family = related(family,w)
    def choose(name, automatic):
        return m[name].split("|") if m.get(name) else automatic
    candidates = sorted(set(phrases[w]),key=lambda x:(-grams[x],0 if re.search("[一-龥]",x) else 1,len(x),x))
    unique = {}
    for x in candidates:
        key = re.split(r"[一-龥]",x)[0].strip().lower()
        if key and len(x) > len(unique.get(key,"")):
            unique[key] = x
    p = choose("phrases",list(unique.values())[:3])
    high = Counter({k:a[0] for k,a in four.get(w,{}).get("counts",{}).items() if a[0]})
    senses = [label+" · "+g+" ×"+str(n) for label, table in (("四级",high),("六级",six[w])) for g,n in table.most_common(2)]
    c = [counts[4][w],counts[6][w]]
    detail = dict(f=forms, s=choose("synonyms",syn), a=choose("antonyms",related(ant,w)),
                  d=choose("family",family), m=choose("components",components(w, family)),
                  p=p, c=c if sum(c) else [], g=senses, i=ipa.get(w))
    result[w]={k:v for k,v in detail.items() if v}
    if not result[w]:
        del result[w]
(out/"StudyLexicon.json").write_text(json.dumps(result,ensure_ascii=False,separators=(",",":"))+"\n",encoding="utf8",newline="\n")
notice = (src/"eclic.txt").read_text("utf8")+"\n\n"+wn.read("wordnet/LICENSE").decode()
(out/"StudyLexicon-LICENSE.txt").write_text("\n".join(x.rstrip() for x in notice.splitlines()).rstrip()+"\n",encoding="utf8",newline="\n")
print("entries",len(result),"stats",Counter(k for v in result.values() for k in v))
print("counts",[(n,len(c),sum(c.values())) for n,c in counts.items()])
for w in ("affect","notice","develop","unhappiness","run","analysis","practice","difference"):
    print(w,result.get(w))
