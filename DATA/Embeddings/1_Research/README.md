# Research

The comparisons behind the embedding setup. Copies of the documents in `PLAN/`; they refer to the benchmark in
[`../4_Benchmark/`](../4_Benchmark/README.md).

| Document | Question | Result |
|---|---|---|
| [embedingComparison.md](embedingComparison.md) | Which embedding model suits matching short medical terms (including Finnish) to concepts? | Model comparison and references |
| [embedingServiceComparison.md](embedingServiceComparison.md) | Why were searches 2.5–5.5 s, and is Qdrant, FAISS or pgvector the better vector search service? | Qdrant kept; why |
| [embeddingSettingComparison.md](embeddingSettingComparison.md) | Which settings are best: task type, dimensions, instruction label, `gemini-embedding-001` vs `gemini-embedding-2`? | `gemini-embedding-001`, 768 dims, symmetric `RETRIEVAL_DOCUMENT`, label `Clinical term: ` on both sides. Experiment: `4_Benchmark/Code/task_type_experiment.py` |

## Design conclusions

What was decided, in short. Each row links to the part of the documents that explains it. Together, the choices
are in `DATA/data.yaml` (`embeddings:`) and the API's `EMBEDDING_*` settings.

| Design question | Decision | Why | More |
|---|---|---|---|
| **Model size** | A **large general model** (Gemini), not a small medical model (SapBERT, BioLORD) | Small models focused on medical terms may tell close terms apart better, but they lack Finnish. A large model covers broader terms, so closely related medical terms end up too close together. The instruction label fixes this (see Instruction label below). | [Large general models or small medical models?](embedingComparison.md#large-general-models-or-small-medical-models), [Conclusion](embedingComparison.md#conclusion) |
| **Which model** | **`gemini-embedding-001`**, replacing `text-multilingual-embedding-002` | Google positions it as the successor, and Finnish is explicitly supported. It gives the same quality as `gemini-embedding-2` once the instruction label is added (0.750 vs 0.741), and it is batched, available in EU regions and cheaper. | [Conclusion](embedingComparison.md#conclusion), [Model comparison: gemini-embedding-2](embeddingSettingComparison.md#model-comparison-gemini-embedding-2) |
| **What is embedded** | Concept names **and synonyms** in two collections (`concepts`, `synonyms`), including the Finnish names | Synonym vectors help every model, and Finnish queries can then match Finnish text directly instead of relying on cross-lingual ability. | [Synonyms improve results, whatever the model](embedingComparison.md#synonyms-improve-results-whatever-the-model), [Conclusion](embedingComparison.md#conclusion) |
| **Embeddings server** | Keep **Qdrant** and enable **int8 scalar quantization**, searched with rescoring (`rescore: true`, `oversampling: 2.0`) | New searches took 2.5–5.5 s because the 24.7 GB of vectors did not fit in the VM's RAM. Quantization shrinks the RAM needed, and rescoring with the original vectors keeps the scores and thresholds as before. It needs no code rewrite and no re-embedding. FAISS and pgvector would need a rewrite of the search; FAISS is only worth revisiting for a single-file or airgapped deployment. | [Options](embedingServiceComparison.md#options), [int8 scalar quantization](embedingServiceComparison.md#int8-scalar-quantization), [Decision](embedingServiceComparison.md#decision) |
| **Task type** | **`RETRIEVAL_DOCUMENT` on both sides** (symmetric) | Better than the asymmetric `RETRIEVAL_QUERY` → `RETRIEVAL_DOCUMENT` pair (0.585 vs 0.531). The other symmetric task types are close, so they are not worth a rebuild. | [Task type comparison](embeddingSettingComparison.md#task-type-comparison-gemini-embedding-001-768-dims), [Decision](embeddingSettingComparison.md#decision) |
| **Dimensions** | **768** | No gain from 1024, 1536 or 3072 (0.585 / 0.580 / 0.580 / 0.579), so the smaller vectors win. | [Dimension comparison](embeddingSettingComparison.md#dimension-comparison-gemini-embedding-001) |
| **Instruction label** | **`Clinical term: `** before the text, on both the query and the stored text | The biggest single gain: set A 0.585 → 0.750 (abbreviations 0.42 → 0.75). Before the text beats after the text (0.678), and a label on the query only (0.689) hurts misspellings. | [Instruction-tuning](embeddingSettingComparison.md#instruction-tuning), [Which label?](embeddingSettingComparison.md#which-label), [Summary](embeddingSettingComparison.md#summary-empirically-best-settings) |

**Result on the full index:** after the rebuild with these settings, set A (curated queries) went from 0.647 to 0.776,
ahead of hecate.pantheon-hds.com (0.727), and Finnish queries find the right concept where Pantheon does not. See
[`../4_Benchmark/README.md`](../4_Benchmark/README.md). What the embeddings do not fix: abbreviations that
depend on vocabularies Pantheon has and we don't (MedDRA, CIEL, UK Biobank) and the concept-code lookup.
