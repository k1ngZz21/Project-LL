# Subanen vocabulary research — verification report

Date: 2026-12-04. Research only: nothing in this folder has been added to
LearnLite. Pages were read with the context-mode `fetch_and_index` tool; no
other download method was used.

## Summary

| Measure | Count |
|---|---|
| Candidate entries collected | 28 |
| Exact duplicates of the existing dictionary | 0 |
| New form, but its meaning is already listed under the root word | 17 |
| New form and new meaning | 11 |
| Dialect variants (non-Central) | 0 |
| With a Subanen example sentence | 5 |
| With pronunciation | 0 (the source gives none) |
| Supported by more than one independent source | 0 |
| Needing human verification | 28 (all) |

All 28 come from one source: SIL Philippines' Central Subanen–English
Dictionary (© SIL Philippines 2011, no open licence). Verification level for
every entry: **Source documented**. None is human verified.

## Main findings

1. **The existing dictionary comes from the SIL Central Subanen English
   index.** Its rows match SIL's English index in order and content (for
   example "a" → -a, -i, ki, nu, tu; "a lot" → kamut; "abaca cloth" → pulaw),
   and its "No." column matches SIL's homonym numbers (kamut 1, pulaw 3,
   tian 1). Spot checks of "face", "fall", "bamboo", "sacrifice", "machete",
   "hand", "salt", "chicken" and others list the same Subanen words as SIL.
   SIL marks the dictionary "© SIL Philippines 2011" with no open licence, and
   the workbook records no permission. **This affects the 15,049 entries
   already in the app, not just new ones.** Confirming permission with SIL
   Philippines is recommended before any release.

2. **Subentry meanings are attached to the wrong word in the existing
   dictionary.** SIL's English index points derived forms to their root entry,
   so the workbook lists, for example, *asin* = "sodium chloride" (SIL's form
   is *masin*), *diwata* = "spirit array" (*kediwetaan*), *ulu* = "tree top"
   (*ulu gayu*), *ina'* = "stepmother" (*ina'ina'*), *uskila* = "school
   building" (*uskilaan*). 17 of the 28 candidates are this kind of correction.
   The likely scale is large: SIL lists about 8,200 Subanen index words, and
   the workbook has 5,157 distinct Subanen forms.

3. **Fields the source does not contain.** None of the 18 SIL pages read
   gives a pronunciation, Bisaya translation or the workbook's "Meaning"
   wording. In the workbook, the five words for "a" (-a, -i, ki, nu, tu) share
   the same English and Bisaya example ("She bought a mango." / "Nipalit siya
   og mangga.") and none has a Subanen example. The origin of the workbook's
   Pronunciation, Bisaya and example columns is not documented; treat them
   as unverified.

4. **Other varieties: no usable evidence.** The SIL archive wordlists for
   Siay (Southern Subanen), Sitog/Katipunan and Eastern Kolibugan, and the
   1992 multi-variety phrase book, returned HTTP 403 for their PDFs. Glosbe's
   Eastern Subanen dictionary has no entry even for "mother". ABVD only holds
   reconstructed Proto-Subanen, which was excluded.

## Limits of this research

- Only 18 of SIL's 6,800 lexicon pages and 7 of 26 English index pages were
  read. This is a sample to measure what the source holds, not a full harvest.
  Copying the whole lexicon would also conflict with SIL's copyright.
- The page `<title>` of every SIL lexicon page reads "Bolinao"; the site
  header, URL path (`/prog/syb/`) and content are Central Subanen, so it is
  treated as a template error.
- Example sentences are quoted only as short evidence, not for reuse.
- Suggested categories use the app's existing category names and are a
  starting point only.

## Recommended next steps (each needs your approval)

1. Ask SIL Philippines for permission to use the Central Subanen dictionary
   in LearnLite, covering the existing 15,049 entries and any new forms.
2. Have a fluent Central Subanen speaker review the 28 candidates, starting
   with the 17 that would correct existing entries.
3. If permission is granted, map subentries properly (form → its own
   meaning) instead of adding them on top of the current rows.
4. For other varieties, get the SIL archive PDFs another way you approve
   (for example, a manual download by you), or ask community contacts.

See `subanen_sources.md` for every source, its licence and status, and
`subanen_duplicates_report.xlsx` for the per-entry comparison.
