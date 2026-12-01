# Hecate

![./ui/public/screenshot.png](./ui/public/screenshot.png)

**Hecate is a semantic search engine for the OHDSI vocabulary**

Try it out online at [https://hecate.pantheon-hds.com](https://hecate.pantheon-hds.com)

or use the API [https://hecate.pantheon-hds.com/openapi/#/](https://hecate.pantheon-hds.com/openapi/#/)

## Overview

Hecate consists of three main components:

- **hecate-ui** - React-based frontend interface for semantic search
- **hecate-api** - Rust API backend for concept data and search
- **autocomplete** - Rust autocomplete service for search suggestions

## Used by

- [Ariadne](https://ohdsi.github.io/Ariadne/) — uses the Hecate API for semantic search
- [EMA Authorized Drug Mappings](https://github.com/mi-erasmusmc/ema-authorised-to-rxnorm-mappings) - uses the Hecate API for semantic search

## This fork: FinOMOP + Docker

This fork runs Hecate on the [FinOMOP vocabularies](https://github.com/FinOMOP/FinOMOP_vocabularies) (Finnish custom
concepts and Finnish synonyms) with Vertex AI `gemini-embedding-001` embeddings, as **one Docker image**
(Postgres + Qdrant + API + UI). The data is precomputed separately in [`DATA/`](./DATA/README.md) and mounted at runtime.

1. Generate the data (see each folder's README): `DATA/xCopyToPostgres` (vocabulary dump), `DATA/Embeddings` (Qdrant
   collections), `DATA/Counts` (record counts).
2. Run:

   ```bash
   export GCP_KEY_PATH=~/gcp-key.json        # service account with Vertex AI access (query embeddings)
   docker compose up -d --build              # UI http://localhost:8000, API http://localhost:8080/api
   ```

   The first start restores the Postgres dump into the `hecate-pgdata` volume (~10 min); later starts are quick.

`/api/search` (used by the UI and MCP) searches concept names and synonyms, so Finnish names such as
`Lorlatinibi` find their concepts. Plans and notes are in [`PLAN/`](./PLAN/PLAN.md).

## Running locally (development, without Docker)

See the [API local installation guide](./api/LOCAL_INSTALL.md) for setting up PostgreSQL, Qdrant, and the required data files. Once that's done:

```bash
# API
cd api
cargo run

# Frontend
cd ui
npm install
npm run dev

# Autocomplete
cd autocomplete
cargo run
```

## MCP Server

> **The hosted MCP server has been upgraded to Streamable HTTP. SSE transport is no longer supported. If you are having trouble connecting, please refresh your MCP client installation or update your client to a version that supports Streamable HTTP. The endpoint itself remains unchanged**

An MCP (Model Context Protocol) server is available — connect directly at `https://hecate.pantheon-hds.com/mcp/sse` see [mcp/README.md](./mcp/README.md) for more details or how to run locally.
