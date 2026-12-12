"""Build the Subanen vocabulary research dataset (research only).

Reads the production workbook READ-ONLY for duplicate detection and writes
only into this folder. Candidate data below was transcribed from pages
fetched with the context-mode fetch_and_index tool on 2026-12-04; every
entry carries its source URL and a short evidence excerpt.

usage: python -I build_research_dataset.py <Subanen_Dictionary_A-Z.xlsx>
"""
import collections
import json
import os
import sys

import openpyxl

HERE = os.path.dirname(os.path.abspath(__file__))
SIL = "https://sil-philippines-languages.org/prog/syb/lexicon/"
SOURCE = "SIL Philippines, Central Subanen–English Dictionary (work in progress)"
LICENSE = ("© SIL Philippines 2011. No open licence stated on the site; "
           "treat as all rights reserved. Written permission needed before "
           "any reuse in LearnLite.")
VARIETY = "Central Subanen (syb)"

# (subanen, english, pos, category, example_subanen, example_english,
#  page, root, evidence)
C = [
    ("ina'ina'", "one's stepmother or foster mother; considered as a mother", "noun", "Family and relatives",
     "Su gina'ina' ni Maas, gempeleget gupia di nga misunulen.", "Maas's stepmother is really mean to her stepchildren.",
     "lx02259", "ina'", "ina'ina' noun English. One's stepmother or foster mother; considered as a mother."),
    ("pengina'an", "resembles one's own mother in some characteristic, physical or behavioral", "verb", "Family and relatives",
     "", "", "lx02259", "ina'", "pengina'an verb English. Resembles one's own mother in some characteristic, physical or behavioral."),
    ("maa", "mother (listed as a synonym of ina')", "noun", "Family and relatives",
     "", "", "lx02259", "ina'", "ina' noun ... Synonym. maa"),
    ("ama'ama'", "one's stepfather or foster father; considered as a father", "noun", "Family and relatives",
     "", "", "lx00142", "ama'", "ama'ama' noun English. One's stepfather or foster father; considered as a father."),
    ("pengema'an", "resembles one's father in some characteristic or behavior", "verb", "Family and relatives",
     "Si Id\"id, mingema'an dini Basiliu.","Ed-ed takes after his father, Basilio.",
     "lx00142", "ama'", "pengema'an verb English. Resembles one's father in some characteristic or behavior."),
    ("gembata'", "a child, children (rather than adults)", "noun", "Family and relatives",
     "", "", "lx00548", "bata'", "gembata' English. A child, children, rather than adult, adults."),
    ("bata'bata' 1", "polite expression used when asking someone of equal or higher status to do something", "particle", "Greetings and expressions",
     "Naa, ndi'a pa, bata'bata' mu deli' tulun dinaan sug libru kiin.", "Now then, wait a minute, (polite) hand me that book.",
     "lx00548", "bata'", "bata'bata' 1 particle English. An expression of respect used when ordering s.o. who is equal or higher in status."),
    ("binata'", "of an adult: acts or speaks like a child (variant of bata'bata' 2)", "verb", "Feelings and character",
     "", "", "lx00548", "bata'", "bata'bata' 2 Variant. binata' verb English. Of an adult, acts, is, speaks like a child, esp. like a small child."),
    ("beta'an", "one's relative", "noun", "Family and relatives",
     "", "", "lx00548", "bata'", "beta'an noun English. One's relative. Synonym. useba"),
    ("sumbalay", "one's neighbor; someone whose house is in sight", "noun", "Community and work",
     "", "", "lx00436", "balay", "sumbalay noun English. One's neighbor, s.o. whose house is in sight."),
    ("mengumbalay", "pays a visit in someone's home, not overnight (variant: mengumbelayan)", "verb", "Community and work",
     "", "", "lx00436", "balay", "mengumbalay Variant. mengumbelayan verb English. Pays a visit in s.o.'s home, not overnight."),
    ("binumbalay", "a person left to guard one's house (variant of bilimbalay)", "noun", "Home and objects",
     "", "", "lx00436", "balay", "bilimbalay Variant. binumbalay noun English. A person left to guard one's house."),
    ("usekila", "attends school (variant of uskila)", "verb", "Thinking and learning",
     "", "", "lx06727", "uskila", "uskila Variant. usekila verb English. Attends school."),
    ("uskilaan", "the building where school is held (variant: usekilaan)", "noun", "Thinking and learning",
     "", "", "lx06727", "uskila", "uskilaan Variant. usekilaan noun English. The building where school is held."),
    ("manuk gutung", "small iridescent green bird believed to signal monkeys nearby, probably the spangled drongo (Dicrurus hottentottus)", "noun", "Animals",
     "", "", "lx03809", "manuk", "Idiom: manuk gutung noun English. Small, irridescent, green bird ... probably the spangled drongo. Scientific name. Dicrurus hottentottus."),
    ("ulu gayu", "tree top, including trunk, limbs and leaves", "noun", "Plants and trees",
     "", "", "lx06632", "ulu 1", "ulu gayu noun English. Tree top including trunk, limbs and leaves."),
    ("puun tian", "one's lower abdomen", "noun", "Body and health",
     "", "", "lx06156", "tian 1", "puun tian noun English. One's lower abdomen."),
    ("masin", "salt (sodium chloride), used to season food and preserve fish", "noun", "Food and cooking",
     "Inamay mu da ig lempan kiin, sa' ndi' ma da mpait, atawaka kulang masin.", "Taste that vegetable dish to make sure it isn't too salty, or not salty enough.",
     "lx00278", "asin", "masin noun English. Sodium chloride, used to season food and to preserve fish, salt."),
    ("kediwetaan", "an array of spirits", "noun", "Beliefs and rituals",
     "", "", "lx01499", "diwata", "kediwetaan noun English. An array of spirits."),
    ("diniwata", "is like a spirit in some way, often gentle or wise", "verb", "Beliefs and rituals",
     "", "", "lx01499", "diwata", "diniwata verb English. Is like a spirit in some way, oft. gentle, wise."),
    ("dedengeg", "is widely known, famous; is rumored to be", "adjective", "Speaking and language",
     "", "", "lx01404", "dengeg", "dedengeg adjective English. Is widely known, famous; is rumored to be.."),
    ("piai ginaa", "is happy, not angry, physically well", "idiom (adjective)", "Feelings and character",
     "", "", "lx02038", "ginaa", "Idiom: piai ginaa adjective English. Is happy, not angry, physically well."),
    ("laatan ginaa", "anger", "idiom (noun)", "Feelings and character",
     "", "", "lx02038", "ginaa", "Idiom: laatan ginaa noun English. Anger. see. laati ginaa"),
    ("layu'i ginaa", "is sad and angry; of a child, is seriously ill", "idiom (adjective)", "Feelings and character",
     "Melayu'i ginaa nen tug bata'en.", "He was aggrieved by his child.",
     "lx02038", "ginaa", "Idiom: layu'i ginaa adjective English. Is sad and angry. Of a child, is seriously ill, in danger of dying."),
    ("gempageni ginaa", "is not easily angered", "idiom", "Feelings and character",
     "", "", "lx02038", "ginaa", "Idiom: gempageni ginaa English. Is not easily angered."),
    ("getusi ginaa", "euphemism for 'dies' (of people)", "idiom (verb)", "Body and health",
     "", "", "lx02038", "ginaa", "Idiom: getusi ginaa verb English. Euph. for dies, of human beings."),
    ("nda' di ginaa", "had not thought of something", "idiom", "Thinking and learning",
     "", "", "lx02038", "ginaa", "Idiom: nda' di ginaa English. Had not thought of s.t."),
    ("mua'an ginaa", "loses one's breath momentarily", "idiom (noun)", "Body and health",
     "", "", "lx02038", "ginaa", "Idiom: mua'an ginaa noun English. Loses one's breath momentarily."),
]

# Meanings the existing dictionary already lists, but under the root word
# instead of the SIL form above (index gloss folded onto the main entry).
EXISTING_GLOSS_UNDER_ROOT = {
    "ina'ina'": "stepmother / foster mother",
    "pengina'an": "take after mother",
    "ama'ama'": None, "pengema'an": "favor father",
    "gembata'": None, "bata'bata' 1": None, "binata'": "childish",
    "sumbalay": None, "mengumbalay": "visit / drop by",
    "binumbalay": None, "uskilaan": "school building / schoolhouse",
    "usekila": None, "manuk gutung": None, "ulu gayu": "tree top",
    "masin": "sodium chloride / table salt", "kediwetaan": "spirit array",
    "diniwata": "spirit-like / gentle", "dedengeg": "famous / widely known",
    "layu'i ginaa": "aggrieved", "getusi ginaa": "die",
    "mua'an ginaa": "lose breath", "laatan ginaa": "anger",
    "piai ginaa": "happy / content (possibly; ginaa lists both)",
    "gempageni ginaa": "patient (possibly)",
}

SOURCES = [
    # name, url, variety, licence, status, notes
    ("SIL Philippines – Central Subanen Dictionary (work in progress)",
     "https://philippines.sil.org/resources/works_in_progress/syb", "Central Subanen (syb)",
     "© SIL Philippines 2011; no open licence stated", "Read",
     "6,800 entries; 8,200 Subanen index words; 15,200 English index words."),
    ("SIL Central Subanen English index (eng01–eng26)",
     "https://sil-philippines-languages.org/prog/syb/common/title-eng.html", "Central Subanen (syb)",
     "© SIL Philippines 2011", "Read (letters a, b, c, f, h, m, s)",
     "The existing LearnLite dictionary matches this index row for row."),
    ("SIL Central Subanen lexicon entry pages (lx00001–lx06800)",
     SIL + "lx00001.html", "Central Subanen (syb)", "© SIL Philippines 2011",
     "Read (18 pages sampled)", "Pages carry POS, subentries, idioms and Subanen example sentences."),
    ("SIL Central Subanen Subanen-side index", SIL + "../index/syb01.html", "Central Subanen (syb)",
     "© SIL Philippines 2011", "Insufficient evidence (HTTP 404)",
     "URL guessed from the English index pattern; correct URL not found."),
    ("SIL archive 80208 – Subanon, Siay wordlist (1966)", "https://www.sil.org/resources/archives/80208",
     "Southern Subanen (laa)", "No licence shown on the archive page", "Insufficient evidence (PDF HTTP 403)",
     "372 items; draft, posted as is. Metadata page readable, PDFs blocked."),
    ("SIL archive 80768 – Subanon, Sitog, Katipunan wordlist (1966)", "https://www.sil.org/resources/archives/80768",
     "Central Subanen (syb) per SIL", "No licence shown on the archive page", "Insufficient evidence (PDF HTTP 403)",
     "372 items; draft."),
    ("SIL archive 80634 – Subanon, Eastern Kolibugan wordlist (1966)", "https://www.sil.org/resources/archives/80634",
     "Kolibugan (SIL tags it syb; Lobel 2013 classes Kolibugan separately)", "No licence shown on the archive page",
     "Not downloaded (other sil.org PDFs returned 403)", "372 items; variety label needs checking."),
    ("SIL archive 25757 – Gembaba' diksyunari (1992)", "https://www.sil.org/resources/archives/25757",
     "Central Subanen (syb); a 1983 Sindangan Subanun version exists (archive 25955)",
     "No licence shown on the archive page", "Metadata only",
     "260 pages; Central Subanen, Cebuano, Filipino, English. Compilers Tomales, Guilingan, Redulla, Lonsido."),
    ("SIL 1992 phrase book (Central, Southern Subanen; Western Subanon; Cebuano; Filipino; English)",
     "https://www.sil.org/system/files/reapdata/10/57/15/105715784671844334627986392739730254538/suc_Phrase_book__Central_Subanen__Southern_Subanen__Western_Subanon__C____Filipino__English__1992.pdf",
     "Central, Southern, Western", "Unknown", "Insufficient evidence (HTTP 403)", ""),
    ("ABVD – Subanen", "https://abvd.eva.mpg.de/austronesian/language.php?id=1464",
     "Proto-Subanen (reconstruction, Lobel 2013)", "Not checked", "Excluded",
     "Only wordlist is reconstructed Proto-Subanen; not modern vocabulary."),
    ("Glosbe – Eastern Subanen–English", "https://glosbe.com/sfe/en", "Eastern Subanen (sfe)",
     "Community content; licence varies", "Insufficient evidence",
     "Landing page is boilerplate; 'mother' (glosbe.com/en/sfe/mother) has no translations."),
    ("Wikipedia – Subanen languages", "https://en.wikipedia.org/wiki/Subanen_languages", "All",
     "CC BY-SA 4.0", "Read", "Used for variety classification only (Lobel 2013); no vocabulary taken."),
]


def main(workbook):
    ws = openpyxl.load_workbook(workbook, read_only=True).active
    by_form = collections.defaultdict(list)
    by_english = collections.defaultdict(list)
    for row in list(ws.iter_rows(values_only=True))[1:]:
        form = (row[1] or "").strip().lower()
        eng = (row[4] or "").strip().lower()
        by_form[form].append(eng)
        by_english[eng].append(form)

    records, dupes = [], []
    for (sub, eng, pos, cat, ex_s, ex_e, page, root, evidence) in C:
        key = sub.lower().rsplit(" ", 1)[0] if sub[-1].isdigit() else sub.lower()
        exact = by_form.get(key)
        root_key = root.lower().rsplit(" ", 1)[0] if root[-1].isdigit() else root.lower()
        folded = EXISTING_GLOSS_UNDER_ROOT.get(sub)
        if exact:
            status = "Exact duplicate"
        elif folded:
            status = "New form; meaning already listed under root"
        else:
            status = "New form and meaning"
        record = {
            "subanen": sub, "english": eng, "filipino": "", "pronunciation": "",
            "part_of_speech": pos, "suggested_category": cat,
            "example_subanen": ex_s, "example_english": ex_e,
            "variety": VARIETY, "source_title": SOURCE, "source_url": SIL + page + ".html",
            "evidence": evidence, "licence": LICENSE,
            "verification": "Source documented",
            "needs_human_verification": True, "multiple_sources": False,
            "duplicate_status": status, "root_in_dictionary": root_key,
            "root_meanings_in_dictionary": sorted(set(by_form.get(root_key, []))),
        }
        records.append(record)
        dupes.append({
            "subanen": sub, "status": status, "root": root_key,
            "existing_entries_for_form": "; ".join(exact or []),
            "meaning_already_under_root": folded or "",
            "dictionary_words_for_same_english": "; ".join(
                sorted(set(by_english.get(eng.split(";")[0].split(",")[0].lower(), []))))[:200],
        })

    with open(os.path.join(HERE, "subanen_research_candidates.json"), "w", encoding="utf-8") as fh:
        json.dump({"generated": "2026-12-04", "candidates": records}, fh, ensure_ascii=False, indent=2)

    wb = openpyxl.Workbook()
    sh = wb.active
    sh.title = "Candidates"
    cols = list(records[0].keys())
    sh.append(cols)
    for r in records:
        sh.append([", ".join(v) if isinstance(v, list) else v for v in r.values()])
    wb.save(os.path.join(HERE, "subanen_research_candidates.xlsx"))

    wb = openpyxl.Workbook()
    sh = wb.active
    sh.title = "Duplicates"
    sh.append(list(dupes[0].keys()))
    for d in dupes:
        sh.append(list(d.values()))
    wb.save(os.path.join(HERE, "subanen_duplicates_report.xlsx"))

    lines = ["# Sources checked (2026-12-04)", "",
             "| Source | Variety | Licence | Status | Notes |", "|---|---|---|---|---|"]
    for name, url, variety, lic, status, notes in SOURCES:
        lines.append(f"| [{name}]({url}) | {variety} | {lic} | {status} | {notes} |")
    with open(os.path.join(HERE, "subanen_sources.md"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")

    counts = collections.Counter(r["duplicate_status"] for r in records)
    summary = {
        "total_discovered": len(records),
        "exact_duplicates": counts["Exact duplicate"],
        "new_form_meaning_under_root": counts["New form; meaning already listed under root"],
        "new_form_and_meaning": counts["New form and meaning"],
        "with_example": sum(1 for r in records if r["example_subanen"]),
        "with_pronunciation": sum(1 for r in records if r["pronunciation"]),
        "multiple_sources": sum(1 for r in records if r["multiple_sources"]),
        "need_human_verification": sum(1 for r in records if r["needs_human_verification"]),
        "dialect_variants": 0,
    }
    with open(os.path.join(HERE, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump(summary, fh, indent=2)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main(sys.argv[1])
