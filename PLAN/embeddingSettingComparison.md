# Embedding Settings Comparison (gemini-embedding-001)

## Question

Which `gemini-embedding-001` settings work best for Hecate's job: matching a short query (a lay term,
abbreviation, eponym, misspelling, or concept name) to the right OMOP concept name or synonym?

Hecate's search is unusual: **both sides are short medical labels** ("TIA" vs "Transient cerebral ischemia"), not
"question → long passage" as in web search.

## Settings available

**Task type** (Google docs; the model produces a different vector for the same text per task type):

| Task type | Google's purpose | Used as |
|---|---|---|
| `RETRIEVAL_QUERY` | search queries (Google's default) | query side, with `RETRIEVAL_DOCUMENT` stored |
| `RETRIEVAL_DOCUMENT` | texts being searched; accepts a `title` | stored side |
| `QUESTION_ANSWERING` | proper questions | query side, with `RETRIEVAL_DOCUMENT` stored |
| `FACT_VERIFICATION` | statements to check | query side, with `RETRIEVAL_DOCUMENT` stored |
| `CODE_RETRIEVAL_QUERY` | natural language → code | query side (not relevant) |
| `SEMANTIC_SIMILARITY` | similarity of two texts; "not intended for retrieval" | both sides |
| `CLASSIFICATION` | labelling texts | both sides |
| `CLUSTERING` | grouping texts | both sides |

**Other parameters:**
- `outputDimensionality`: up to 3072 (recommended 768, 1536 or 3072).
- `title`: only with `RETRIEVAL_DOCUMENT`.
- `autoTruncate`.
- `gemini-embedding-2` has no task-type field; it uses text prefixes instead (`task: search result | query: …`) and
  a different vector space, so switching to it means re-embedding everything.

**The original Hecate (OpenAI `text-embedding-3-large`)** had almost nothing to set: model, `dimensions` (1024)
and the input text. There's no task type, so stored names and queries are embedded the same way (**symmetric**).
Our setup was **asymmetric**: names as `RETRIEVAL_DOCUMENT`, queries as `RETRIEVAL_QUERY`.

## Experiment

`BENCHMARK/task_type_experiment.py`: for the 258 queries of benchmark sets A (curated: lay terms, eponyms,
abbreviations, misspellings) and C (perturbed concept names), the candidate pool is the expected concept plus the top
20 concepts each system returned (7,008 names). Each setting re-embeds queries and candidates and re-ranks them.
This compares settings on the real near misses, for a few cents. It doesn't search the full 8M index.

MRR (mean reciprocal rank; Hit@1 in brackets):

| Query → stored task type | Dims | A (all) | Abbrev. | Eponyms | Lay terms | Misspell. | C |
|---|---|---|---|---|---|---|---|
| `RETRIEVAL_QUERY` → `RETRIEVAL_DOCUMENT` (**previous setup**) | 768 | 0.625 (0.47) | 0.588 | 0.653 | 0.378 | 0.884 | 0.974 |
| same | 3072 | 0.610 (0.47) | 0.578 | 0.653 | 0.332 | 0.884 | 0.975 |
| **`RETRIEVAL_DOCUMENT` both** | **768** | **0.702 (0.57)** | 0.558 | **0.740** | **0.610** | **0.907** | **0.987** |
| `RETRIEVAL_DOCUMENT` both | 1024 | 0.704 (0.57) | 0.564 | 0.740 | 0.612 | 0.907 | 0.987 |
| `RETRIEVAL_DOCUMENT` both | 1536 | 0.700 (0.57) | 0.561 | 0.740 | 0.610 | 0.896 | 0.987 |
| `RETRIEVAL_DOCUMENT` both | 3072 | 0.700 (0.57) | 0.561 | 0.740 | 0.608 | 0.895 | 0.987 |
| `SEMANTIC_SIMILARITY` both | 768 | 0.682 (0.53) | 0.566 | 0.703 | 0.560 | 0.902 | 0.989 |
| `SEMANTIC_SIMILARITY` both | 3072 | 0.683 (0.53) | 0.565 | 0.704 | 0.567 | 0.897 | 0.989 |
| `CLASSIFICATION` both | 768 | 0.705 (0.57) | 0.643 | 0.693 | 0.576 | 0.906 | 0.973 |
| `CLUSTERING` both | 768 | 0.659 (0.53) | 0.490 | 0.778 | 0.502 | 0.881 | 0.930 |
| `FACT_VERIFICATION` → `RETRIEVAL_DOCUMENT` | 768 | 0.668 (0.53) | 0.713 | 0.656 | 0.409 | 0.893 | 0.969 |
| `QUESTION_ANSWERING` → `RETRIEVAL_DOCUMENT` | 768 | 0.622 (0.47) | 0.548 | 0.693 | 0.402 | 0.854 | 0.974 |

Each category in set A has only 13–15 queries, so differences of a few hundredths (about one query) are noise.

## Findings

1. **Symmetric beats asymmetric.** Embedding the query the same way as the stored names raises set A from 0.625 to
   about 0.70 (lay terms 0.38 → 0.61, eponyms 0.65 → 0.74) and set C from 0.974 to about 0.987. The asymmetric pair is
   built for "short question → long answer", which Hecate isn't.
2. **The symmetric types are about equal.** `RETRIEVAL_DOCUMENT` both, `SEMANTIC_SIMILARITY` both and
   `CLASSIFICATION` both are within noise. `RETRIEVAL_DOCUMENT` is slightly ahead on lay terms (meaning-based
   links), `SEMANTIC_SIMILARITY` on set C (rewordings).
3. **Dimensions don't matter.** 768, 1024, 1536 and 3072 give the same results for each task type. Matching OpenAI's
   1024 or going higher would cost a rebuild and 1.3–4× the RAM for no gain.
4. **No task type fixes abbreviations** (0.49–0.71). Those need more vocabularies as synonyms (CIEL, UK Biobank,
   MedDRA) and a fix for the concept-code lookup (see `BENCHMARK/README.md`).

## Decision

**Embed queries with `RETRIEVAL_DOCUMENT`** (symmetric), keeping the stored names (`RETRIEVAL_DOCUMENT`, 768 dims) as
they are. It's the best or tied-best setting and needs no rebuild: only the API's query task type changes
(`EMBEDDING_QUERY_TASK_TYPE`, default `RETRIEVAL_DOCUMENT`). The full-index benchmark result with this setting is in
`BENCHMARK/README.md`.

Not worth doing now: a rebuild with `SEMANTIC_SIMILARITY` or `CLASSIFICATION` (~4 h, ~€20, no clear gain), or more
dimensions.
