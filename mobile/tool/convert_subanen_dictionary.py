"""Convert Subanen_Dictionary_A-Z.xlsx into the app's vocabulary JSON asset,
assigning each row a category. Categories with no words are dropped.

usage: python -I convert_dictionary.py <xlsx> <out.json> <out.meta.json>
"""
import collections
import hashlib
import json
import re
import sys

import openpyxl
from nltk.corpus import wordnet as wn

# Order is the display order of the rule list only; the app sorts names.
GRAMMAR = "Grammar words"
QUESTIONS = "Questions and pronouns"
GREETINGS = "Greetings and expressions"
NUMBERS = "Numbers and amounts"
COLORS = "Colors"
FAMILY = "Family and relatives"
PEOPLE = "People and roles"
BODY = "Body and health"
ANIMALS = "Animals"
PLANTS = "Plants and trees"
FOOD = "Food and cooking"
NATURE = "Nature and weather"
PLACES = "Places and land"
HOME = "Home and objects"
CLOTHING = "Clothing"
TIME = "Time and seasons"
FEELINGS = "Feelings and character"
MIND = "Thinking and learning"
SPEECH = "Speaking and language"
BELIEF = "Beliefs and rituals"
COMMUNITY = "Community and work"
MONEY = "Money and trade"
MOVEMENT = "Movement and travel"
ACTIONS = "Everyday actions"
DESCRIBING = "Describing words"
OTHER = "Other words"

CATEGORIES = [
    GREETINGS, QUESTIONS, GRAMMAR, NUMBERS, COLORS, FAMILY, PEOPLE, BODY,
    ANIMALS, PLANTS, FOOD, NATURE, PLACES, HOME, CLOTHING, TIME, FEELINGS,
    MIND, SPEECH, BELIEF, COMMUNITY, MONEY, MOVEMENT, ACTIONS, DESCRIBING,
    OTHER,
]

WORDS = {
    QUESTIONS: """who what where when why how which whom whose i me my mine you
        your yours he him his she her hers it its we us our ours they them
        their theirs myself yourself himself herself itself ourselves
        themselves this that these those someone somebody something anyone
        anybody anything everyone everybody everything nobody nothing""",
    GRAMMAR: """a an the and or but if because so of in on at to from with
        without for by about into onto upon under over than then also too
        very not no yes all some any each every both either neither nor
        although though while until unless since as like just only even
        still already yet again here there""",
    GREETINGS: """hello hi goodbye bye thanks please sorry welcome
        good morning good afternoon good evening good night good day
        thank you excuse me""",
    NUMBERS: """zero one two three four five six seven eight nine ten eleven
        twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen
        twenty thirty forty fifty sixty seventy eighty ninety hundred
        thousand million first second third fourth fifth half quarter
        double pair dozen many much few several more most less least
        number count amount""",
    COLORS: """red blue green yellow black white brown orange purple pink
        gray grey violet color colour""",
    FAMILY: """mother father mom dad mama papa parent parents child children
        son daughter brother sister sibling siblings grandmother grandfather
        grandparent grandchild grandson granddaughter uncle aunt nephew niece
        cousin husband wife spouse family relative relatives in-law
        mother-in-law father-in-law brother-in-law sister-in-law
        son-in-law daughter-in-law baby infant twin twins orphan widow
        widower ancestor descendant offspring stepmother stepfather""",
    TIME: """day night morning afternoon evening noon midnight today
        tomorrow yesterday week month year hour minute second time season
        dry season rainy season monday tuesday wednesday thursday friday
        saturday sunday dawn dusk sunrise sunset early late later now soon
        always never sometimes often before after past future""",
}
WORD_SETS = {}
# Single words split on whitespace, plus the known multi-word phrases.
for cat, text in WORDS.items():
    tokens = set(text.split())
    phrases = {
        p for p in ("good morning", "good afternoon", "good evening",
                    "good night", "good day", "thank you", "excuse me",
                    "dry season", "rainy season")
        if p in " ".join(text.split())
    }
    WORD_SETS[cat] = tokens | phrases
# Greetings are whole phrases; their single words ("good", "you") are not.
WORD_SETS[GREETINGS] = {
    "hello", "hi", "goodbye", "bye", "thanks", "thank", "please", "sorry",
    "welcome", "excuse", "good morning", "good afternoon", "good evening",
    "good night", "good day", "thank you", "excuse me",
}

# Meaning-text cues, checked before WordNet. (pattern, category)
MEANING_CUES = [
    (r"\bpart of (the|a|an|your) (body|face|hand|foot|leg|arm|head|eye)\b", BODY),
    (r"\bpart of (the|a|an) (fish|bird|animal|chicken|pig|snake)\b", ANIMALS),
    (r"\bpart of (the|a|an) (plant|tree|leaf|flower|fruit)\b", PLANTS),
    (r"\b(kind|type|species) of (fish|bird|snake|insect|animal|monkey|lizard|shell|crab|shrimp|eel|frog|worm|beetle|ant|bee|fly|deer|pig)\b", ANIMALS),
    (r"\b(kind|type|species) of (tree|plant|vine|grass|palm|fern|bamboo|herb|flower|shrub|bush|mushroom|fruit tree)\b", PLANTS),
    (r"\b(kind|type|variety) of (rice|banana|food|cake|dish|drink|fruit|vegetable|root crop|sweet potato|yam)\b", FOOD),
    (r"\b(spirit|god|deity|ritual|ceremony|prayer|offering|sacrifice|shaman|balian|healer|sacred|worship|church|religion|holy|soul|heaven|hell|omen|magic|charm|curse|taboo)\b", BELIEF),
    (r"\b(dress|shirt|skirt|clothing|clothes|garment|wear on|worn on|necklace|earring|bracelet|hat|sandal|shoe)\b", CLOTHING),
    (r"\b(money|price|pay|buy|sell|trade|market|debt|loan|cost|wage|peso)\b", MONEY),
]

LEX_NOUN = {
    "noun.animal": ANIMALS, "noun.plant": PLANTS, "noun.food": FOOD,
    "noun.body": BODY, "noun.person": PEOPLE, "noun.group": COMMUNITY,
    "noun.location": PLACES, "noun.object": NATURE,
    "noun.phenomenon": NATURE, "noun.substance": NATURE,
    "noun.artifact": HOME, "noun.time": TIME, "noun.quantity": NUMBERS,
    "noun.attribute": DESCRIBING, "noun.feeling": FEELINGS,
    "noun.cognition": MIND, "noun.communication": SPEECH,
    "noun.act": ACTIONS, "noun.event": ACTIONS, "noun.process": ACTIONS,
    "noun.possession": MONEY, "noun.state": BODY, "noun.motive": FEELINGS,
    "noun.shape": DESCRIBING, "noun.relation": OTHER, "noun.Tops": OTHER,
}
LEX_VERB = {
    "verb.motion": MOVEMENT, "verb.communication": SPEECH,
    "verb.cognition": MIND, "verb.perception": MIND, "verb.body": BODY,
    "verb.consumption": FOOD, "verb.emotion": FEELINGS,
    "verb.weather": NATURE, "verb.possession": MONEY,
    "verb.social": COMMUNITY, "verb.competition": COMMUNITY,
}  # every other verb class -> Everyday actions


def lookup_key(english):
    text = english.lower().strip()
    text = re.sub(r"\(.*?\)", "", text).strip()
    text = re.sub(r"^(to|a|an|the) ", "", text)
    return text


def wordnet_lexname(key, verb):
    candidates = [key.replace(" ", "_"), key.split(" ")[-1]] if " " in key else [key]
    for cand in candidates:
        if verb:
            synsets = wn.synsets(cand, pos=wn.VERB)
            if synsets:
                return synsets[0].lexname()
            continue
        # Pick the part of speech whose senses are most used for this word.
        best = None
        for pos in (wn.NOUN, wn.ADJ, wn.ADV):
            synsets = wn.synsets(cand, pos=pos)
            if not synsets:
                continue
            uses = sum(l.count() for s in synsets for l in s.lemmas()
                       if l.name().lower() == cand.lower())
            if best is None or uses > best[0]:
                best = (uses, synsets[0].lexname())
        if best:
            return best[1]
        # A noun meaning with no WordNet sense: try the word as a verb.
        synsets = wn.synsets(cand, pos=wn.VERB)
        if synsets:
            return synsets[0].lexname()
    return None


def categorize(english, meaning, bisaya):
    key = lookup_key(english)
    raw = english.lower().strip()
    if "gramatika" in bisaya.lower():
        return GRAMMAR
    for cat in (GREETINGS, QUESTIONS, NUMBERS, COLORS, FAMILY, TIME, GRAMMAR):
        if raw in WORD_SETS[cat] or key in WORD_SETS[cat]:
            return cat
    meaning_l = meaning.lower()
    for pattern, cat in MEANING_CUES:
        if re.search(pattern, meaning_l):
            return cat
    verb = meaning_l.startswith("to ")
    lex = wordnet_lexname(key, verb)
    if lex is None:
        return OTHER
    if lex.startswith("verb."):
        return LEX_VERB.get(lex, ACTIONS)
    if lex.startswith(("adj.", "adv.")):
        return DESCRIBING
    # WordNet lists measuring senses first for words like "fin" or "mole";
    # keep them in Numbers only when the meaning is about amounts.
    if lex == "noun.quantity" and not re.search(
        r"\b(number|amount|measure|unit|quantity|count|many|much|size|weight|length|area)\b",
        meaning_l,
    ):
        return OTHER
    if lex == "noun.artifact" and re.search(r"\b(wear|worn|cloth|garment)\b", meaning_l):
        return CLOTHING
    return LEX_NOUN.get(lex, OTHER)


def text(value):
    if value is None:
        return ""
    return str(value).strip()


def main(xlsx, out_path, meta_path):
    ws = openpyxl.load_workbook(xlsx, read_only=True).active
    rows = list(ws.iter_rows(values_only=True))
    header = [text(h) for h in rows[0]]
    expected = ["Letter", "Subanen", "Pronunciation (approx.)", "No.",
                "English", "Meaning", "Bisaya", "Example (Subanen)",
                "Example (English)", "Example (Bisaya)"]
    if header != expected:
        raise SystemExit(f"Unexpected header: {header}")
    letters = "ABCDEFGHIJ"
    headers = {letters[i]: name for i, name in enumerate(expected)}
    headers["K"] = "Category"
    out_rows = []
    counts = collections.Counter()
    for index, row in enumerate(rows[1:], start=2):
        cells = {letters[i]: text(row[i]) for i in range(len(expected))}
        # A placeholder Bisaya value ("— (bahin sa gramatika)") is a note,
        # not a translation.
        if cells["G"].startswith(("—", "�", "?")):
            cells["G"] = ""
        if not (cells["B"] or cells["E"]):
            continue
        category = categorize(cells["E"], cells["F"], text(row[6]))
        cells["K"] = category
        counts[category] += 1
        out_rows.append({"row": index, "cells": cells})
    # Categories with no words are dropped: only assigned names are written.
    categories = [c for c in CATEGORIES if counts[c]]
    data = {
        "source_file": "Subanen_Dictionary_A-Z.xlsx",
        "sheet": ws.title,
        "header_row": 1,
        "headers": headers,
        "categories": categories,
        "rows": out_rows,
    }
    encoded = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    with open(out_path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(encoded)
    meta = {
        "source_file": "Subanen_Dictionary_A-Z.xlsx",
        "rows": len(out_rows),
        "sha256": hashlib.sha256(encoded.encode("utf-8")).hexdigest(),
        "categories": {c: counts[c] for c in categories},
    }
    with open(meta_path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(meta, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    dropped = [c for c in CATEGORIES if not counts[c]]
    for c in categories:
        print(f"{counts[c]:6d}  {c}")
    print("rows", len(out_rows), "dropped empty:", dropped)


if __name__ == "__main__":
    main(*sys.argv[1:4])
