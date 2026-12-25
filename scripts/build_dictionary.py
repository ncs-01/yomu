#!/usr/bin/env python3
"""Builds Yomu/Resources/jmdict.sqlite.

    curl --proto =https -fLO https://www.edrdg.org/pub/Nihongo/JMdict_e.gz
    curl --proto =https -fLO https://www.edrdg.org/kanjidic/kanjidic2.xml.gz
    curl --proto =https -fLO https://kaikki.org/dictionary/downloads/ja/ja-extract.jsonl.gz
    curl --proto =https -fLO https://github.com/bond-lab/wnja/releases/download/v2.1/wnja-2.1.tar.xz   # unpack it

    python3 -I scripts/build_dictionary.py jmdict JMdict_e.gz Yomu/Resources/jmdict.sqlite     # first: starts a new file
    python3 -I scripts/build_dictionary.py kanji kanjidic2.xml.gz Yomu/Resources/jmdict.sqlite
    python3 -I scripts/build_dictionary.py japanese ja-extract.jsonl.gz wnja-2.1.xml Yomu/Resources/jmdict.sqlite
"""
import collections, gzip, json, os, re, sqlite3, sys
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

def hiragana(s):
    return "".join(chr(ord(x) - 0x60) if "ァ" <= x <= "ヶ" else x for x in s)

KANA = re.compile(r"[ぁ-ゖー]+")
# Notes about the word instead of its meaning.
POINTER = re.compile(r"参照|漢字表記|表記|異体字|略称?。?$|に同じ|を見よ|→|用形|活用|の一つ。?$|姓|地名|[のに]同義|[A-Za-z]{4}")

# Starts in the middle of a sentence, because its opening was a note or a parent entry.
FRAGMENT = re.compile(r"(の|に|を|は|が|で|と|も|へ|や)[一-龥ァ-ヶ0-9０-９、]|のうち|によ|にお|を|であ|での|とし|とい|とは|への|等|など|また|および|あるいは|ならびに|より[一-龥]")

def concise(gloss):
    """The opening sentence or two, or None if there is no short one."""
    gloss = re.sub(r"[（(〔［\[][^（()）〔〕［］\[\]]*[)）〕］\]]", "", gloss).strip(" 　:：、")
    gloss = re.sub(r"^[0-9０-９①-⑨]+[.．、]?\s*", "", gloss)
    if len(gloss) < 4 or POINTER.search(gloss) or FRAGMENT.match(gloss) or re.search(r"[（()）〔〕【】]", gloss): return None
    sentences = [x for x in re.split(r"(?<=。)", gloss.replace("\n", "")) if x.strip()]
    out = sentences[0].strip()
    if not 4 <= len(out) <= 60: return None
    for x in sentences[1:]:
        if len(out) + len(x) > 45 or x.startswith(("また", "なお", "例")): break
        out += x.strip()
    return out if out.endswith("。") else out + "。"

def add_japanese(wiktionary, wordnet, dst):
    """One short Japanese definition per spelling and reading, where a source clearly has one."""
    db = sqlite3.connect(dst)
    readings = collections.defaultdict(list)    # spelling -> its readings, most common first
    spellings = collections.defaultdict(set)    # reading -> entries, to see which kana are ambiguous
    kanji_of = collections.defaultdict(set)
    entries_of = collections.defaultdict(set)
    for text, reading, entry in db.execute("SELECT text, reading, entry FROM forms WHERE is_kanji = 1 ORDER BY score DESC"):
        r = hiragana(reading)
        if r not in readings[text]: readings[text].append(r)
        spellings[r].add(entry); entries_of[text].add(entry); kanji_of[entry, r].add(text)
    result = {}

    kana_entries = collections.defaultdict(list)
    for line in gzip.open(wiktionary, "rt", encoding="utf-8"):
        if '"lang_code": "ja"' not in line: continue
        d = json.loads(line)
        if d.get("lang_code") != "ja" or d.get("pos") in ("character", "name", "romanization"): continue
        word, forms = d["word"], d.get("forms", [])
        glosses = [s["glosses"][-1] for s in d["senses"] if s.get("glosses") and not s.get("form_of")]
        if not glosses: continue
        if word not in readings:
            named = {re.sub(r"[（）()]", "", f["form"]) for f in forms if {"canonical", "kanji"} & set(f.get("tags", []))}
            if KANA.fullmatch(hiragana(word)): kana_entries[hiragana(word)].append((named, glosses))
            continue
        given = [hiragana(f["form"]) for f in forms if "transliteration" in f.get("tags", [])]
        known = [r for r in readings[word] if r in given] or readings[word]
        for gloss in glosses:
            # Words with several readings mark each sense: （かど）ものの尖ったところ。
            mark = re.match(r"[（(]([^）)]*)[）)]", gloss)
            marked = [hiragana(x) for x in re.split(r"[・、,／/]\s*", mark[1])] if mark else []
            for reading in [r for r in marked if r in readings[word]] or ([] if any(map(KANA.fullmatch, marked)) else known[:1]):
                # The first sense only, even if unusable: a later one would pass for the main meaning.
                result.setdefault((word, reading), concise(gloss))
    result = {k: v for k, v in result.items() if v}
    # Native verbs and adjectives are filed under their kana.
    for reading, entries in kana_entries.items():
        for named, glosses in entries:
            texts = {t for t in named if reading in readings.get(t, [])}
            if len(named) != 1:
                # Several spellings or none named: only safe if the kana can mean just one word.
                if len(entries) != 1 or len(spellings[reading]) != 1: continue
                texts = {t for e in spellings[reading] for t in kanji_of[e, reading]}
            short = next(filter(None, map(concise, glosses[:1])), None)
            if short:
                for t in texts: result.setdefault((t, reading), short)
    from_wiktionary = len(result)

    synsets, words = {}, []
    for _, e in ET.iterparse(wordnet):
        if e.tag == "Synset":
            synsets[e.get("id")] = [x.text for x in e.findall("Definition") if x.text]
            e.clear()
        elif e.tag == "LexicalEntry":
            kana = [hiragana(f.get("writtenForm")) for f in e.findall("Form") if f.get("script") == "hira"]
            senses = [(int(s.findtext("Count") or 0), s.get("synset")) for s in e.findall("Sense")]
            words.append((e.find("Lemma").get("writtenForm"), kana, senses))
            e.clear()
    for text, kana, senses in words:
        # WordNet can't be trusted to say which of several words a spelling is: 生物 せいぶつ, なまもの.
        if len(entries_of[text]) != 1: continue
        # Senses are unordered, so without usage counts only a word with a single sense is safe.
        senses.sort(key=lambda s: -s[0])
        if len(senses) > 1 and senses[0][0] <= 2 * senses[1][0]: continue
        reading = next((r for r in readings[text] if r in kana), None)
        definitions = synsets.get(senses[0][1]) if senses else None
        short = concise(definitions[0]) if definitions else None
        if reading and short and re.search(r"[ぁ-ん]", short): result.setdefault((text, reading), short)

    # Other spellings of the same word share its definition: 乗りもの, 乗り物.
    shared = {}
    for (text, reading), gloss in result.items():
        same = [e for e in spellings[reading] if text in kanji_of[e, reading]]
        if len(same) == 1: shared.setdefault((same[0], reading), gloss)
    for (entry, reading), gloss in shared.items():
        for text in kanji_of[entry, reading]: result.setdefault((text, reading), gloss)

    db.execute("DROP TABLE IF EXISTS japanese")
    db.execute("CREATE TABLE japanese(text TEXT, reading TEXT, gloss TEXT NOT NULL, PRIMARY KEY(text, reading)) WITHOUT ROWID")
    db.executemany("INSERT INTO japanese VALUES(?,?,?)", [(t, r, g) for (t, r), g in result.items()])
    db.commit(); db.execute("VACUUM"); db.close()
    print(f"{from_wiktionary} definitions from Wiktionary, {len(result) - from_wiktionary} from WordNet or another spelling")

def add_kanji(src, dst):
    """School grade (1-6, 8 = junior high) and readings of the 2,136 kanji taught at school."""
    rows = []
    for c in ET.parse(gzip.open(src)).getroot().iter("character"):
        grade = int(c.findtext("misc/grade") or 99)
        if grade > 8: continue
        readings = [r.text.strip("-") for r in c.iter("reading") if r.get("r_type") in ("ja_on", "ja_kun")]
        readings = [hiragana(r) for r in readings]
        rows.append((c.findtext("literal"), grade, " ".join(dict.fromkeys(readings))))
    db = sqlite3.connect(dst)
    db.execute("DROP TABLE IF EXISTS kanji")
    db.execute("CREATE TABLE kanji(char TEXT PRIMARY KEY, grade INTEGER NOT NULL, readings TEXT NOT NULL) WITHOUT ROWID")
    db.executemany("INSERT INTO kanji VALUES(?,?,?)", rows)
    db.commit(); db.close()
    print(f"{len(rows)} graded kanji")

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
    step, *paths = sys.argv[1:]
    {"jmdict": main, "kanji": add_kanji, "japanese": add_japanese}[step](*paths)
