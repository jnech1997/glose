#!/usr/bin/env python3
"""Build Glose/Resources/dictionary.sqlite from two Wiktionary extracts (kaikki.org).

Usage: build_dictionary.py FR_JSONL EN_JSONL OUT_SQLITE
  FR_JSONL  French section of the French Wiktionary (definitions, quotations)
  EN_JSONL  French section of the English Wiktionary (English glosses)
Standard library only. See README.md for the download commands.
"""
import json
import multiprocessing
import os
import re
import sqlite3
import sys
import unicodedata
import zlib
from collections import defaultdict

MAX_SENSES, MAX_EXAMPLES, MAX_EXAMPLE_LEN, MAX_SYNONYMS, MAX_ENGLISH = 14, 2, 320, 8, 8
ELISION = str.maketrans({"’": "'", "ʼ": "'", "-": " ", "‐": " ", "‑": " "})


def norm(s):
    """Search key. Keep in step with String.searchKey in GloseKit/TextKey.swift."""
    s = s.lower().replace("œ", "oe").replace("æ", "ae").translate(ELISION)
    s = "".join(c for c in unicodedata.normalize("NFD", s) if not unicodedata.combining(c))
    return " ".join(s.split())


def ipa_key(s):
    return re.sub(r"[\\/\[\].ˈˌ‿ ()]", "", s).replace("ʀ", "ʁ").replace("r", "ʁ")


def straight(word):
    """Both sources must spell "aujourd'hui" the same way."""
    return (word or "").replace("’", "'")


PRONOMINAL, PRONOMINAL_POS = {"pronominal", "reflexive"}, "verb, pronominal"

# Surnames add noise to speech lookups. Typographic variants ("oeil") would hide the real word.
SKIPPED_TITLES = ("Nom de famille", "Variante par contrainte typographique")


def rows(path):
    with open(path, encoding="utf-8") as f:
        for line in f:
            yield json.loads(line)


def form_targets(sense):
    return [straight(t["word"]) for t in sense.get("form_of", []) if t.get("word")]


def simple_verb(word):
    """"se tirer" -> "tirer", "s'évanouir" -> "évanouir". None if the word is not a pronominal verb."""
    m = re.fullmatch(r"(?:se |s')([^ ]+)", word)
    return m and m[1]


def load_english(path):
    """The English source files "se barrer" under "barrer", with a tag. Give those glosses to "se barrer"."""
    glosses, forms = defaultdict(lambda: defaultdict(list)), []
    for r in rows(path):
        word, pos = straight(r.get("word")), r.get("pos", "")
        if not word:
            continue
        for s in r.get("senses", []):
            targets = form_targets(s)
            if targets:
                forms += [(word, t, "") for t in targets]
            elif s.get("glosses"):
                g = s["glosses"][-1]
                buckets = [glosses[word][pos]]
                if pos == "verb" and PRONOMINAL & set(s.get("tags", [])) and not simple_verb(word):
                    buckets.append(glosses[word][PRONOMINAL_POS])
                for bucket in buckets:
                    if g not in bucket and len(bucket) < MAX_ENGLISH:
                        bucket.append(g)
    return glosses, forms


def examples(sense):
    found = [e for e in sense.get("examples", []) if 8 < len(e.get("text", "")) <= MAX_EXAMPLE_LEN]
    # Sourced quotations in modern French, of a readable length, come first.
    def rank(e):
        years = re.findall(r"\b1[0-9]{3}\b|\b20[0-9]{2}\b", e.get("ref", ""))
        return bool(years) and int(years[-1]) < 1800, not e.get("ref"), abs(len(e["text"]) - 110)
    found.sort(key=rank)
    return [{"t": e["text"], **({"r": e["ref"][:140]} if e.get("ref") else {})} for e in found[:MAX_EXAMPLES]]


def build_row(r, english):
    """Turn one French Wiktionary record into (entry row or None, forms, (word, pos) or None)."""
    word, pos = straight(r.get("word")), r.get("pos", "")
    if not word or r.get("pos_title", "").startswith(SKIPPED_TITLES):
        return None, [], None
    senses, forms = [], []
    for s in r.get("senses", []):
        gloss, targets = s.get("glosses") or [], form_targets(s)
        if targets:
            forms += [(word, t, (gloss[-1] if gloss else "").replace("’", "'").replace(t, "~")) for t in targets]
        elif gloss and len(senses) < MAX_SENSES:
            item = {"d": " ".join(gloss)}
            if tags := (s.get("raw_tags", []) + s.get("topics", []))[:4]:
                item["l"] = tags
            if ex := examples(s):
                item["e"] = ex
            senses.append(item)
    if not senses:
        return None, forms, None
    forms += [(straight(f["form"]), word, "") for f in r.get("forms", [])
              if f.get("form") and " " not in f["form"].strip() and len(f["form"]) > 1]
    ipa = next((x["ipa"] for x in r.get("sounds", []) if x.get("ipa")), None)
    en = english.get(word, {}).get(pos, [])
    used = (word, pos) if en else None
    if not en and pos == "verb" and (base := simple_verb(word)):
        en = english.get(base, {}).get(PRONOMINAL_POS, [])
    if not en:
        en = unique((t for t in r.get("translations", []) if t.get("lang_code") == "en"), MAX_ENGLISH)
    body = {"p": pos, "pt": r.get("pos_title", ""), "s": senses}
    if gender := [t for t in r.get("tags", []) if t in ("masculine", "feminine")]:
        body["g"] = gender
    if ipa:
        body["i"] = ipa.strip("\\/[] ")
    if en:
        body["en"] = en
    if syn := unique(r.get("synonyms", []), MAX_SYNONYMS):
        body["y"] = syn
    if ety := " ".join(r.get("etymology_texts", []))[:400]:
        body["ety"] = ety
    proper = pos in ("name", "surname") or word[:1].isupper()
    score = 3 * len(senses) + sum(len(s.get("examples", [])) for s in r["senses"]) \
        + len(r.get("derived", [])) // 4 + len(r.get("translations", [])) // 4
    return entry_row(word, ipa, 1 if proper else score + 2, body), forms, used


def unique(items, limit):
    return list(dict.fromkeys(x["word"] for x in items if x.get("word")))[:limit]


def entry_row(word, ipa, score, body):
    raw = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode()
    # Raw deflate: this is what Foundation's .zlib algorithm reads.
    return word, norm(word), ipa_key(ipa) if ipa else None, score, zlib.compress(raw, 9)[2:-4]


def work(span):
    """Process the lines that start in this byte range."""
    path, start, end = span
    entries, forms, used = [], [], []
    with open(path, "rb") as f:
        if start:
            f.seek(start - 1)
            f.readline()
        while f.tell() < end and (line := f.readline()):
            entry, new_forms, key = build_row(json.loads(line), ENGLISH)
            forms += [(norm(a), a, b, n) for a, b, n in new_forms if a != b]
            if entry:
                entries.append(entry)
            if key:
                used.append(key)
    return entries, forms, used


ENGLISH = {}  # Filled before the fork, so that the workers share it.


def main(fr_path, en_path, out_path):
    glosses, en_forms = load_english(en_path)
    ENGLISH.update((w, dict(p)) for w, p in glosses.items())
    tmp = out_path + ".tmp"
    if os.path.exists(tmp):
        os.remove(tmp)
    db = sqlite3.connect(tmp)
    db.executescript("""
        PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; PRAGMA cache_size=-400000;
        CREATE TABLE entry(id INTEGER PRIMARY KEY, word TEXT NOT NULL, norm TEXT NOT NULL,
                           ipa TEXT, score INTEGER NOT NULL, body BLOB NOT NULL);
        CREATE TABLE raw_form(norm TEXT, form TEXT, lemma TEXT, note TEXT);
    """)
    add_entries = "INSERT INTO entry(word,norm,ipa,score,body) VALUES(?,?,?,?,?)"
    add_forms = "INSERT INTO raw_form VALUES(?,?,?,?)"

    size, step, used = os.path.getsize(fr_path), 24 << 20, set()
    spans = [(fr_path, a, min(a + step, size)) for a in range(0, size, step)]
    with multiprocessing.get_context("fork").Pool(max(1, (os.cpu_count() or 2) - 2)) as pool:
        for entries, forms, keys in pool.imap(work, spans):
            db.executemany(add_entries, entries)
            db.executemany(add_forms, forms)
            used.update(keys)

    # Words that only the English Wiktionary defines.
    db.executemany(add_entries, (entry_row(w, None, 1, {"p": pos, "pt": "", "s": [], "en": gl})
                                 for w, by_pos in glosses.items() for pos, gl in by_pos.items()
                                 if (w, pos) not in used and pos not in ("name", PRONOMINAL_POS)))
    db.executemany(add_forms, ((norm(a), a, b, n) for a, b, n in en_forms if a != b))
    # For each form and lemma, keep one row, with a note if there is one.
    db.executescript("""
        CREATE INDEX entry_word ON entry(word);
        CREATE TABLE note(id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE);  -- "~" stands for the lemma.
        INSERT INTO note(text) SELECT DISTINCT note FROM raw_form;
        CREATE TEMP TABLE lemma AS SELECT word, min(id) AS id FROM entry GROUP BY word;
        CREATE UNIQUE INDEX temp.lemma_word ON lemma(word);
        -- form is empty if it is the same as norm. lemma is an entry id.
        CREATE TABLE form(norm TEXT NOT NULL, form TEXT NOT NULL, lemma INTEGER NOT NULL, note INTEGER NOT NULL,
                          PRIMARY KEY(norm, form, lemma)) WITHOUT ROWID;
        INSERT INTO form SELECT g.norm, iif(g.form = g.norm, '', g.form), g.id, n.id
            FROM (SELECT r.norm, r.form, l.id, max(r.note) AS note FROM raw_form r
                  JOIN temp.lemma l ON l.word = r.lemma GROUP BY r.norm, r.form, l.id) g
            JOIN note n ON n.text = g.note;
        DROP TABLE raw_form;
        CREATE INDEX entry_norm ON entry(norm, score, word);
        CREATE INDEX entry_ipa ON entry(ipa) WHERE ipa IS NOT NULL;
    """)
    db.commit()
    db.execute("VACUUM")
    n_entries, n_forms = (db.execute(f"SELECT count(*) FROM {t}").fetchone()[0] for t in ("entry", "form"))
    db.close()
    os.replace(tmp, out_path)
    print(f"{n_entries} entries, {n_forms} forms, {os.path.getsize(out_path) / 1e6:.0f} MB")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
