#!/usr/bin/env python3
"""Builds Yomu/Resources/jmdict.sqlite from JMdict_e.gz.

    curl --proto =https -fLO https://www.edrdg.org/pub/Nihongo/JMdict_e.gz
    python3 -I scripts/build_dictionary.py JMdict_e.gz Yomu/Resources/jmdict.sqlite
"""
import gzip, json, os, re, sqlite3, sys
import xml.etree.ElementTree as ET

LABELS = {
    "n": "noun", "pn": "pronoun", "vs": "suru verb", "vs-i": "suru verb", "vs-s": "suru verb",
    "v1": "ichidan verb", "v1-s": "ichidan verb", "vk": "kuru verb", "vz": "ichidan verb",
    "vt": "transitive", "vi": "intransitive", "adj-i": "i-adjective", "adj-ix": "i-adjective",
    "adj-na": "na-adjective", "adj-no": "no-adjective", "adj-pn": "pre-noun adjective",
    "adj-t": "taru adjective", "adj-f": "prenominal", "adv": "adverb", "adv-to": "adverb (と)",
    "prt": "particle", "conj": "conjunction", "int": "interjection", "exp": "expression",
    "aux": "auxiliary", "aux-v": "auxiliary verb", "aux-adj": "auxiliary adjective", "cop": "copula",
    "ctr": "counter", "num": "numeric", "pref": "prefix", "suf": "suffix",
    "n-pref": "noun prefix", "n-suf": "noun suffix", "unc": "unclassified",
}

def label(code):
    if code in LABELS: return LABELS[code]
    if code.startswith("v5"): return "godan verb"
    if code.startswith(("v2", "v4", "vn", "vr", "vs")): return "archaic verb"
    return code

def score(pris):
    s = 100 if any(p in ("news1", "ichi1", "spec1", "spec2", "gai1") for p in pris) else 0
    nf = [int(p[2:]) for p in pris if p.startswith("nf")]
    return s + (50 - min(nf) if nf else 0)

def main(src, dst):
    raw = gzip.open(src, "rt", encoding="utf-8").read()
    body = raw[raw.index("<JMdict>"):]
    # Keep entity codes ("&v5k;" -> "v5k") rather than their long DTD expansions.
    body = re.sub(r"&(?!(?:amp|lt|gt|quot|apos);)([\w-]+);", r"\1", body)
    if os.path.exists(dst): os.remove(dst)
    db = sqlite3.connect(dst)
    db.executescript("""
      CREATE TABLE entries(id INTEGER PRIMARY KEY, senses TEXT NOT NULL, usually_kana INTEGER NOT NULL);
      CREATE TABLE forms(text TEXT, reading TEXT, entry INTEGER, score INTEGER, is_kanji INTEGER,
                         PRIMARY KEY(text, entry, reading)) WITHOUT ROWID;
    """)
    count = 0
    for e in ET.fromstring(body):
        eid = int(e.findtext("ent_seq"))
        senses, pos, uk = [], [], False
        for i, s in enumerate(e.findall("sense")):
            pos = [p.text for p in s.findall("pos")] or pos   # POS carries over between senses
            uk = uk or (i == 0 and any(m.text == "uk" for m in s.findall("misc")))
            gloss = [g.text for g in s.findall("gloss") if g.text]
            if gloss:
                senses.append({"pos": list(dict.fromkeys(map(label, pos))), "gloss": gloss})
        if not senses: continue
        db.execute("INSERT INTO entries VALUES(?,?,?)",
                   (eid, json.dumps(senses, ensure_ascii=False, separators=(",", ":")), uk))
        kanji = [(k.findtext("keb"), score([p.text for p in k.findall("ke_pri")])) for k in e.findall("k_ele")]
        rows = []
        for order, r in enumerate(e.findall("r_ele")):
            reb = r.findtext("reb")
            rs = score([p.text for p in r.findall("re_pri")])
            restr = {x.text for x in r.findall("re_restr")}
            rows.append((reb, reb, eid, rs - order, 0))
            if r.find("re_nokanji") is None:
                rows += [(k, reb, eid, ks + rs - order, 1) for k, ks in kanji if not restr or k in restr]
        db.executemany("INSERT OR IGNORE INTO forms VALUES(?,?,?,?,?)", rows)
        count += 1
    db.commit(); db.execute("VACUUM"); db.close()
    print(f"{count} entries, {os.path.getsize(dst) / 1e6:.1f} MB")

if __name__ == "__main__":
    main(*sys.argv[1:])
