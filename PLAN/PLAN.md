# PLAN: Hecate with FinOMOP vocabularies

## Goal

This repo is a fork of [OHDSI/Hecate](https://github.com/OHDSI/Hecate/). The aim is to:

- run Hecate as **one Docker image** (Postgres + Qdrant + API + UI), with the data precomputed separately in `DATA/` and mounted
- switch the embedding model to Google Vertex AI `gemini-embedding-001` at 768 dims (see `embedingComparison.md`)
- embed a new OMOP vocabulary, **FinOMOP**, which adds Finnish custom concepts and Finnish names
- swap in FinnGen record counts

Done means: the Hecate API and UI run in Docker on the GCP VM and return the local Finnish codes (concept_id > 2,000,000,000), including results for Finnish queries.

## Settings

| | |
|---|---|
| GCP project | `atlas-development-270609` |
| VM | `hecate-embedding`, `europe-west1-b`, n2-standard-4 (4 vCPU, 15 GB RAM), 291 GB disk with 241 GB free. Already RUNNING. SSH key: `~/.ssh/gcp_hecate_nopass`, on this VM only (use plain `ssh`, see Decisions made). |
| VM current state | The old Hecate is still running there (`hecate-api`, `qdrant`, `hecate-db`, up 5 months). Old collections sit in `~/build_collections/collections` (26 GB). A `duckdb` CLI is in `~`. |
| Artifact Registry | `europe-west1-docker.pkg.dev/atlas-development-270609/hecate` (one `hecate` image from now on) |
| Embedding model | **`gemini-embedding-001`**, Vertex AI `europe-west1`, `outputDimensionality=768`. Documents use `RETRIEVAL_DOCUMENT`, queries use `RETRIEVAL_QUERY`. API reference: https://docs.cloud.google.com/gemini-enterprise-agent-platform/reference/models/text-embeddings-api |
| Vocabulary | `DATA/Vocabulary/FinOMOP_vocabularies.zip` + `PHOEBE.csv`, from the [FinOMOP_vocabularies release](https://github.com/FinOMOP/FinOMOP_vocabularies/releases/tag/untagged-6290665f53fd23d1fef5) |

All of these are in `DATA/data.yaml`.

## Folder layout (done)

The data is generated separately from the code and the image. `DATA/` holds the generation scripts and their outputs.
The single image only contains code, and mounts the outputs at runtime (mounted rather than baked in, for faster
iteration during development).

```
Hecate/
├── api/  autocomplete/  mcp/  ui/        # original Hecate code
├── Dockerfile                             # ONE image: Postgres 17 + Qdrant 1.18 + API + UI (nginx), run by supervisord
├── docker/                                # entrypoint.sh (first start: restore the dump), start_api.sh, supervisord.conf, nginx.conf
├── docker-compose.yml                     # one service; mounts the DATA outputs, the GCP key, and a volume for the restored DB
├── PLAN/
└── DATA/                                  # every folder has a README.md; every output has README.md (stats) + log.txt
    ├── README.md, data.yaml               # overview; all settings
    ├── Vocabulary/                        # FinOMOP_vocabularies.zip (gitignored)
    ├── Cooccurrence/                      # PHOEBE.csv (gitignored)
    ├── xCopyToPostgres/
    │   ├── generate_postgres_db/          # generate_postgres_db.sh, load_csv.sh, 01–03 SQL
    │   └── output_postgres_db/            # hecate.pgdump          → /data/postgres_db
    ├── Embeddings/
    │   ├── 2_GenerateEmbeddings/           # build_collections.py, build.sh, VM_SETUP.md ...
    │   └── 3_OutputEmbeddings/             # qdrant_storage/, all_pairs.txt, validation_report.txt → /data/embeddings
    └── Counts/
        ├── build_counts/                  # build_concept_counts.R
        └── record_counts/                 # ConceptRecordCounts.json (+ .tsv) → /data/counts
```

Removed: `postgres/`, `qdrant/` (the separate images), `build.sh`, `run.sh`, `stop.sh`, `cleanup.sh`, `DOCKER_SETUP.md`,
`deploy_in_gcp/run.sh`, `extract_distances/`, `test.parquet`, and the old OHDSI vocab_27_feb_2026 CSVs (`postgres/data/`;
its `PHOEBE.csv` was kept in `DATA/Vocabulary/`).

## Vocabulary check (done)

I checked `FinOMOP_vocabularies.zip` directly:

- **Files:** CONCEPT, CONCEPT_ANCESTOR, CONCEPT_CLASS, CONCEPT_RELATIONSHIP, CONCEPT_SYNONYM, DOMAIN, DRUG_STRENGTH, RELATIONSHIP, VOCABULARY. Tab-separated, 5.6 GB uncompressed.
  - ⚠️ **There is no PHOEBE.csv.** It is reused from the old OHDSI setup: `DATA/Cooccurrence/PHOEBE.csv`. It only covers standard OHDSI concepts, so it doesn't change anything for the Finnish codes.
- **Custom concepts with concept_id > 2,000,000,000: 114,541.** IDs run from 2,000,000,000 to 2,002,600,109, which still fits Postgres `INTEGER` and Rust `i32`. All of them are non-standard (`standard_concept` is empty), so they reach standard concepts through "Maps to".
- **Finnish synonyms:** 47,381 synonym rows (language `4181730` = Finnish) are attached to custom concepts, one per concept. That covers **41% of the custom concepts, not "most"**. Coverage by vocabulary:

  | Finnish synonyms | Vocabularies |
  |---|---|
  | ~90–100% | NCSPfi, ICD10fi, ICD9fi, ICD8fi, LABfi (+ HUS/TMP/TKU), ICPC, FHL, SPAT, REIMB, HPN, ProfessionalCode, MEDSPECfi, HPO; FGVisitType 81% |
  | 19% | LABfi_ALL (23,245 concepts) |
  | **0%** | **SNOMED2fi (22,629), VNRfi (21,096)**, MICROBEfi (+ TKU), UNITfi |

  Example rows: `2001600256 Lorlatinibi`, `2000300562 Leishmaniatauti, Mucocutanea`.
- SNOMED2fi and VNRfi have no Finnish synonyms. Unless their `concept_name` is already in Finnish, those concepts can only be found by their English names. I need to check this in step 2.

## Steps

1. ✅ **Reorganise folders** (layout above) and write `DATA/data.yaml`.
2. ✅ **Single Docker image** (`Dockerfile`, `docker/`, `docker-compose.yml`), with the data mounted. Built on the VM; the first-start Postgres restore was tested (≈10 min, into the `hecate_hecate-pgdata` volume).
3. ✅ **Check the vocabulary further:** SNOMED2fi and VNRfi names are English (pathology terms, drug packages), so they are found by English names. 56,140 of 114,541 custom concepts have "Maps to".
   - the language of `concept_name` in SNOMED2fi and VNRfi
   - whether the custom concepts have "Maps to" rows (the postgres_db stats report this too)
4. ✅ **Generate the Postgres database** (done on the VM: all row counts match, dump 1.1 GB; stats in `DATA/xCopyToPostgres/output_postgres_db/README.md`): `DATA/xCopyToPostgres/generate_postgres_db/generate_postgres_db.sh`.
   - Loads the CSVs into a temporary `postgres:17` container (schema `vocab_finomop_2026_11`) and stops on any load error.
   - Checks CSV rows = database rows for every table, then dumps to `output_postgres_db/hecate.pgdump`.
   - Writes `README.md` (stats: rows per table, custom concepts and Finnish synonyms per vocabulary, "Maps to" coverage, timing, sizes) and `log.txt`.
   - Can run locally or on the VM; the dump is platform-independent.
5. ✅ **Generate the embeddings on the VM** (4.3 h, est. €19.38; stats in `DATA/Embeddings/3_OutputEmbeddings/README.md`). Full rebuild with `gemini-embedding-001`.** Running. Throughput notes: 250 names per request; Vertex AI quota is per region, so requests are spread over 9 EU regions (`embeddings.build_locations`); upserts are sent as orjson over HTTP (the Python client's serialisation was the bottleneck). ≈560 names/s.
   - `build_collections.py` reads the CSV files from the zip **directly**, using the `duckdb` Python package as an in-process CSV reader to sort and group names. No database server needed, and no dependency on step 4. It writes to Qdrant as before.
   - Change `EMBEDDING_MODEL` in `build_collections.py` and in `api/src/embeddings.rs`, and pass `outputDimensionality=768` in both. Read the settings from `DATA/data.yaml`.
   - First, a small test on a few thousand names (Finnish synonyms included): check the maximum number of texts per request (5 already works, despite the docs saying 1), the throughput, the quota and the cost.
   - Then build the `concepts` collection from concept names (~7.5M) and the `synonyms` collection (~3.6M rows, Finnish ones included).
   - Build into a new Qdrant storage folder. Keep the old 26 GB collections and the running old Hecate until the new one is verified.
   - Export `all_pairs.txt`. Write `3_OutputEmbeddings/README.md` (stats: points per collection, texts embedded, batches/requests, time, errors and retries, storage size) and `log.txt`.
5b. ✅ **Rename the `meddra` collection to `concepts`** (the original Hecate name was misleading: it holds all concept names, not MedDRA). Code and docs already use `concepts`. The running build still writes `meddra`, so after it finishes: snapshot `meddra`, recover it as `concepts`, delete `meddra`, rename `build_stats_meddra.json`, then re-run the validation so the report and README use the new name.
6. ✅ **Validate the embeddings against the input tables** (all 13 checks pass; the only gap is 406,016 retired UK drug concepts under one truncated name). Write `2_GenerateEmbeddings/validate_collections.py`, which saves `3_OutputEmbeddings/validation_report.txt`. Each check must match exactly:
   - `concepts`: number of points = number of distinct `concept_name` in CONCEPT.csv.
   - `concepts`: distinct `concept_id`s across all point payloads = number of rows in CONCEPT.csv (same set of IDs).
   - `synonyms`: number of points = number of distinct `concept_synonym_name` (rows whose concept exists in CONCEPT.csv).
   - `synonyms`: number of (synonym name, concept_id) pairs in payloads = number of such rows in CONCEPT_SYNONYM.csv.
   - Custom concepts: all 114,541 IDs > 2B are in `concepts`, and all 47,381 Finnish synonyms are in `synonyms`.
   - Every vector has 768 dims, and `all_pairs.txt` has one line per distinct `concepts` name.
   - Points with `concepts_truncated` (payload too large) are listed in the report. They explain any ID-count gap and must be the only cause of one.
7. ✅ **Record counts:** reuse the existing `DATA/Counts/record_counts/ConceptRecordCounts.json` (35,327 concepts, 9,722 of them custom FinOMOP concepts; stats in its README). Rebuilding them is out of scope: they come from FinnGen patient data, not from the vocabulary zip.
8. ✅ **API changes:**
   - Switch the query model to `gemini-embedding-001` at 768 dims (`api/src/embeddings.rs`).
   - **Make `/api/search` also search the `synonyms` collection.** Right now only `/api/search_standard` does. The UI and MCP server call `/api/search`, which searches only `concepts`, so the Finnish synonyms would never show up in the UI. Merge the two result lists the way `search_standard` does, but without mapping to standard concepts.
9. ✅ **Run on the VM and test** (2026-11-27). The new `hecate` container serves ports 8000/8080; the old `hecate-api`, `qdrant`, `hecate-db` containers are stopped, not removed (`docker start` brings them back). Fix needed on the way: the API now reads both record-count formats (`{"id": n}` and `{"id": {"n", "n_patients"}}`). Results:
   - `/api/search?q=Lorlatinibi` → FinOMOP REIMB 2001600256 first, then RxNorm lorlatinib.
   - `päänsärky` → ICD10fi R51.80 / ICPC N01, then SNOMED Headache. `keuhkokuume`, `sydäninfarkti`, `Leishmaniatauti, Mucocutanea` → Finnish custom concepts first.
   - `/api/search_standard?q=Lorlatinibi` → RxNorm lorlatinib (standard).
   - ICD10fi R51.80 relationships: "Is a" / maps to SNOMED Headache. Custom concepts show record counts (e.g. FGVisitType PRIM_OUT-R10-T11: 10,728,667).
   - UI on :8000 returns 200 and proxies `/api`.
   Original list:
   - Copy the `DATA` outputs to the VM, build the image there (native amd64), `docker compose up -d`.
   - Search in Finnish: `Lorlatinibi`, `Leishmaniatauti`, `päänsärky`.
   - Look up custom IDs directly (e.g. `2001600256`).
   - Check `/api/search_standard` maps them to standard concepts.
   - Check the UI through the SSH tunnel.
   - Then stop the old Hecate containers on the VM.
10. ✅ **Update the docs:** root `README.md` (how to run), `VM_SETUP.md`, `api/LOCAL_INSTALL.md`.

## Access check (2026-11-27)

| Needed for | Status |
|---|---|
| gcloud login (`javier.gracia-tabuenca@finngen.fi`, project atlas-development-270609) | ✅ |
| Application Default Credentials | ✅ |
| Service-account key `/Users/javier/keys/atlas-development-270609-410deaacc58b.json` | ✅ exists |
| Vertex AI `text-multilingual-embedding-002` from here | ✅ test call returned 768 dims |
| Vertex AI `gemini-embedding-001` with `outputDimensionality=768` | ✅ returned 768 dims; **5 texts in one request worked** (`:predict` endpoint) |
| See VM `hecate-embedding` | ✅ RUNNING, 34.22.130.4 |
| SSH into the VM | ✅ with the new key `~/.ssh/gcp_hecate_nopass` (ed25519, no passphrase). The old `gcp_hecate` key's passphrase is lost. |
| Artifact Registry `hecate` (list images) | ✅ `api:latest` from 2026-05-21; push not tested yet |
| Local Docker (buildx, linux/amd64 available) | ✅ |
| R plus FinnGenUtilsR, dplyr, jsonlite | ✅ load |
| `bq` on atlas-development | ✅ lists datasets |
| FinnGen BigQuery | Not needed: the existing counts are reused |
| Local `cargo` | ❌ not installed. Not needed: Rust builds run inside Docker. |

## Decisions made

- **Model:** `gemini-embedding-001` at 768 dims.
- **Full rebuild:** required, because the model changes.
- **Embedding source:** the vocabulary CSVs, read directly (in-process `duckdb`). No Postgres needed for the build.
- **Counts:** reuse the existing `ConceptRecordCounts.json`, with no BigQuery and no rebuild.
- **One image, data mounted:** Postgres + Qdrant + API + UI in one container. The DATA outputs are mounted at runtime (not baked in) during development. The Postgres dump is restored into a named volume on the first start.
- **Validation:** the collections must match the input tables exactly (step 5).
- **SSH:** new key `~/.ssh/gcp_hecate_nopass`, stored **only in the `hecate-embedding` instance metadata** (removed from project metadata on 2026-11-27).
  - Connect with plain `ssh`/`scp`, **not** `gcloud compute ssh`/`scp`. gcloud adds the key back to the project-wide metadata.
  - `ssh -i ~/.ssh/gcp_hecate_nopass -o UserKnownHostsFile=~/.ssh/google_compute_known_hosts javier@34.22.130.4`
  - The external IP is ephemeral (not a reserved address). If it changes after a VM restart, get it with `gcloud compute instances describe hecate-embedding --zone=europe-west1-b --format='value(networkInterfaces[0].accessConfigs[0].natIP)'`.

## Open questions

- None right now.
