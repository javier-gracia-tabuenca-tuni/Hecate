#!/usr/bin/env python3
"""
Build the Hecate Qdrant collections from the vocabulary CSVs.

  meddra    one point per distinct concept_name          (CONCEPT.csv)
  synonyms  one point per distinct concept_synonym_name  (CONCEPT_SYNONYM.csv joined to CONCEPT.csv)

Each point's payload lists every concept that has that name. Names are embedded with
Vertex AI (model and dimensions from DATA/data.yaml). The CSVs are read directly with
DuckDB (in-process), so no database server is needed.

Point ids are uuid5(collection, name), so re-running or resuming overwrites instead of
duplicating. Ctrl+C (or SIGTERM) saves a checkpoint; running again resumes after it.
Build statistics and checkpoints are saved in output_embeddings/ (build_stats_<collection>.json) and used
by validate_collections.py for the output README.

Usage:
  python build_collections.py --work-dir work [--collection meddra|synonyms|all] [--limit N]
"""

import argparse
import itertools
import json
import math
import os
import signal
import sys
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path

import duckdb
import yaml
from google import genai
from google.genai import types
from qdrant_client import QdrantClient
from qdrant_client.models import (Distance, OptimizersConfigDiff, PayloadSchemaType,
                                  PointStruct, VectorParams)

DATA_DIR = Path(__file__).resolve().parents[2]
CONFIG = yaml.safe_load(open(DATA_DIR / "data.yaml"))
EMB = CONFIG["embeddings"]
DEFAULT_OUTPUT_DIR = DATA_DIR / Path(EMB["output_qdrant_storage"]).parent

TEXTS_PER_REQUEST = 250      # Vertex AI limit per :predict call
NAMES_PER_FLUSH = 5000       # names embedded + upserted between checkpoints
UPSERT_CHUNK = 256           # points per Qdrant request
MAX_RETRIES = 8

CONCEPT_FIELDS = ["concept_id", "concept_name", "domain_id", "vocabulary_id",
                  "concept_class_id", "concept_code", "standard_concept", "invalid_reason"]


def log(msg):
    print(f"[{datetime.now().strftime('%H:%M:%S')}] {msg}", flush=True)


# ── Source data (DuckDB over the CSVs) ──────────────────────────────────────────

def open_vocabulary(work_dir: Path) -> duckdb.DuckDBPyConnection:
    con = duckdb.connect()
    con.execute(f"SET temp_directory='{work_dir / 'duckdb_tmp'}'")
    con.execute("SET memory_limit='6GB'")
    con.execute("SET threads=4")
    csv = "delim='\t', quote='', escape='', header=true"
    con.execute(f"""
        CREATE VIEW concept AS SELECT * FROM read_csv('{work_dir / 'CONCEPT.csv'}', {csv},
            columns={{'concept_id':'INTEGER','concept_name':'VARCHAR','domain_id':'VARCHAR',
                      'vocabulary_id':'VARCHAR','concept_class_id':'VARCHAR','standard_concept':'VARCHAR',
                      'concept_code':'VARCHAR','valid_start_date':'VARCHAR','valid_end_date':'VARCHAR',
                      'invalid_reason':'VARCHAR'}})""")
    con.execute(f"""
        CREATE VIEW concept_synonym AS SELECT * FROM read_csv('{work_dir / 'CONCEPT_SYNONYM.csv'}', {csv},
            columns={{'concept_id':'INTEGER','concept_synonym_name':'VARCHAR','language_concept_id':'INTEGER'}})""")
    return con


def name_rows_query(collection: str) -> str:
    """Flat (name, concept fields...) rows ordered by name; `?` = resume-after name.
    Sorting spills to disk; grouping by name happens in Python (stream_groups)."""
    fields = ", ".join(f"c.{f}" for f in CONCEPT_FIELDS)
    if collection == "meddra":
        return f"""
            SELECT c.concept_name AS name, {fields}
            FROM concept c WHERE c.concept_name > ?
            ORDER BY name, c.concept_id"""
    return f"""
        SELECT DISTINCT s.concept_synonym_name AS name, {fields}
        FROM concept_synonym s JOIN concept c ON c.concept_id = s.concept_id
        WHERE s.concept_synonym_name > ?
        ORDER BY name, c.concept_id"""


def stream_groups(result, chunk=50000):
    """Yields (name, [concept dicts]) from rows ordered by name."""
    name, group = None, []
    while rows := result.fetchmany(chunk):
        for row in rows:
            if row[0] != name:
                if name is not None:
                    yield name, group
                name, group = row[0], []
            group.append(dict(zip(CONCEPT_FIELDS, row[1:])))
    if name is not None:
        yield name, group


def count_names(con, collection: str) -> int:
    if collection == "meddra":
        return con.sql("SELECT count(DISTINCT concept_name) FROM concept").fetchone()[0]
    return con.sql("""SELECT count(DISTINCT s.concept_synonym_name) FROM concept_synonym s
                      JOIN concept c ON c.concept_id = s.concept_id""").fetchone()[0]


# ── Embeddings ──────────────────────────────────────────────────────────────────

class Embedder:
    def __init__(self, workers: int):
        self.client = genai.Client(vertexai=True, project=CONFIG["gcp"]["project"],
                                   location=CONFIG["gcp"]["location"])
        self.config = types.EmbedContentConfig(task_type=EMB["document_task_type"],
                                               output_dimensionality=EMB["dimensions"])
        self.pool = ThreadPoolExecutor(max_workers=workers)
        self.lock = threading.Lock()
        self.requests = 0
        self.retries = 0
        self.tokens = 0

    def _embed(self, texts):
        for attempt in range(MAX_RETRIES):
            try:
                r = self.client.models.embed_content(model=EMB["model"], contents=texts, config=self.config)
                tokens = sum(int(e.statistics.token_count) for e in r.embeddings
                             if e.statistics and e.statistics.token_count)
                with self.lock:
                    self.requests += 1
                    self.tokens += tokens
                return [normalize(e.values) for e in r.embeddings]
            except Exception as e:
                if attempt == MAX_RETRIES - 1:
                    raise
                with self.lock:
                    self.retries += 1
                wait = min(60, 2 ** attempt)
                log(f"  embed retry {attempt + 1} in {wait}s: {str(e)[:200]}")
                time.sleep(wait)

    def embed(self, texts):
        chunks = [texts[i:i + TEXTS_PER_REQUEST] for i in range(0, len(texts), TEXTS_PER_REQUEST)]
        return [v for vectors in self.pool.map(self._embed, chunks) for v in vectors]


def normalize(v):
    # gemini-embedding-001 vectors below 3072 dims are not unit length
    n = math.sqrt(sum(x * x for x in v)) or 1.0
    return [x / n for x in v]


# ── Qdrant ──────────────────────────────────────────────────────────────────────

def ensure_collection(qdrant: QdrantClient, name: str, fresh: bool):
    if fresh and qdrant.collection_exists(name):
        qdrant.delete_collection(name)
        log(f"Deleted existing collection '{name}'")
    if not qdrant.collection_exists(name):
        qdrant.create_collection(
            name,
            # vectors memory-mapped from disk: the VM / container has less RAM than the vectors need
            vectors_config=VectorParams(size=EMB["dimensions"], distance=Distance.COSINE, on_disk=True),
            on_disk_payload=True,
            optimizers_config=OptimizersConfigDiff(indexing_threshold=20000),
        )
        # exact-name lookups in the API filter on this field
        qdrant.create_payload_index(name, "concept_name_lower", PayloadSchemaType.KEYWORD)
        log(f"Created collection '{name}'")


def upsert(qdrant, collection, points, stats):
    """Upsert, splitting on payload-too-large; a single oversized point gets its concepts halved."""
    try:
        qdrant.upsert(collection, points=points, wait=False)
    except Exception as e:
        if "larger than allowed" not in str(e) and "too large" not in str(e).lower():
            raise
        if len(points) > 1:
            mid = len(points) // 2
            upsert(qdrant, collection, points[:mid], stats)
            upsert(qdrant, collection, points[mid:], stats)
            return
        p = points[0]
        total = len(p.payload["concepts"])
        while len(p.payload["concepts"]) > 1:
            p.payload["concepts"] = p.payload["concepts"][: len(p.payload["concepts"]) // 2]
            p.payload["concepts_truncated"] = True
            try:
                qdrant.upsert(collection, points=[p], wait=False)
                stats["truncated"].append({"name": p.payload["concept_name"], "concepts_total": total,
                                           "concepts_kept": len(p.payload["concepts"])})
                log(f"  truncated '{p.payload['concept_name'][:60]}': {total} -> {len(p.payload['concepts'])} concepts")
                return
            except Exception as inner:
                if "larger than allowed" not in str(inner) and "too large" not in str(inner).lower():
                    raise
        raise RuntimeError(f"Cannot upsert point even with 1 concept: {p.payload['concept_name']}")


# ── Build ───────────────────────────────────────────────────────────────────────

def build(collection, con, qdrant, embedder, limit, fresh, output_dir):
    checkpoint = output_dir / f".checkpoint_{collection}"
    stats_path = output_dir / f"build_stats_{collection}.json"
    resume_after = checkpoint.read_text() if (checkpoint.exists() and not fresh) else None
    if resume_after is not None and stats_path.exists():
        stats = json.loads(stats_path.read_text())
        stats["resumed"] = stats.get("resumed", 0) + 1
        log(f"Resuming '{collection}' after {resume_after[:60]!r}")
    else:
        resume_after = None
        stats = {"collection": collection, "model": EMB["model"], "dimensions": EMB["dimensions"],
                 "started": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                 "names_expected": count_names(con, collection), "names_embedded": 0,
                 "concepts_in_payloads": 0, "requests": 0, "retries": 0, "tokens": 0, "flushes": 0,
                 "seconds": 0.0, "truncated": [], "limit": limit, "resumed": 0}
    ensure_collection(qdrant, collection, fresh=resume_after is None)
    log(f"'{collection}': {stats['names_expected']:,} distinct names expected")

    stop = {"flag": False}
    def on_signal(signum, frame):
        stop["flag"] = True
        log("Stop requested: finishing current batch, then saving checkpoint")
    signal.signal(signal.SIGINT, on_signal)
    signal.signal(signal.SIGTERM, on_signal)

    groups = stream_groups(con.execute(name_rows_query(collection), [resume_after or ""]))
    req0, retry0, tok0 = embedder.requests, embedder.retries, embedder.tokens
    t_start = time.time()
    while not stop["flag"]:
        want = NAMES_PER_FLUSH
        if limit:
            want = min(want, limit - stats["names_embedded"])
            if want <= 0:
                break
        rows = list(itertools.islice(groups, want))
        if not rows:
            break
        names = [r[0] for r in rows]
        vectors = embedder.embed(names)
        points = [PointStruct(id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"{collection}/{name}")), vector=vec,
                              payload={"concept_name": name, "concept_name_lower": name.lower(),
                                       "concepts": concepts})
                  for (name, concepts), vec in zip(rows, vectors)]
        for i in range(0, len(points), UPSERT_CHUNK):
            upsert(qdrant, collection, points[i:i + UPSERT_CHUNK], stats)
        stats["names_embedded"] += len(rows)
        stats["concepts_in_payloads"] += sum(len(c) for _, c in rows)
        stats["flushes"] += 1
        checkpoint.write_text(names[-1])
        elapsed = time.time() - t_start
        rate = (stats["names_embedded"] - 0) / max(elapsed + stats["seconds"], 1e-9)
        if stats["flushes"] % 10 == 0:
            left = (stats["names_expected"] - stats["names_embedded"]) / max(rate, 1e-9)
            log(f"  {collection}: {stats['names_embedded']:,}/{stats['names_expected']:,} names, "
                f"{rate:,.0f} names/s, ~{left / 3600:.1f} h left, retries {embedder.retries}")
        stats_path.write_text(json.dumps({**stats, "seconds": stats["seconds"] + elapsed,
                                          "requests": stats["requests"] + embedder.requests - req0,
                                          "retries": stats["retries"] + embedder.retries - retry0,
                                          "tokens": stats["tokens"] + embedder.tokens - tok0}, indent=1))

    stats["seconds"] += time.time() - t_start
    stats["requests"] += embedder.requests - req0
    stats["retries"] += embedder.retries - retry0
    stats["tokens"] += embedder.tokens - tok0
    complete = not stop["flag"] and (limit is None) and stats["names_embedded"] >= stats["names_expected"]
    stats["complete"] = complete
    stats["finished"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    stats_path.write_text(json.dumps(stats, indent=1))
    if stop["flag"]:
        log(f"Paused '{collection}' at {stats['names_embedded']:,} names. Run again to resume.")
        sys.exit(0)
    checkpoint.unlink(missing_ok=True)
    log(f"Done '{collection}': {stats['names_embedded']:,} names, {stats['requests']:,} requests, "
        f"{stats['retries']} retries, {stats['seconds'] / 3600:.2f} h, {len(stats['truncated'])} truncated points")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work-dir", required=True, type=Path, help="folder with CONCEPT.csv and CONCEPT_SYNONYM.csv")
    ap.add_argument("--collection", default="all", choices=["meddra", "synonyms", "all"])
    ap.add_argument("--limit", type=int, help="embed only the first N names (test run)")
    ap.add_argument("--fresh", action="store_true", help="ignore checkpoints and recreate the collection")
    ap.add_argument("--qdrant-url", default=os.environ.get("QDRANT_URL", "http://localhost:6343"))
    ap.add_argument("--workers", type=int, default=12, help="parallel embedding requests")
    ap.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT_DIR, help="build stats and checkpoints")
    args = ap.parse_args()

    args.output_dir.mkdir(parents=True, exist_ok=True)
    log(f"Model {EMB['model']} ({EMB['dimensions']}d), Vertex AI {CONFIG['gcp']['project']}/{CONFIG['gcp']['location']}")
    log(f"Qdrant {args.qdrant_url}, work dir {args.work_dir}, workers {args.workers}")
    con = open_vocabulary(args.work_dir)
    qdrant = QdrantClient(url=args.qdrant_url, timeout=600)
    embedder = Embedder(args.workers)
    collections = ["meddra", "synonyms"] if args.collection == "all" else [args.collection]
    for c in collections:
        build(c, con, qdrant, embedder, args.limit, args.fresh, args.output_dir)


if __name__ == "__main__":
    main()
