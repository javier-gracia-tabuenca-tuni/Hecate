# Generate embeddings

Scripts to build the Qdrant vector collections for Hecate, and to set up and run them on the GCP VM
(`VM_SETUP.md`, `run_api_on_vm.sh`). Settings live in `DATA/data.yaml`.

## Collections

Two collections are created:

1. **`meddra`** - Main concept collection indexed by concept names
2. **`synonyms`** - Synonym collection indexed by concept synonym names

Both collections use **Google Gemini `text-multilingual-embedding-002`** with 768 dimensions.

## Directory Structure

```
DATA/
  data.yaml                  # Settings: GCP project, VM, model, vocabulary, paths
  input_vocabulary/          # FinOMOP_vocabularies.zip (gitignored)
  embeddings/
    generate_embeddings/     # This folder
      build_collections.py   # Main builder script
      build.sh               # Setup + run script
      requirements.txt
      config.template        # Copy to .env and fill in credentials
      VM_SETUP.md            # Create/configure the GCP VM and run the build there
    output_embeddings/       # Results (gitignored)
      qdrant_storage/        # Qdrant storage, mounted into the Hecate container
      all_pairs.txt          # Concept-name → point-id index for the API
```

## Prerequisites

- PostgreSQL database with OHDSI vocabulary loaded
- Qdrant instance running (local or remote)
- Python 3.8+
- Google API key with Gemini API enabled

## Quick Start

```bash
cd embeddings/generate_embeddings

cp config.template .env
# Edit .env — set PG_*, QDRANT_URL, GOOGLE_API_KEY

./build.sh
```

`build.sh` creates the virtualenv, installs dependencies, and runs the builder.

## Configuration

Edit `.env` (copied from `config.template`):

```bash
PG_HOST=localhost
PG_PORT=5432
PG_USER=postgres
PG_PASSWORD=your_password
PG_DBNAME=hecate
VOCAB_SCHEMA=vocab_27_feb_2026

QDRANT_URL=http://localhost:6333

# Required — get one at https://aistudio.google.com/app/apikey
GOOGLE_API_KEY=your_google_api_key
```

## Pause / Resume

Press `Ctrl+C` at any time to pause. A checkpoint is saved. Restart `./build.sh` to resume from the last checkpoint.

## After Build

Copy Qdrant storage into `../output_embeddings/qdrant_storage/` for Docker packaging:

```bash
cp -r /path/to/qdrant/storage/* ../output_embeddings/qdrant_storage/
```

Then start Hecate from the project root with `docker compose up -d --build`. It mounts `output_embeddings/`.

## Data Structure

Each point in both collections has:

- **id**: UUID (v4)
- **vector**: 768-dimensional Gemini embedding
- **payload**:
  - `concept_name`: Original concept/synonym name
  - `concept_name_lower`: Lowercased for exact matching
  - `concepts`: Array of concept objects with fields: `concept_id`, `concept_name`, `domain_id`, `vocabulary_id`, `concept_class_id`, `concept_code`, `standard_concept`, `invalid_reason`
  - `concepts_truncated` *(optional)*: `true` if concepts array was truncated due to Qdrant payload size limits

## Model

**Google `text-multilingual-embedding-002`**
- Dimensions: 768
- Multilingual support
- API: Google Generative AI (requires `GOOGLE_API_KEY`)
- Batch size: 100 texts per request (handled automatically)
- Retries: exponential backoff on API errors

## Troubleshooting

**`GOOGLE_API_KEY` missing** — script exits with error. Set it in `.env`.

**Qdrant payload too large** — handled automatically: chunks are split recursively, oversized single points have their `concepts` array halved until they fit.

**PostgreSQL connection error** — verify credentials and that the vocabulary schema exists with data loaded.

**Qdrant connection error** — verify Qdrant is running at `QDRANT_URL`.
