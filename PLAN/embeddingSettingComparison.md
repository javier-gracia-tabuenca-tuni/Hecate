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

## Method

`BENCHMARK/task_type_experiment.py`: for the 611 queries of benchmark sets A (411 curated: lay terms, eponyms,
abbreviations, misspellings) and C (200 perturbed concept names), the candidate pool is the expected concept plus the
top 20 concepts each system returned (14,934 names). Each setting re-embeds queries and candidates and re-ranks them.
This compares settings on the real near misses, for a few cents. It doesn't search the full 8M index.

Scores are MRR (mean reciprocal rank; Hit@1 in brackets). Each set A category has 94–108 queries; a paired bootstrap
95% CI on a difference of MRR is about ±0.03 for all of set A and about ±0.06 per category. The first version of this
comparison used 58 set A queries (`BENCHMARK/results/archive/task_types_58A/`); the conclusions held, the numbers are
lower because the new queries are harder.

## Task type comparison (gemini-embedding-001, 768 dims)

| Query → stored task type | A (all) | Abbrev. | Eponyms | Lay terms | Misspell. | C |
|---|---|---|---|---|---|---|
| `RETRIEVAL_QUERY` → `RETRIEVAL_DOCUMENT` (previous setup, asymmetric) | 0.531 (0.38) | 0.436 | 0.512 | 0.359 | 0.814 | 0.974 |
| **`RETRIEVAL_DOCUMENT` both (symmetric) — selected** | 0.585 (0.45) | 0.421 | 0.546 | **0.528** | 0.836 | 0.987 |
| `SEMANTIC_SIMILARITY` both | 0.577 (0.44) | 0.376 | 0.547 | 0.510 | **0.866** | **0.989** |
| `CLASSIFICATION` both | **0.612 (0.48)** | **0.499** | 0.597 | 0.495 | 0.854 | 0.973 |
| `CLUSTERING` both | 0.555 (0.42) | 0.406 | **0.608** | 0.395 | 0.814 | 0.930 |
| `FACT_VERIFICATION` → `RETRIEVAL_DOCUMENT` | 0.556 (0.41) | 0.478 | 0.531 | 0.387 | 0.823 | 0.969 |
| `QUESTION_ANSWERING` → `RETRIEVAL_DOCUMENT` | 0.533 (0.38) | 0.430 | 0.521 | 0.385 | 0.794 | 0.975 |

1. **Symmetric beats asymmetric.** Embedding the query the same way as the stored names raises set A from 0.531 to
   0.585 (lay terms 0.36 → 0.53) and set C from 0.974 to 0.987. The asymmetric pair is built for "short question → long
   answer", which Hecate isn't.
2. **The symmetric types are close.** `CLASSIFICATION` both is slightly ahead on set A (+0.027, CI +0.004 to +0.051,
   mostly abbreviations) but slightly behind on set C; `SEMANTIC_SIMILARITY` both is best on misspellings and set C.
   Only `RETRIEVAL_DOCUMENT` works without re-embedding the stored names.
3. **No task type fixes abbreviations** (0.38–0.50). Those need more vocabularies as synonyms (CIEL, UK Biobank,
   MedDRA) and a fix for the concept-code lookup (see `BENCHMARK/README.md`).

## Dimension comparison (gemini-embedding-001)

| Task type | Dims | A (all) | Abbrev. | Eponyms | Lay terms | Misspell. | C |
|---|---|---|---|---|---|---|---|
| **`RETRIEVAL_DOCUMENT` both — selected** | **768** | **0.585 (0.45)** | 0.421 | 0.546 | **0.528** | 0.836 | 0.987 |
| `RETRIEVAL_DOCUMENT` both | 1024 | 0.580 (0.45) | 0.418 | 0.540 | 0.524 | 0.831 | 0.987 |
| `RETRIEVAL_DOCUMENT` both | 1536 | 0.580 (0.45) | 0.421 | 0.543 | 0.525 | 0.823 | 0.987 |
| `RETRIEVAL_DOCUMENT` both | 3072 | 0.579 (0.45) | 0.415 | 0.540 | 0.524 | 0.829 | 0.987 |
| `RETRIEVAL_QUERY` → `RETRIEVAL_DOCUMENT` | 768 | 0.531 (0.38) | **0.436** | 0.512 | 0.359 | 0.814 | 0.974 |
| `RETRIEVAL_QUERY` → `RETRIEVAL_DOCUMENT` | 3072 | 0.521 (0.37) | 0.421 | 0.510 | 0.349 | 0.803 | 0.975 |
| `SEMANTIC_SIMILARITY` both | 768 | 0.577 (0.44) | 0.376 | 0.547 | 0.510 | **0.866** | **0.989** |
| `SEMANTIC_SIMILARITY` both | 3072 | 0.578 (0.44) | 0.376 | **0.549** | 0.514 | **0.866** | **0.989** |

1. **Dimensions don't matter.** For each task type, 768, 1024, 1536 and 3072 give the same results (within 0.01) and
   the same Hit@1; the same holds for gemini-embedding-2 (below). Going higher would cost a rebuild (~4 h, ~€20) and
   1.3–4× the RAM (int8 vectors: ~6 GB at 768, ~8 GB at 1024, ~24 GB at 3072) for no gain.
2. **What matters is the task type** (symmetric vs asymmetric), not the size.

## Model comparison: gemini-embedding-2

gemini-embedding-2 has no `task_type` field; the task goes into the text as a prefix (Google's formats:
`task: search result | query: …` for queries, `title: none | text: …` for documents, `task: sentence similarity |
query: …` etc. for symmetric tasks). On Vertex AI it is served only from the `eu` and `global` endpoints (not
europe-west1), one text per request.

| Model, query → stored text (768 dims) | A (all) | Abbrev. | Eponyms | Lay terms | Misspell. | C |
|---|---|---|---|---|---|---|
| **001 `RETRIEVAL_DOCUMENT` both — current** | 0.585 (0.45) | 0.421 | 0.546 | 0.528 | 0.836 | **0.987** |
| 001 `CLASSIFICATION` both | 0.612 (0.48) | 0.499 | 0.597 | 0.495 | 0.854 | 0.973 |
| 2: `task: search result` → `title: none \| text:` (Google's search recipe) | 0.556 (0.41) | 0.343 | 0.581 | 0.473 | 0.826 | 0.979 |
| 2: `title: none \| text:` both | 0.585 (0.44) | 0.386 | 0.599 | 0.512 | 0.841 | 0.983 |
| 2: `task: sentence similarity` both | **0.671 (0.53)** | **0.590** | 0.675 | **0.569** | 0.852 | 0.982 |
| 2: `task: classification` both | 0.643 (0.50) | 0.476 | **0.686** | 0.544 | **0.869** | 0.940 |
| 2: `task: clustering` both | 0.596 (0.45) | 0.463 | 0.596 | 0.505 | 0.819 | 0.913 |
| 2: no prefix | 0.546 (0.40) | 0.456 | 0.583 | 0.366 | 0.783 | 0.959 |

At 3072 dims: search result → document 0.560 / C 0.977, document format both 0.587 / C 0.985 (same as 768).

Paired difference vs the current setting (MRR, 95% bootstrap CI; Hit@1 wins new / current):

| Set | 2: `sentence similarity` both | 2: `classification` both |
|---|---|---|
| A (all) | **+0.087** (+0.058 to +0.116); 52 / 21 | +0.059 (+0.029 to +0.090); 50 / 31 |
| abbreviations | **+0.169** (+0.107 to +0.233); 19 / 4 | +0.055 (−0.017 to +0.129); 14 / 15 |
| eponyms | **+0.128** (+0.063 to +0.196); 16 / 4 | +0.140 (+0.073 to +0.208); 18 / 3 |
| lay terms | +0.041 (−0.013 to +0.097); 11 / 9 | +0.016 (−0.045 to +0.079); 11 / 12 |
| misspellings | +0.016 (−0.022 to +0.058); 6 / 4 | +0.034 (−0.002 to +0.074); 7 / 1 |
| C | −0.005 (−0.018 to +0.007); 2 / 4 | −0.047 (−0.074 to −0.021); 3 / 17 |

1. **gemini-embedding-2 with `task: sentence similarity` on both sides is clearly better on set A** (+0.087, significant),
   from abbreviations (+0.17) and eponyms (+0.13), with no loss on set C. It is the first setting that moves
   abbreviations.
2. **Google's search recipe is worse than our current setup** (A 0.556), as with gemini-embedding-001: the asymmetric
   query/document formats don't suit short label-to-label matching. Google says `sentence similarity` is "not intended
   for retrieval", but Hecate's retrieval is label similarity.
3. `classification` both is second (eponyms best) but loses on set C (−0.047).
4. **Caveat:** the candidate pool comes from gemini-embedding-001 and Pantheon's (OpenAI) results, not from
   gemini-embedding-2's. In the full 8M index gemini-embedding-2 may meet other near misses, so the real gain may be
   smaller. Only a full rebuild and benchmark run would confirm it.

**What switching would take:** a full rebuild of both collections (8.03M texts) with the `task: sentence similarity |
query: ` prefix, since the vector space differs from gemini-embedding-001. One text per request (~125 texts/s measured
from one client, so ~18 h unless the quota allows more parallelism, or the Batch API at half price). Price: $0.20 per
1M tokens on the Gemini API (Vertex AI price not verified), about €26 at our token count (vs €19.38 for
gemini-embedding-001). The API would embed queries with the same prefix through the `eu` endpoint.

## Decision

**Current: embed queries with `RETRIEVAL_DOCUMENT`** (symmetric), keeping the stored names (`RETRIEVAL_DOCUMENT`, 768 dims) as
they are. It's the best or tied-best setting and needs no rebuild: only the API's query task type changes
(`EMBEDDING_QUERY_TASK_TYPE`, default `RETRIEVAL_DOCUMENT`). The full-index benchmark result with this setting is in
`BENCHMARK/README.md`.

**Confirmed on the full index** (benchmark run 2 on the first 608 queries, `BENCHMARK/results/archive/runs_comparison_608q.md`): set A 0.677 → 0.732
(eponyms 0.622 → 0.769, misspellings 0.876 → 0.967, lay terms 0.691 → 0.752), set C 0.969 → 0.987 (now slightly
ahead of pantheon's 0.978). Abbreviations dropped slightly (0.511 → 0.444); they depend on vocabulary coverage and
the concept-code lookup, not the embedding.

Not worth doing: a gemini-embedding-001 rebuild with `SEMANTIC_SIMILARITY` or `CLASSIFICATION` (small or mixed gain),
or more dimensions.

**Candidate next step: rebuild with gemini-embedding-2, `task: sentence similarity` on both sides, 768 dims.** It is the
only setting with a clear gain on set A (+0.087 on the hard candidates). Confirm with the full benchmark after the
rebuild; it does not replace the concept-code lookup fix or the extra vocabularies, which address the abbreviation
gap to Pantheon directly.
