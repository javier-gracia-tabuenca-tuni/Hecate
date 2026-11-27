# Embedding Model Comparison

## Purpose

Hecate finds OHDSI vocabulary concepts by embedding similarity. Every concept name is embedded and stored in Qdrant. A free-text query is embedded the same way and matched against those stored vectors.

This document asks one question: **which embedding model is best for this task?** The task is matching short medical terms (concept names, synonyms, source codes in several languages, including Finnish) to the right medical concept.

Hecate currently uses Google `text-multilingual-embedding-002` (768 dims, via Vertex AI). An earlier version used OpenAI `text-embedding-3-large`.

The goal is to capture the main ideas and pointers, not to be exhaustive. See the references for more detail.

## Large general models or small medical models?

There are two families of candidates:

- **Large general models**, such as Gemini or OpenAI embeddings: trained on huge amounts of general text, which includes a lot of medical text.
- **Small medical models**, such as SapBERT or BioLORD: around 100–500M parameters, trained specifically on medical ontologies (UMLS, SNOMED).

| | Large general | Small medical |
|---|---|---|
| Pros | Broad language coverage (Finnish included). Handles free text, typos and long names well. Usually top of general benchmarks (MTEB). | Trained on exactly this task: "these two names are the same concept". Good with abbreviations, near-identical sibling concepts, drug strengths. Cheap, and can run locally or airgapped. |
| Cons | Judges similarity by topic, so it may put clinically different siblings close together (e.g. "with" vs "without complication"). Remote API only: cost, latency, no airgap. | Weaker outside English and a few European languages. Less robust to free-text or conversational queries. Older base models. |

**What is known so far:**

- Small medical models do well on concept-normalization benchmarks. BioLORD generally beats SapBERT. After fine-tuning on the target domain, the medical models perform about the same.
- Large general models lead general and multilingual benchmarks (MTEB).
- The omop-emb poster (next section) is the closest comparison found. On a small test (60 queries), mid-size general models with synonyms matched SapBERT overall. Hecate's large OpenAI model was best on lay terms. No study compares Gemini embeddings with the medical models. **For this task, the question is still open.**

## Synonyms improve results, whatever the model

The omop-emb poster (Loesch, Boyce, Kennedy) evaluates local models on OMOP Conditions. It used 60 queries: lay terms, eponyms, abbreviations and misspellings, 15 of each. It compared three ways of indexing:

- **bare:** concept names only.
- **synonym_separate:** one vector per OMOP synonym, each pointing to its concept.
- **enriched:** names and synonyms joined into one vector per concept.

| Strategy (snowflake-arctic-embed-l-v2) | MRR | lay | eponym | abbrev. | misspell. |
|---|---|---|---|---|---|
| bare | 0.50 | 0.10 | 0.67 | 0.37 | 0.86 |
| **synonym_separate** | **0.77** | 0.30 | 0.93 | 0.90 | 0.96 |
| enriched (one vector) | 0.55 | 0.15 | 0.59 | 0.71 | 0.75 |
| Hecate (API, `text-embedding-3-large`) | 0.80 | 0.68 | 0.93 | 0.73 | 0.86 |

Takeaways:

- **Separate synonym vectors raised MRR (mean reciprocal rank) for every model, by 0.12 to 0.30.** Merging synonyms into one vector per concept helped much less.
- With synonyms, the local models match or beat Hecate on abbreviations and eponyms. They lag on lay terms, where the large general model's broader knowledge seems to help.
- SapBERT was best on names alone and on lay terms, and worst on misspellings (0.31). It gained the least from synonyms, probably because its UMLS training already includes them.
- Per-model MRR, bare → with synonyms:
  - snowflake-arctic-embed-l-v2: 0.54 → 0.78
  - bge-m3: 0.42 → 0.72
  - SapBERT: 0.59 → 0.72
  - multilingual-e5-large: 0.45 → 0.70
  - modernbert-embed-base: 0.39 → 0.69
  - Qwen3-Embedding-0.6B: 0.35 → 0.57

So which text gets embedded (the synonyms) may matter as much as which model does the embedding.

**Hecate only partly does this.** `qdrant/build_collections/build_collections.py` builds a separate `synonyms` collection from every row of `concept_synonym`, in all languages. But only `/api/search_standard` searches it. `/api/search` searches only the `meddra` (concept name) collection, and that endpoint is the one the **UI and MCP server use**. So the synonyms, including the Finnish names, are currently invisible in the UI.

## Candidates

### Large general models (remote API)

| Model | Dims | Notes |
|---|---|---|
| `gemini-embedding-001` (Google) | up to 3072, can be truncated (e.g. to 768) | **Chosen for the FinOMOP rebuild, at 768 dims.** Google's large model. Replaces `text-multilingual-embedding-002` and is reported to be better. 100+ languages, Finnish included. |
| `text-multilingual-embedding-002` (Google) | 768 | Hecate model until the FinOMOP rebuild. Baseline. |
| `text-embedding-3-large` (OpenAI) | 3072 | Used by an earlier Hecate version. |

### Small medical models (can run locally)

| Model | Params | Dims | Languages | Notes |
|---|---|---|---|---|
| `SapBERT-from-PubMedBERT-fulltext` | 110M | 768 | EN | Trained on UMLS synonym pairs. Strong at matching name variants. |
| `SapBERT-UMLS-2020AB-all-lang-from-XLMR(-large)` | 278M / 560M | 768 / 1024 | Multilingual | Cross-lingual SapBERT |
| `BioLORD-2023` / `-C` | 110M | 768 | EN | Also trained on concept definitions. Beats SapBERT on concept similarity and on OMOP mapping without fine-tuning (e.g. 92.9% vs 91.2% top-1 on medications). |
| `BioLORD-2023-M` | 278M | 768 | EN, ES, FR, DE, NL, DA, SV | Multilingual version of BioLORD-2023 |

### Small general models (local, for an airgapped setup)

| Model | Params | Dims | Notes |
|---|---|---|---|
| `EmbeddingGemma-300m` / EmbeddingGemma 2 | 308M / 270M (text part) | 768, can be cut to 512/256/128 | Google's open model. 100+ languages, not medical-specific. |
| `Qwen3-Embedding-0.6B` | 600M | up to 1024 | Strong on general multilingual benchmarks, but weakest in the omop-emb poster |
| `snowflake-arctic-embed-l-v2.0` | ~570M | 1024 | Multilingual. Best local model in the omop-emb poster (MRR 0.78 with synonyms). |
| `bge-m3`, `multilingual-e5-large` | ~570M | 1024 | Multilingual. MRR around 0.70–0.72 with synonyms in the poster. |

## Conclusion

- **Decision (2026-11-27): Hecate switches to `gemini-embedding-001` at 768 dims** (`outputDimensionality=768`). Reasons:
  - Google says it replaces and outperforms `text-multilingual-embedding-002`, and Finnish is explicitly supported.
  - The FinOMOP vocabulary needs a full rebuild anyway, so switching models adds no extra re-embedding.
  - At 768 dims, the Qdrant collection size and config stay the same.
  - Risk: the docs disagree on whether it takes one text per request. A small throughput and cost test runs before the full build.
- Still unanswered: **is `gemini-embedding-001` better for this task than the small medical models (BioLORD, SapBERT)?** We need to measure it on Hecate's own data. Two possible test sets:
  - `concept_synonym`: use a synonym as the query and check whether the right concept is in the top-k.
  - FinOMOP "Maps to": use a Finnish source name as the query and check whether the mapped standard concept is in the top-k.
- **Embed the OMOP synonyms, especially the Finnish names.** The poster shows synonym vectors help every model. The FinOMOP vocabularies store Finnish names in `concept_synonym`. Load them into the vocabulary schema before building the `synonyms` collection, so Finnish queries can match Finnish text directly instead of relying on the model's cross-lingual ability. `/api/search` must also search the `synonyms` collection, or the UI won't show them. Measure with and without them.
- If an airgapped deployment is needed, the remote models are not an option. The choice is then between the medical models and EmbeddingGemma.

## References

- Google Text Embeddings API: https://docs.cloud.google.com/gemini-enterprise-agent-platform/reference/models/text-embeddings-api
- Gemini Embedding tech report: https://deepmind.google/research/publications/157741/
- Gecko (`text-embedding-005` / `text-multilingual-embedding-002`): https://arxiv.org/abs/2403.20327
- SapBERT paper: https://arxiv.org/abs/2010.11784
- SapBERT models: https://huggingface.co/cambridgeltl
- BioLORD paper: https://arxiv.org/pdf/2210.11892
- BioLORD-2023 paper: https://arxiv.org/pdf/2311.16075 (JAMIA: https://academic.oup.com/jamia/article/31/9/1844/7614965)
- BioLORD-2023 models: https://huggingface.co/FremyCompany/BioLORD-2023, https://huggingface.co/FremyCompany/BioLORD-2023-M
- Embedding models for OMOP mapping (Frontiers in Digital Health, 2026): https://www.frontiersin.org/journals/digital-health/articles/10.3389/fdgth.2026.1770903/full
- Benchmark of biomedical LMs for concept normalization (bioRxiv, 2026): https://www.biorxiv.org/content/10.64898/2026.09.19.752843v1.full
- EmbeddingGemma: https://huggingface.co/blog/embeddinggemma; EmbeddingGemma 2 model card: https://ai.google.dev/gemma/docs/embeddinggemma/model_card_2
- omop-emb poster, "An All-Purpose, Locally Deployable Embedding Layer for OMOP Vocabularies" (Loesch, Boyce, Kennedy): local copy `ObsidianWorkNotes/Vocabularies/Embbdings/embed_poster.pdf`; code https://github.com/AustralianCancerDataNetwork/omop-emb
- MTEB multilingual leaderboard overview: https://www.llmreference.com/benchmark/mteb-multilingual-v2
