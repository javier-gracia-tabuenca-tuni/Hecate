# Embedding Settings Comparison (gemini-embedding-001 and gemini-embedding-2)

## Summary: empirically best settings

| Setting | Best | Evidence (set A MRR on the hard candidates, 411 queries) |
|---|---|---|
| Model | **gemini-embedding-001** (same quality as gemini-embedding-2 once a label is added; batched, EU regions, cheaper) | 0.750 vs 0.741 for gemini-embedding-2 with the same kind of label |
| Task type | **`RETRIEVAL_DOCUMENT` on both sides** (symmetric) | 0.585 vs 0.531 for the asymmetric `RETRIEVAL_QUERY` → `RETRIEVAL_DOCUMENT` |
| Dimensions | **768** (no gain from 1024, 1536 or 3072) | 0.585 / 0.580 / 0.580 / 0.579 |
| Instruction label | **`Clinical term: {text}`** on both the query and the stored text (`Medical term:` equivalent) | 0.750 vs 0.585 without a label |
| Label placement | **before the text, on both sides** | after the text 0.678; query only 0.689 (hurts misspellings) |

Together: **gemini-embedding-001, `RETRIEVAL_DOCUMENT` for stored texts and queries, 768 dims, `Clinical term: `
prepended to every text.** Set A goes from 0.585 to 0.750 (abbreviations 0.42 → 0.75); set C (perturbed names)
stays about 0.99 (re-ranking each query's hard candidates).

**Deployed and confirmed on the full index** (rebuild of 2026-11-30: 3.77 h, €22.71; benchmark run 4, 961 queries):
set A 0.647 → **0.776** (abbreviations 0.320 → 0.599, eponyms 0.650 → 0.817, lay terms 0.709 → 0.763, misspellings
0.898 → 0.925), set C 0.990. Hecate is now ahead of Pantheon on set A (0.776 vs 0.727, +0.049, 95% CI +0.021 to
+0.078). Details: `DATA/Embeddings/4_Benchmark/README.md`.

## Question

Which embedding settings work best for Hecate's job: matching a short query (a lay term,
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

`DATA/Embeddings/4_Benchmark/Code/task_type_experiment.py`: for the 611 queries of benchmark sets A (411 curated: lay terms, eponyms,
abbreviations, misspellings) and C (200 perturbed concept names), the candidate pool is the expected concept plus the
top 20 concepts each system returned (14,934 names). Each setting re-embeds queries and candidates and re-ranks them.
This compares settings on the real near misses, for a few cents. It doesn't search the full 8M index.

Scores are MRR (mean reciprocal rank; Hit@1 in brackets). Each set A category has 94–108 queries; a paired bootstrap
95% CI on a difference of MRR is about ±0.03 for all of set A and about ±0.06 per category. The first version of this
comparison used 58 set A queries (`DATA/Embeddings/4_Benchmark/Results/archive/task_types_58A/`); the conclusions held, the numbers are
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
   MedDRA) and a fix for the concept-code lookup (see `DATA/Embeddings/4_Benchmark/README.md`).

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

## Instruction-tuning

Both models are general-purpose: a short label like "PD" means Parkinson's disease, police department or pupillary
distance. Idea: prepend a domain instruction to **both** the query and the stored name, e.g. `Medical term: PD` and
`Medical term: Parkinson's disease`, so the vector is computed in the medical sense. This is the usual approach
of instruction-tuned embedding models (E5-Mistral, GTE-Qwen, NV-Embed: `Instruct: … Query: …`; INSTRUCTOR:
`Represent the medical term: …`). gemini-embedding-2's `task: … | query: …` prefix is the same mechanism, but Google
documents only its fixed task names (search result, question answering, fact checking, code retrieval,
classification, clustering, sentence similarity), with no domain tag and no statement on custom tasks.
gemini-embedding-001 only has the fixed `task_type` list, so for it the instruction is plain text prepended to the
input, which the model wasn't trained for.

Same method and candidate pool as above (768 dims; symmetric unless stated):

| Model and text format | A (all) | Abbrev. | Eponyms | Lay terms | Misspell. | C |
|---|---|---|---|---|---|---|
| 001 `RETRIEVAL_DOCUMENT`, `{text}` (current) | 0.585 (0.45) | 0.421 | 0.546 | 0.528 | 0.836 | 0.987 |
| **001 `RETRIEVAL_DOCUMENT`, `Medical term: {text}` — recommended** | **0.741 (0.59)** | 0.724 | 0.700 | 0.659 | 0.878 | 0.991 |
| 001 `RETRIEVAL_DOCUMENT`, `Medical term: {text}` on the query only (no rebuild) | 0.689 (0.53) | **0.751** | **0.787** | 0.516 | 0.716 | 0.977 |
| 2: `task: sentence similarity \| query: {text}` (best without instruction) | 0.671 (0.53) | 0.590 | 0.675 | 0.569 | 0.852 | 0.982 |
| 2: `Medical term: {text}` (no task prefix) | 0.702 (0.55) | 0.645 | 0.725 | 0.577 | 0.865 | 0.968 |
| 2: `task: sentence similarity \| query: Medical term: {text}` | **0.741 (0.59)** | 0.710 | 0.667 | **0.689** | **0.888** | 0.993 |
| 2: `task: medical term similarity \| query: {text}` (custom task) | 0.722 (0.57) | 0.694 | 0.694 | 0.648 | 0.850 | **0.995** |
| 2: `task: sentence similarity \| query: Medical concept (diagnosis, procedure, drug or abbreviation): {text}` | 0.711 (0.57) | 0.712 | 0.662 | 0.586 | 0.881 | 0.992 |

Paired difference vs the current setting (MRR, 95% bootstrap CI; Hit@1 wins new / current):

| Set | 001 + `Medical term:` both | 2: sentence similarity + `Medical term:` | 001 + `Medical term:` query only |
|---|---|---|---|
| A (all) | **+0.157** (+0.128 to +0.188); 67 / 9 | +0.156 (+0.125 to +0.188); 70 / 12 | +0.104 (+0.064 to +0.144); 80 / 48 |
| abbreviations | +0.303 (+0.227 to +0.378); 31 / 5 | +0.289 (+0.220 to +0.363); 29 / 3 | **+0.330** (+0.252 to +0.411); 36 / 4 |
| eponyms | +0.154 (+0.093 to +0.220); 15 / 2 | +0.121 (+0.049 to +0.193); 14 / 7 | **+0.241** (+0.167 to +0.319); 28 / 2 |
| lay terms | +0.131 (+0.083 to +0.185); 14 / 1 | **+0.161** (+0.104 to +0.221); 20 / 2 | −0.012 (−0.073 to +0.048); 9 / 13 |
| misspellings | +0.043 (+0.013 to +0.077); 7 / 1 | **+0.053** (+0.023 to +0.090); 7 / 0 | −0.120 (−0.182 to −0.056); 7 / 29 |
| C | +0.005 (−0.001 to +0.012); 2 / 0 | +0.006 (−0.007 to +0.018); 4 / 2 | −0.010 (−0.026 to +0.006); 2 / 6 |

1. **The `Medical term:` prefix is the largest gain of any setting tested:** set A 0.585 → 0.741 with
   gemini-embedding-001, abbreviations 0.42 → 0.72. It improves every category and doesn't hurt set C. Hit@1 changes
   go 67 better vs 9 worse.
2. **With the instruction, the model doesn't matter.** gemini-embedding-001 + `Medical term:` and gemini-embedding-2 +
   sentence similarity + `Medical term:` are equal on set A (difference −0.001, CI −0.021 to +0.020). Most of
   gemini-embedding-2's earlier advantage came from the domain context, not the model.
3. **Short and simple works best.** A longer instruction (`Medical concept (diagnosis, procedure, drug or
   abbreviation):`) or a custom task name is a bit worse than `Medical term:`.
4. **Query only is a trade-off, not a fix.** Without a rebuild, prefixing just the query helps abbreviations and
   eponyms the most (+0.33, +0.24) but breaks misspellings (−0.12): the query and stored texts no longer look alike.
5. **Caveat (as above):** this re-ranks a fixed candidate pool. In the full 8M index the prefixed vectors may meet
   other near misses. Confirm with a rebuild and a full benchmark run.

### Which label?

`Medical term:` was a first guess, so 15 labels were compared with gemini-embedding-001 (`RETRIEVAL_DOCUMENT` both,
768 dims, same label on both sides), sorted by set A:

| Label (`{text}` = the term) | A (all) | Abbrev. | Eponyms | Lay terms | Misspell. | C | A vs `Medical term:` (95% CI) |
|---|---|---|---|---|---|---|---|
| `Clinical term: {text}` | **0.750 (0.61)** | 0.749 | **0.723** | 0.649 | 0.878 | 0.989 | +0.009 (−0.005 to +0.022) |
| `Medical term: {text}` | 0.741 (0.59) | 0.724 | 0.700 | **0.659** | 0.878 | 0.991 | – |
| `Clinical concept: {text}` | 0.727 (0.57) | **0.772** | 0.709 | 0.555 | 0.876 | 0.986 | −0.014 (−0.033 to +0.003) |
| `Medical terminology: {text}` | 0.719 (0.57) | 0.719 | 0.694 | 0.578 | 0.884 | **0.995** | −0.023 (−0.038 to −0.008) |
| `Medical term (may be an abbreviation, synonym or misspelling): {text}` | 0.717 (0.57) | 0.704 | 0.670 | 0.612 | 0.878 | 0.993 | −0.024 (−0.041 to −0.008) |
| `Medical concept: {text}` | 0.710 (0.56) | 0.716 | 0.685 | 0.551 | 0.887 | **0.995** | −0.031 (−0.049 to −0.016) |
| `Diagnosis: {text}` | 0.710 (0.57) | 0.758 | 0.710 | 0.521 | 0.856 | 0.989 | −0.031 (−0.052 to −0.011) |
| `In medicine, {text}` | 0.708 (0.56) | 0.719 | 0.654 | 0.577 | 0.880 | 0.988 | −0.033 (−0.052 to −0.015) |
| `SNOMED CT term: {text}` | 0.703 (0.55) | 0.638 | 0.668 | 0.607 | **0.895** | 0.993 | −0.038 (−0.057 to −0.020) |
| `Medical: {text}` | 0.693 (0.55) | 0.674 | 0.682 | 0.545 | 0.873 | 0.983 | −0.048 (−0.070 to −0.027) |
| `Medical condition, procedure, drug or measurement: {text}` | 0.692 (0.55) | 0.709 | 0.679 | 0.519 | 0.864 | 0.988 | −0.049 (−0.067 to −0.031) |
| `Medicine: {text}` | 0.692 (0.55) | 0.696 | 0.689 | 0.510 | 0.875 | 0.985 | −0.049 (−0.071 to −0.028) |
| `{text} (medical term)` | 0.678 (0.52) | 0.726 | 0.682 | 0.499 | 0.811 | 0.986 | −0.063 (−0.085 to −0.041) |
| `Healthcare: {text}` | 0.635 (0.50) | 0.555 | 0.600 | 0.514 | 0.868 | 0.984 | −0.106 (−0.131 to −0.082) |
| `OMOP concept: {text}` | 0.630 (0.50) | 0.587 | 0.639 | 0.438 | 0.859 | 0.982 | −0.111 (−0.138 to −0.087) |

1. **`Clinical term:` and `Medical term:` are tied for best** (difference +0.009, CI −0.005 to +0.022). Every
   other label is significantly worse on set A.
2. **"term" works better than "concept"** ("Medical concept" −0.031, "Clinical concept" −0.014), and short beats
   long: listing domains or warning about abbreviations and misspellings both make it worse.
3. **Vocabulary names hurt:** "OMOP concept" and "Healthcare" are the worst (≈ −0.11), "SNOMED CT term" −0.038. The
   model knows little about "OMOP", and the label then adds noise rather than domain context.
4. **The label must come first:** `{text} (medical term)` is −0.063.
5. `Diagnosis:` helps abbreviations but hurts lay terms, and would bias the drugs, procedures and measurements that
   set A doesn't test.

With 15 labels tried on the same queries, the top one is partly luck, so the top two are treated as equal.
**Selected: `Clinical term: `**, nominally best on set A, Hit@1 (0.61), abbreviations and eponyms. `Medical term:` is
an equally good alternative (better on lay terms).

**Cost of adopting it:** a full rebuild with gemini-embedding-001 and `Clinical term: ` prepended to every name and
synonym (and to queries in the API). It uses the existing pipeline: 250 texts per request, the EU regions, about 4 h.
Cost is about €20–25: the 3 extra tokens per text add roughly 20–30% to the €19.38 of the first build. No model
change and no new endpoint are needed.

## Decision

**Current: embed queries with `RETRIEVAL_DOCUMENT`** (symmetric), keeping the stored names (`RETRIEVAL_DOCUMENT`, 768 dims) as
they are. It's the best or tied-best setting and needs no rebuild: only the API's query task type changes
(`EMBEDDING_QUERY_TASK_TYPE`, default `RETRIEVAL_DOCUMENT`). The full-index benchmark result with this setting is in
`DATA/Embeddings/4_Benchmark/README.md`.

**Confirmed on the full index** (benchmark run 2 on the first 608 queries, `DATA/Embeddings/4_Benchmark/Results/archive/runs_comparison_608q.md`): set A 0.677 → 0.732
(eponyms 0.622 → 0.769, misspellings 0.876 → 0.967, lay terms 0.691 → 0.752), set C 0.969 → 0.987 (now slightly
ahead of pantheon's 0.978). Abbreviations dropped slightly (0.511 → 0.444); they depend on vocabulary coverage and
the concept-code lookup, not the embedding.

Not worth doing: a gemini-embedding-001 rebuild with `SEMANTIC_SIMILARITY` or `CLASSIFICATION` (small or mixed gain),
or more dimensions.

**Adopted (2026-11-30): gemini-embedding-001, `RETRIEVAL_DOCUMENT` on both sides, 768 dims, and `Clinical term: `
prepended to every stored text and every query** (see Instruction-tuning; `embeddings.text_prefix` in
`DATA/data.yaml`, `EMBEDDING_TEXT_PREFIX` in the API). Confirmed by the full benchmark (set A 0.647 → 0.776). It
doesn't replace the concept-code lookup fix or the extra vocabularies (CIEL, UK Biobank), which address the remaining
abbreviation losses.
