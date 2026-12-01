#!/usr/bin/env python3
"""
Build the Hecate Qdrant collections from the vocabulary CSVs.

  concepts    one point per distinct concept_name          (CONCEPT.csv)
  synonyms  one point per distinct concept_synonym_name  (CONCEPT_SYNONYM.csv joined to CONCEPT.csv)

Each point's payload lists every concept that has that name. Names are embedded with
Vertex AI (model, dimensions and text prefix from DATA/data.yaml; the prefix, e.g. "Clinical term: ",
is only added to the embedded text, not to the payload). The CSVs are read directly with
DuckDB (in-process), so no database server is needed.

Point ids are uuid5(collection, name), so re-running or resuming overwrites instead of
duplicating. Ctrl+C (or SIGTERM) saves a checkpoint; running again resumes after it.
Build statistics and checkpoints are saved in 3_OutputEmbeddings/ (build_stats_<collection>.json) and used
by validate_collections.py for the output README.

Usage:
  python build_collections.py --work-dir work [--collection concepts|synonyms|all] [--limit N]
"""

import argparse
import itertools
import json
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
import numpy as np
import orjson
import requests
import yaml
from google import genai
from google.genai import types
from qdrant_client import QdrantClient
from qdrant_client.models import (Distance, OptimizersConfigDiff, PayloadSchemaType, ScalarQuantization,
                                  ScalarQuantizationConfig, ScalarType, VectorParams)

DATA_DIR = Path(__file__).resolve().parents[2]
CONFIG = yaml.safe_load(open(DATA_DIR / "data.yaml"))
EMB = CONFIG["embeddings"]
DEFAULT_OUTPUT_DIR = DATA_DIR / Path(EMB["output_qdrant_storage"]).parent

TEXTS_PER_REQUEST = 250      # Vertex AI limit per :predict call
NAMES_PER_FLUSH = 10000      # names embedded + upserted between checkpoints
UPSERT_CHUNK = 256           # points per Qdrant request
UPSERT_WORKERS = 6           # parallel Qdrant requests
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
    if collection == "concepts":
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
    if collection == "concepts":
        return con.sql("SELECT count(DISTINCT concept_name) FROM concept").fetchone()[0]
    return con.sql("""SELECT count(DISTINCT s.concept_synonym_name) FROM concept_synonym s
                      JOIN concept c ON c.concept_id = s.concept_id""").fetchone()[0]


# ── Embeddings ──────────────────────────────────────────────────────────────────

class Embedder:
    """Embeds with Vertex AI, spreading requests round-robin over several regions (quota is
    per region). On an error the request moves to the next region; it only sleeps once
    every region has been tried."""

    def __init__(self, workers: int):
        self.locations = EMB.get("build_locations") or [CONFIG["gcp"]["location"]]
        self.config = types.EmbedContentConfig(task_type=EMB["document_task_type"],
                                               output_dimensionality=EMB["dimensions"])
        self.pool = ThreadPoolExecutor(max_workers=workers)
        self.local = threading.local()   # one client per thread and region
        self.lock = threading.Lock()
        self.next_location = 0
        self.requests = 0
        self.retries = 0
        self.tokens = 0

    def _client(self, location):
        clients = self.local.__dict__.setdefault("clients", {})
        if location not in clients:
            clients[location] = genai.Client(vertexai=True, project=CONFIG["gcp"]["project"], location=location)
        return clients[location]

    def _embed(self, texts):
        with self.lock:
            start = self.next_location
            self.next_location = (self.next_location + 1) % len(self.locations)
        n = len(self.locations)
        for attempt in range(MAX_RETRIES * n):
            location = self.locations[(start + attempt) % n]
            try:
                r = self._client(location).models.embed_content(model=EMB["model"], contents=texts,
                                                                config=self.config)
                tokens = sum(int(e.statistics.token_count) for e in r.embeddings
                             if e.statistics and e.statistics.token_count)
                with self.lock:
                    self.requests += 1
                    self.tokens += tokens
                return [normalize(e.values) for e in r.embeddings]
            except Exception as e:
                if attempt == MAX_RETRIES * n - 1:
                    raise
                with self.lock:
                    self.retries += 1
                if (attempt + 1) % n == 0:   # every region failed once in this round
                    wait = min(60, 2 ** ((attempt + 1) // n))
                    log(f"  all regions failed, retry in {wait}s: {str(e)[:150]}")
                    time.sleep(wait)

    def embed(self, texts):
        chunks = [texts[i:i + TEXTS_PER_REQUEST] for i in range(0, len(texts), TEXTS_PER_REQUEST)]
        return [v for vectors in self.pool.map(self._embed, chunks) for v in vectors]


def normalize(v):
    # gemini-embedding-001 vectors below 3072 dims are not unit length
    a = np.asarray(v, dtype=np.float32)
    return a / (np.linalg.norm(a) or 1.0)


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
            # int8 copy in RAM for fast search; the API rescores candidates with the originals
            # (see PLAN/embedingServiceComparison.md)
            quantization_config=ScalarQuantization(scalar=ScalarQuantizationConfig(
                type=ScalarType.INT8, quantile=0.99, always_ram=True)),
        )
        # exact-name lookups in the API filter on this field
        qdrant.create_payload_index(name, "concept_name_lower", PayloadSchemaType.KEYWORD)
        log(f"Created collection '{name}'")


class QdrantWriter:
    """Upserts plain-dict points as orjson over HTTP. The qdrant-client models are much
    slower to serialise, and serialisation was the bottleneck of the build."""

    def __init__(self, url: str):
        self.url = url.rstrip("/")
        self.local = threading.local()

    def _put(self, collection, points):
        session = self.local.__dict__.setdefault("session", requests.Session())
        body = orjson.dumps({"points": points}, option=orjson.OPT_SERIALIZE_NUMPY)
        r = session.put(f"{self.url}/collections/{collection}/points?wait=false", data=body,
                        headers={"Content-Type": "application/json"}, timeout=600)
        if r.status_code != 200:
            raise RuntimeError(f"Qdrant {r.status_code}: {r.text[:300]}")

    def upsert(self, collection, points, stats):
        """Upsert, splitting on payload-too-large; a single oversized point gets its concepts halved."""
        try:
            self._put(collection, points)
        except RuntimeError as e:
            if not too_large(e):
                raise
            if len(points) > 1:
                mid = len(points) // 2
                self.upsert(collection, points[:mid], stats)
                self.upsert(collection, points[mid:], stats)
                return
            p = points[0]
            total = len(p["payload"]["concepts"])
            while len(p["payload"]["concepts"]) > 1:
                p["payload"]["concepts"] = p["payload"]["concepts"][: len(p["payload"]["concepts"]) // 2]
                p["payload"]["concepts_truncated"] = True
                try:
                    self._put(collection, [p])
                    kept = len(p["payload"]["concepts"])
                    stats["truncated"].append({"name": p["payload"]["concept_name"], "concepts_total": total,
                                               "concepts_kept": kept})
                    log(f"  truncated '{p['payload']['concept_name'][:60]}': {total} -> {kept} concepts")
                    return
                except RuntimeError as inner:
                    if not too_large(inner):
                        raise
            raise RuntimeError(f"Cannot upsert point even with 1 concept: {p['payload']['concept_name']}")


def too_large(e) -> bool:
    msg = str(e).lower()
    return "larger than allowed" in msg or "too large" in msg or "413" in msg


# ── Build ───────────────────────────────────────────────────────────────────────

def build(collection, con, qdrant, writer, embedder, limit, fresh, output_dir):
    checkpoint = output_dir / f".checkpoint_{collection}"
    stats_path = output_dir / f"build_stats_{collection}.json"
    if not fresh and not checkpoint.exists() and stats_path.exists() \
            and json.loads(stats_path.read_text()).get("complete"):
        log(f"'{collection}' is already complete (see {stats_path.name}); skipping. Use --fresh to rebuild.")
        return
    resume_after = checkpoint.read_text() if (checkpoint.exists() and not fresh) else None
    if resume_after is not None and stats_path.exists():
        stats = json.loads(stats_path.read_text())
        stats["resumed"] = stats.get("resumed", 0) + 1
        log(f"Resuming '{collection}' after {resume_after[:60]!r}")
    else:
        resume_after = None
        stats = {"collection": collection, "model": EMB["model"], "dimensions": EMB["dimensions"],
                 "text_prefix": EMB.get("text_prefix", ""),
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
    upsert_pool = ThreadPoolExecutor(max_workers=UPSERT_WORKERS)

    def finish(batch):
        """Wait for a batch's upserts, then count it and checkpoint after its last name."""
        futures, rows = batch
        for f in futures:
            f.result()
        stats["names_embedded"] += len(rows)
        stats["concepts_in_payloads"] += sum(len(c) for _, c in rows)
        stats["flushes"] += 1
        checkpoint.write_text(rows[-1][0])
        elapsed = time.time() - t_start
        rate = stats["names_embedded"] / max(elapsed + stats["seconds"], 1e-9)
        if stats["flushes"] % 10 == 0:
            left = (stats["names_expected"] - stats["names_embedded"]) / max(rate, 1e-9)
            log(f"  {collection}: {stats['names_embedded']:,}/{stats['names_expected']:,} names, "
                f"{rate:,.0f} names/s, ~{left / 3600:.1f} h left, retries {embedder.retries}")
        stats_path.write_text(json.dumps({**stats, "seconds": stats["seconds"] + elapsed,
                                          "requests": stats["requests"] + embedder.requests - req0,
                                          "retries": stats["retries"] + embedder.retries - retry0,
                                          "tokens": stats["tokens"] + embedder.tokens - tok0}, indent=1))

    # Pipeline: embed batch N+1 while batch N is being upserted
    pending = None
    while not stop["flag"]:
        want = NAMES_PER_FLUSH
        if limit:
            want = min(want, limit - stats["names_embedded"] - (len(pending[1]) if pending else 0))
            if want <= 0:
                break
        rows = list(itertools.islice(groups, want))
        if not rows:
            break
        vectors = embedder.embed([EMB.get("text_prefix", "") + r[0] for r in rows])
        points = [{"id": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{collection}/{name}")), "vector": vec,
                   "payload": {"concept_name": name, "concept_name_lower": name.lower(), "concepts": concepts}}
                  for (name, concepts), vec in zip(rows, vectors)]
        if pending:
            finish(pending)
        pending = ([upsert_pool.submit(writer.upsert, collection, points[i:i + UPSERT_CHUNK], stats)
                    for i in range(0, len(points), UPSERT_CHUNK)], rows)
    if pending:
        finish(pending)
    upsert_pool.shutdown()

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
    ap.add_argument("--collection", default="all", choices=["concepts", "synonyms", "all"])
    ap.add_argument("--limit", type=int, help="embed only the first N names (test run)")
    ap.add_argument("--fresh", action="store_true", help="ignore checkpoints and recreate the collection")
    ap.add_argument("--qdrant-url", default=os.environ.get("QDRANT_URL", "http://localhost:6343"))
    ap.add_argument("--workers", type=int, default=12, help="parallel embedding requests")
    ap.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT_DIR, help="build stats and checkpoints")
    args = ap.parse_args()

    args.output_dir.mkdir(parents=True, exist_ok=True)
    log(f"Model {EMB['model']} ({EMB['dimensions']}d, prefix {EMB.get('text_prefix', '')!r}), Vertex AI project {CONFIG['gcp']['project']}, "
        f"regions {', '.join(EMB.get('build_locations') or [CONFIG['gcp']['location']])}")
    log(f"Qdrant {args.qdrant_url}, work dir {args.work_dir}, workers {args.workers}")
    con = open_vocabulary(args.work_dir)
    qdrant = QdrantClient(url=args.qdrant_url, timeout=600)
    embedder = Embedder(args.workers)
    collections = ["concepts", "synonyms"] if args.collection == "all" else [args.collection]
    for c in collections:
        build(c, con, qdrant, QdrantWriter(args.qdrant_url), embedder, args.limit, args.fresh, args.output_dir)


if __name__ == "__main__":
    main()
