# Benchmark: our Hecate vs hecate.pantheon-hds.com

## Folders

| Path | Contents |
|---|---|
| [`Code/`](Code/) | `build_queries.py` (builds the query sets), `run_benchmark.py` (queries both systems), `report.py` (metrics; writes the results block below and `RESULTS.md`), `compare_runs.py`, `task_type_experiment.py` (embedding settings), and `queries/` (set A and the full query list) |
| [`Results/`](Results/) | `results.csv` and `summary.json` of the current run, `task_types.*` of the settings experiment, run logs, `archive/` (earlier runs) and `raw/` (cached API responses, gitignored) |
| [`RESULTS.md`](RESULTS.md) | Final results produced by `Code/report.py`: metrics and per-query ranks with each system's top 3 |

**Question:** for the same query, which system ranks the correct **standard** concept higher?

| | Ours | Pantheon |
|---|---|---|
| URL | VM `hecate-embedding` (`localhost:8080`) | https://hecate.pantheon-hds.com |
| Vocabulary | FinOMOP (OHDSI + Finnish custom concepts) | OHDSI (incl. MedDRA, EDI, …) |
| Embedding model | Vertex AI `gemini-embedding-001`, 768 dims, int8 + rescoring | their hosted model |
| Collections | concept names + synonyms | concept names + synonyms (original Hecate) |

Both are queried through **`/api/search_standard`** (limit 100). That endpoint maps non-standard hits to standard
concepts via "Maps to", so each system's different non-standard vocabularies still count, and only standard concepts
are ranked. This is the fair comparison; see the [UI-filter comparison](#notes) for why `/api/search` is not.

## Query sets

| Set | Queries | Target | n | Exact text in our index |
|---|---|---|---|---|
| **A. Curated** (omop-emb style) | 108 lay terms ("heart attack", "blood poisoning"), 94 eponyms ("Hashimoto's", "Lou Gehrig's"), 103 abbreviations ("COPD", "STEMI"), 106 misspellings ("pnemonia", "menengitis"). Written for this benchmark; targets resolved by name (or synonym) to standard concepts, SNOMED Condition preferred | the standard concept | 411 | 125 |
| **B. Source names** | English names of ICD10 / ICD9CM codes that have records in FinnGen, random sample | their "Maps to" standard concept(s) | 200 | all |
| **C. Perturbed names** | Names of standard concepts with FinnGen records (Condition, Procedure, Measurement, Observation), with one typo (100) or a word-order change (100). Checked to **not** exist verbatim as any name or synonym | the original concept | 200 | none |
| **D. Finnish** | Finnish synonyms of FinOMOP codes with FinnGen records, random sample | their "Maps to" standard concept(s) | 150 | all |

- **A** mirrors the omop-emb poster's categories. Its 60-query set isn't published in the omop-emb repository, so
  these queries were written for this benchmark (by Claude, the AI assistant used for this work, not by Gemini, to
  avoid favouring our Gemini embeddings), mostly for common conditions. Each expected name is resolved to a
  standard concept by exact name, or else by an exact synonym (e.g. "Chickenpox" → Varicella). 13 of 424 queries whose
  target could not be resolved were dropped. The first 58 queries (runs 1–2) are a subset.
- **B and D** are the realistic "type the code's name, get the standard concept" task. The query text exists in our
  index, so they test the full pipeline (exact match → neighbours → Maps to). Pantheon has the B source vocabularies,
  but not the Finnish synonyms of D.
- **C** is the pure semantic test: no query exists verbatim, so the embedding model does the work.

## Method

- `Code/build_queries.py` builds `Code/queries/benchmark_queries.csv` from the FinOMOP CSVs and
  `DATA/Counts/record_counts/ConceptRecordCounts.json` (seed 42).
- `Code/run_benchmark.py` calls both systems, caches raw responses in `Results/raw/` (re-runs only fetch what is
  missing), and writes `Results/results.csv`. Pantheon is queried at most once per second.
- **Rank:** concepts are ranked by their best score; equal scores share a rank (1 + number of concepts scoring
  higher). With several acceptable targets, the best one counts. Not in the top 100 → not found.
- **Scored queries:** only those whose target exists in **both** systems (checked via `/api/concepts/{id}` when a
  target is missing) and that both answered with HTTP 200.
- **Metrics:** Hit@1, Hit@5, Hit@10, MRR (0 when not found), share not found, share of exact matches (top score 1.0),
  latency p50/p95.
- **Paired comparison:** bootstrap 95% CI (2,000 resamples) of the MRR difference, exact McNemar test on Hit@1.

```bash
python Code/build_queries.py --vocab-dir <folder with CONCEPT, CONCEPT_SYNONYM, CONCEPT_RELATIONSHIP csv>   # needs duckdb
python3 Code/run_benchmark.py --ours http://localhost:8080/api      # on the VM; ~25 min (pantheon throttled)
python3 Code/report.py --ours-name ours_ct                    # updates the results below and RESULTS.md (ours_ct = raw folder of the current run)
```

## Results

Per-query details (rank and top 3 of each system): [`RESULTS.md`](RESULTS.md).

<!-- RESULTS:START (generated by report.py) -->
Scored queries: **961** of 961. Excluded 0: none.

### Retrieval

| Set | Category | n | System | Hit@1 | Hit@5 | Hit@10 | MRR | Not found | Exact match (top score 1.0) |
|---|---|---|---|---|---|---|---|---|---|
| **A. Curated (omop-emb style)** | all | 411 | ours | 0.69 | 0.90 | 0.94 | **0.776** | 0.04 | 0.29 |
|  |  |  | pantheon | 0.65 | 0.81 | 0.86 | 0.727 | 0.07 | 0.35 |
|  | abbreviation | 103 | ours | 0.46 | 0.81 | 0.84 | **0.599** | 0.12 | 0.49 |
|  |  |  | pantheon | 0.45 | 0.63 | 0.67 | 0.534 | 0.21 | 0.64 |
|  | eponym | 94 | ours | 0.74 | 0.90 | 0.96 | **0.817** | 0.02 | 0.07 |
|  |  |  | pantheon | 0.70 | 0.85 | 0.93 | 0.781 | 0.03 | 0.10 |
|  | lay | 108 | ours | 0.65 | 0.92 | 0.99 | **0.763** | 0.01 | 0.56 |
|  |  |  | pantheon | 0.56 | 0.79 | 0.86 | 0.666 | 0.01 | 0.65 |
|  | misspelling | 106 | ours | 0.90 | 0.97 | 0.98 | 0.925 | 0.00 | 0.03 |
|  |  |  | pantheon | 0.90 | 0.98 | 0.98 | **0.928** | 0.01 | 0.00 |
| **B. ICD10/ICD9CM names → standard** | all | 200 | ours | 1.00 | 1.00 | 1.00 | 1.000 | 0.00 | 1.00 |
|  |  |  | pantheon | 1.00 | 1.00 | 1.00 | 1.000 | 0.00 | 1.00 |
| **C. Perturbed standard names** | all | 200 | ours | 0.98 | 0.99 | 1.00 | **0.990** | 0.00 | 0.00 |
|  |  |  | pantheon | 0.96 | 0.99 | 1.00 | 0.978 | 0.00 | 0.02 |
|  | typo | 100 | ours | 0.99 | 1.00 | 1.00 | 0.995 | 0.00 | 0.00 |
|  |  |  | pantheon | 0.99 | 1.00 | 1.00 | 0.995 | 0.00 | 0.00 |
|  | word_order | 100 | ours | 0.98 | 0.99 | 1.00 | **0.985** | 0.00 | 0.00 |
|  |  |  | pantheon | 0.93 | 0.99 | 1.00 | 0.961 | 0.00 | 0.04 |
| **D. Finnish synonyms → standard** | all | 150 | ours | 1.00 | 1.00 | 1.00 | **1.000** | 0.00 | 1.00 |
|  |  |  | pantheon | 0.20 | 0.43 | 0.53 | 0.304 | 0.29 | 0.00 |

### Paired comparison

| Set | n | MRR ours − pantheon (95% CI) | Hit@1 only ours / only pantheon | McNemar p |
|---|---|---|---|---|
| A. Curated (omop-emb style) | 411 | +0.049 (+0.021 to +0.078) | 43 / 29 | 0.125 |
| B. ICD10/ICD9CM names → standard | 200 | +0.000 (+0.000 to +0.000) | 0 / 0 | 1 |
| C. Perturbed standard names | 200 | +0.012 (-0.008 to +0.031) | 8 / 3 | 0.227 |
| D. Finnish synonyms → standard | 150 | +0.696 (+0.630 to +0.757) | 120 / 0 | 1.5e-36 |

### Latency (`/api/search_standard`, limit 100, as measured from the VM)

| System | p50 | p95 | max |
|---|---|---|---|
| ours | 1.06 s | 1.67 s | 2.34 s |
| pantheon | 0.31 s | 1.27 s | 10.98 s |
<!-- RESULTS:END -->

## Analysis (run 4, 2026-12-01: 961 queries, `Clinical term:` label, symmetric `RETRIEVAL_DOCUMENT`)

| Set | Result |
|---|---|
| **B. ICD10/ICD9CM names** | Tie: both 1.000. The source name is an exact match in both, and "Maps to" gives the standard concept. |
| **C. Perturbed names** | Tie: MRR 0.990 vs 0.978, difference not significant (p = 0.23). |
| **D. Finnish** | Ours: MRR 1.000 vs 0.304. Pantheon doesn't have the Finnish synonyms; expected by design. |
| **A. Curated** | **Ours better: MRR 0.776 vs 0.727** (+0.049, 95% CI +0.021 to +0.078; Hit@1 wins 43 vs 29). Ours is ahead on abbreviations (0.599 vs 0.534), eponyms (0.817 vs 0.781) and lay terms (0.763 vs 0.666); misspellings tie (0.925 vs 0.928). |

The `Clinical term:` label (see [`../1_Research/embeddingSettingComparison.md`](../1_Research/embeddingSettingComparison.md)) turned set A from −0.080 behind Pantheon (run 3)
into +0.049 ahead, without adding vocabularies. Eponyms not found in our top 100 fell from 20 to 2.

What still loses:

1. **Our concept-code and exact-name lookup hijacks abbreviations.** In 47 of the 56 abbreviations where our target isn't
   first, another concept scores 1.0 because it has the abbreviation as its code or name ("CHF" → Swiss franc, "PD" →
   the "Pd" regimen, "MI", "PE", "AF", "RA" …). This is now the main remaining loss.
2. **Pantheon loads vocabularies we don't** (MedDRA, CIEL, UK Biobank); their abbreviations and alternative names act
   as synonyms there. Adding CIEL and UK Biobank (no licence needed) would give us the same.

**Latency:** ours p50 1.5 s vs Pantheon 0.3 s for `/api/search_standard`, which maps every hit to standard concepts
through Postgres and reads full-precision vectors from disk for the rescore. See [`../1_Research/embedingServiceComparison.md`](../1_Research/embedingServiceComparison.md).

**Possible improvements:**
- Don't let a concept-code match replace the semantic search. Add code matches as extra results, or only use the
  lookup when the query looks like a code (digits or dots) or for specific source vocabularies.
- Add vocabularies with abbreviations and lay terms to the Athena download (MedDRA needs a licence; CIEL and UK
  Biobank don't). They are re-embedded by the build as new names and synonyms.
- Re-run set A after these changes; add ablations (names only vs names + synonyms, rescore on/off).

## Runs 3 and 4 (961 queries): the `Clinical term:` label

Run 3 is the expanded set without a label (symmetric `RETRIEVAL_DOCUMENT` queries); run 4 is the full rebuild with
`Clinical term: ` prepended to every stored name, synonym and query. Pantheon's responses are the same cached ones.
Full comparison: [`Results/archive/runs_comparison_961q.md`](Results/archive/runs_comparison_961q.md).

| Set | ours run 3 (no label) | ours run 4 (`Clinical term:`) | pantheon |
|---|---|---|---|
| A. Curated (all) | 0.647 | **0.776** | 0.727 |
| &nbsp;&nbsp;abbreviations | 0.320 | **0.599** | 0.534 |
| &nbsp;&nbsp;eponyms | 0.650 | **0.817** | 0.781 |
| &nbsp;&nbsp;lay terms | 0.709 | **0.763** | 0.666 |
| &nbsp;&nbsp;misspellings | 0.898 | 0.925 | **0.928** |
| B. ICD names | **1.000** | **1.000** | **1.000** |
| C. Perturbed | 0.987 | **0.990** | 0.978 |
| D. Finnish | **1.000** | **1.000** | 0.304 |

- The re-ranking experiment predicted set A 0.585 → 0.750 on the hard candidates; the full index gives 0.647 → 0.776
  (+0.129), so the gain holds on the real 8M-name search.
- Latency p50 1.06 s (run 3: 1.31 s).

## Runs 1 and 2 (608 queries): `RETRIEVAL_QUERY` vs `RETRIEVAL_DOCUMENT` queries

Runs 1 and 2 used the first 608 queries (58 in set A); the results section above is the current setting on the expanded
set. Run 1 embedded queries as `RETRIEVAL_QUERY`; run 2 changes only the query task type
(`EMBEDDING_QUERY_TASK_TYPE=RETRIEVAL_DOCUMENT`) and reuses pantheon's cached responses. Full comparison:
[`Results/archive/runs_comparison_608q.md`](Results/archive/runs_comparison_608q.md); per-query details in
[`Results/archive/`](Results/archive/).

| Set | ours run 1 | ours run 2 (symmetric) | pantheon |
|---|---|---|---|
| A. Curated (all) | 0.677 | 0.732 | **0.880** |
| &nbsp;&nbsp;abbreviations | 0.511 | 0.444 | **0.875** |
| &nbsp;&nbsp;eponyms | 0.622 | 0.769 | **0.894** |
| &nbsp;&nbsp;lay terms | 0.691 | 0.752 | **0.754** |
| &nbsp;&nbsp;misspellings | 0.876 | 0.967 | **1.000** |
| B. ICD names | **1.000** | **1.000** | **1.000** |
| C. Perturbed | 0.969 | **0.987** | 0.978 |
| D. Finnish | **1.000** | **1.000** | 0.304 |

- **Symmetric queries help.** Set A goes from 0.677 to 0.732 (eponyms +0.15, misspellings +0.09, lay terms +0.06, now
  level with pantheon). Set C goes from 0.969 to 0.987, now slightly ahead of pantheon (not significant, p = 0.39).
- **Abbreviations get slightly worse** (0.511 → 0.444). They depend on vocabulary coverage and the concept-code
  lookup, not the embedding (see the analysis above).
- **The remaining set A gap to pantheon** (−0.148, p = 0.007) is mostly abbreviations: 13 Hit@1 wins for pantheon vs 2
  for ours, most of them from MedDRA, CIEL and UK Biobank exact matches.
- Latency p50 1.42 s (run 1: 1.52 s).

## Embedding settings experiment (task types, dimensions, gemini-embedding-2)

`Code/task_type_experiment.py` re-ranks each set A and C query's hard candidates (expected concept + top 20 of both
systems; 611 queries, 14,934 names) under each setting; results in [`Results/task_types.md`](Results/task_types.md),
summary and decision in [`../1_Research/embeddingSettingComparison.md`](../1_Research/embeddingSettingComparison.md).

- gemini-embedding-001: symmetric `RETRIEVAL_DOCUMENT` (current, A 0.585) beats the asymmetric pair (A 0.531); other
  symmetric task types are close; dimensions (768–3072) make no difference.
- **gemini-embedding-2 with the `task: sentence similarity` prefix on both sides: A 0.671** (+0.087, 95% CI +0.058 to
  +0.116; abbreviations +0.17, eponyms +0.13), set C unchanged. Google's search recipe for it (query/document
  prefixes) is worse (A 0.556). The pool comes from the other models' results, so a full rebuild is needed to confirm.
- **Instruction prefix `Medical term: {text}` on both sides: A 0.741** with gemini-embedding-001 (+0.157, CI +0.128 to
  +0.188; abbreviations 0.42 → 0.72), equal to gemini-embedding-2 with the same prefix. On the query only (no
  rebuild) it helps abbreviations and eponyms but hurts misspellings. See "Instruction-tuning" in the plan doc.

## Notes

- **Scores are not comparable between systems.** Each embedding model spreads cosine scores differently (our close
  neighbours score ~0.95, theirs ~0.8); only ranks are compared.
- **Why not `/api/search` with the "Standard" filter:** it removes non-standard concepts *after* retrieving 250
  candidates. Pantheon's candidates are often dominated by vocabularies we don't load (EDI, MedDRA), so it would be
  penalised for having more vocabularies, not for worse search.
- **Limitations:** a single run against a live public service (its version may change); set A was written by us
  (Claude), not by clinicians; targets come from OHDSI "Maps to", which is not always the only correct answer; set D favours ours by design.
- **Not yet covered:** ablations of our system (names only vs names + synonyms, rescoring on/off, previous model
  `text-multilingual-embedding-002`), and a manual relevance review of disagreements.
