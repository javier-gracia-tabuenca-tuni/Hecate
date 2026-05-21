#!/usr/bin/env python3
"""
Build Qdrant collections for Hecate using Google Gemini embeddings.

Creates 'meddra' (concept names) and 'synonyms' collections using
text-multilingual-embedding-002 — 768 dimensions, multilingual.

Supports pause/resume: kill the process anytime, restart to continue
from last checkpoint. Checkpoints saved in .checkpoint_<collection>.
"""

import os
import sys
import time
import signal
import uuid
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from typing import List, Optional
from dataclasses import dataclass
from pathlib import Path

import psycopg2
from psycopg2.extras import RealDictCursor
from google import genai
from google.genai import types
from qdrant_client import QdrantClient
from qdrant_client.models import Distance, VectorParams, PointStruct
from tqdm import tqdm

try:
    from dotenv import load_dotenv
    dotenv_path = Path(__file__).parent / '.env'
    if dotenv_path.exists():
        load_dotenv(dotenv_path)
        print(f"Loaded config from {dotenv_path}")
except ImportError:
    pass

# Expand ~ in credentials path so Google auth can find the file
_creds = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", "")
if _creds:
    os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = os.path.expanduser(_creds)

CHECKPOINT_DIR = Path(__file__).parent


@dataclass
class ConceptData:
    concept_id: int
    concept_name: str
    domain_id: str
    vocabulary_id: str
    concept_class_id: str
    concept_code: str
    standard_concept: Optional[str]
    invalid_reason: Optional[str]


class CollectionBuilder:
    EMBEDDING_MODEL = "text-multilingual-embedding-002"
    EMBEDDING_DIMENSIONS = 768
    BATCH_SIZE = 512        # names to accumulate before embed+upload
    EMBEDDING_API_BATCH = 50   # texts per API request (token limit ~20k)
    EMBEDDING_API_WORKERS = 6  # parallel API calls
    UPSERT_CHUNK_SIZE = 64  # points per Qdrant HTTP request

    def __init__(self, pg_host, pg_port, pg_user, pg_password, pg_dbname,
                 vocab_schema, qdrant_url, gcp_project, gcp_location):
        self.pg_config = {
            "host": pg_host,
            "port": pg_port,
            "user": pg_user,
            "password": pg_password,
            "dbname": pg_dbname,
        }
        self.vocab_schema = vocab_schema
        self.qdrant_client = QdrantClient(url=qdrant_url, timeout=300)

        self.genai_client = genai.Client(vertexai=True, project=gcp_project, location=gcp_location)
        print(f"Embedding model: {self.EMBEDDING_MODEL} ({self.EMBEDDING_DIMENSIONS}d, Vertex AI {gcp_location})")

    def get_pg_connection(self):
        return psycopg2.connect(**self.pg_config, cursor_factory=RealDictCursor)

    # ── Checkpoint helpers ────────────────────────────────────────────────

    def _checkpoint_path(self, collection_name: str) -> Path:
        return CHECKPOINT_DIR / f".checkpoint_{collection_name}"

    def _load_checkpoint(self, collection_name: str) -> Optional[str]:
        path = self._checkpoint_path(collection_name)
        if path.exists():
            return path.read_text().strip() or None
        return None

    def _save_checkpoint(self, collection_name: str, last_name: str):
        self._checkpoint_path(collection_name).write_text(last_name)

    def _clear_checkpoint(self, collection_name: str):
        path = self._checkpoint_path(collection_name)
        if path.exists():
            path.unlink()

    def _collection_exists(self, name: str) -> bool:
        try:
            self.qdrant_client.get_collection(name)
            return True
        except Exception:
            return False

    def _collection_count(self, name: str) -> int:
        try:
            return self.qdrant_client.get_collection(name).points_count
        except Exception:
            return 0

    # ── Core helpers ──────────────────────────────────────────────────────

    def concept_to_payload(self, concept: ConceptData) -> dict:
        return {
            "concept_id": concept.concept_id,
            "concept_name": concept.concept_name,
            "domain_id": concept.domain_id,
            "vocabulary_id": concept.vocabulary_id,
            "concept_class_id": concept.concept_class_id,
            "concept_code": concept.concept_code,
            "standard_concept": concept.standard_concept,
            "invalid_reason": concept.invalid_reason,
        }

    def _embed_batch(self, batch: List[str]) -> List[List[float]]:
        if not batch:
            return []
        for attempt in range(5):
            try:
                result = self.genai_client.models.embed_content(
                    model=self.EMBEDDING_MODEL,
                    contents=batch,
                    config=types.EmbedContentConfig(task_type="RETRIEVAL_DOCUMENT"),
                )
                return [e.values for e in result.embeddings]
            except Exception as e:
                if "input token count" in str(e) and len(batch) > 1:
                    mid = len(batch) // 2
                    return self._embed_batch(batch[:mid]) + self._embed_batch(batch[mid:])
                if attempt == 4:
                    raise
                time.sleep(2 ** attempt)

    def generate_embeddings(self, texts: List[str]) -> List[List[float]]:
        if not texts:
            return []
        batches = [texts[i:i + self.EMBEDDING_API_BATCH]
                   for i in range(0, len(texts), self.EMBEDDING_API_BATCH)]
        results = [None] * len(batches)
        with ThreadPoolExecutor(max_workers=self.EMBEDDING_API_WORKERS) as ex:
            futures = {ex.submit(self._embed_batch, b): i for i, b in enumerate(batches)}
            for future in as_completed(futures):
                results[futures[future]] = future.result()
        return [emb for batch in results for emb in batch]

    def _stream_name_groups(self, query: str, params: tuple = ()):
        """Server-side cursor stream — yields (name, [ConceptData]) groups."""
        conn = self.get_pg_connection()
        try:
            with conn.cursor(name="stream_cur") as cur:
                cur.itersize = 20000
                cur.execute(query, params)
                current_name = None
                group: List[ConceptData] = []
                for row in cur:
                    name = row['name']
                    concept = ConceptData(
                        concept_id=row['concept_id'],
                        concept_name=row['concept_name'],
                        domain_id=row['domain_id'],
                        vocabulary_id=row['vocabulary_id'],
                        concept_class_id=row['concept_class_id'],
                        concept_code=row['concept_code'],
                        standard_concept=row['standard_concept'],
                        invalid_reason=row['invalid_reason'],
                    )
                    if name != current_name:
                        if current_name is not None:
                            yield current_name, group
                        current_name = name
                        group = [concept]
                    else:
                        group.append(concept)
                if current_name is not None:
                    yield current_name, group
        finally:
            conn.close()

    def _upsert_with_retry(self, collection_name: str, points: list):
        """Upsert points, splitting on payload-too-large errors down to single points."""
        if not points:
            return
        try:
            self.qdrant_client.upsert(collection_name=collection_name, points=points)
        except Exception as e:
            if "larger than allowed" not in str(e):
                raise
            if len(points) > 1:
                mid = len(points) // 2
                self._upsert_with_retry(collection_name, points[:mid])
                self._upsert_with_retry(collection_name, points[mid:])
            else:
                # Single point too large — halve concepts array until it fits
                p = points[0]
                concepts = p.payload.get("concepts", [])
                while len(concepts) > 1:
                    concepts = concepts[: len(concepts) // 2]
                    p.payload["concepts"] = concepts
                    p.payload["concepts_truncated"] = True
                    try:
                        self.qdrant_client.upsert(collection_name=collection_name, points=points)
                        return
                    except Exception as inner:
                        if "larger than allowed" not in str(inner):
                            raise
                raise RuntimeError(f"Cannot upsert point even with 1 concept: {p.payload.get('concept_name')}")

    def _flush(self, collection_name, batch_names, batch_groups, pbar):
        embeddings = self.generate_embeddings(batch_names)
        points = [
            PointStruct(
                id=str(uuid.uuid4()),
                vector=emb,
                payload={
                    "concept_name": n,
                    "concept_name_lower": n.lower(),
                    "concepts": [self.concept_to_payload(c) for c in grp],
                }
            )
            for n, emb, grp in zip(batch_names, embeddings, batch_groups)
        ]
        for i in range(0, len(points), self.UPSERT_CHUNK_SIZE):
            self._upsert_with_retry(collection_name, points[i:i + self.UPSERT_CHUNK_SIZE])
        pbar.update(len(points))

    def _build_collection_streaming(
        self,
        collection_name: str,
        query_fresh: str,
        query_resume: str,
        total_hint: int,
    ):
        checkpoint = self._load_checkpoint(collection_name)
        resuming = checkpoint is not None and self._collection_exists(collection_name)

        if resuming:
            already_done = self._collection_count(collection_name)
            print(f"Resuming '{collection_name}' from '{checkpoint}' ({already_done:,} points already uploaded)")
            query = query_resume
            params = (checkpoint,)
        else:
            if checkpoint:
                print(f"Checkpoint found but collection missing — starting fresh")
            print(f"Creating collection '{collection_name}'...")
            try:
                self.qdrant_client.delete_collection(collection_name)
                print(f"  Deleted existing '{collection_name}'")
            except Exception:
                pass
            self.qdrant_client.create_collection(
                collection_name=collection_name,
                vectors_config=VectorParams(size=self.EMBEDDING_DIMENSIONS, distance=Distance.COSINE),
            )
            print(f"  Created '{collection_name}'")
            already_done = 0
            query = query_fresh
            params = ()

        print(f"Uploading to '{collection_name}' (streaming, Ctrl+C to pause)...")

        batch_names: List[str] = []
        batch_groups: List[List[ConceptData]] = []
        uploaded = 0
        last_name = checkpoint or ""

        with tqdm(total=total_hint, initial=already_done, desc="Embed+upload", unit="names") as pbar:
            def _pause(signum, frame):
                if last_name:
                    self._save_checkpoint(collection_name, last_name)
                print(f"\nPaused. Checkpoint saved: '{last_name}'")
                print("Restart the script to continue.")
                sys.exit(0)

            signal.signal(signal.SIGINT, _pause)
            signal.signal(signal.SIGTERM, _pause)

            for name, group in self._stream_name_groups(query, params):
                batch_names.append(name)
                batch_groups.append(group)
                last_name = name

                if len(batch_names) >= self.BATCH_SIZE:
                    self._flush(collection_name, batch_names, batch_groups, pbar)
                    self._save_checkpoint(collection_name, last_name)
                    uploaded += len(batch_names)
                    batch_names = []
                    batch_groups = []

            if batch_names:
                self._flush(collection_name, batch_names, batch_groups, pbar)
                uploaded += len(batch_names)

            signal.signal(signal.SIGINT, signal.SIG_DFL)
            signal.signal(signal.SIGTERM, signal.SIG_DFL)

        self._clear_checkpoint(collection_name)
        print(f"Uploaded {uploaded:,} new points to '{collection_name}' (total: {already_done + uploaded:,})")

    # ── Public build methods ──────────────────────────────────────────────

    def build_meddra_collection(self, limit: Optional[int] = None):
        print("\n" + "="*60)
        print("Building 'meddra' collection" + (f" (limit {limit})" if limit else ""))
        print("="*60)
        schema = self.vocab_schema
        limit_sql = f"LIMIT {limit}" if limit else ""
        fresh = f"""
            SELECT concept_name AS name, concept_id, concept_name, domain_id,
                   vocabulary_id, concept_class_id, concept_code,
                   standard_concept, invalid_reason
            FROM {schema}.concept
            ORDER BY concept_name, concept_id
            {limit_sql}
        """
        resume = f"""
            SELECT concept_name AS name, concept_id, concept_name, domain_id,
                   vocabulary_id, concept_class_id, concept_code,
                   standard_concept, invalid_reason
            FROM {schema}.concept
            WHERE concept_name > %s
            ORDER BY concept_name, concept_id
            {limit_sql}
        """
        self._build_collection_streaming("meddra", fresh, resume, total_hint=limit or 7_600_000)

    def build_synonyms_collection(self, limit: Optional[int] = None):
        print("\n" + "="*60)
        print("Building 'synonyms' collection" + (f" (limit {limit})" if limit else ""))
        print("="*60)
        schema = self.vocab_schema
        limit_sql = f"LIMIT {limit}" if limit else ""
        fresh = f"""
            SELECT cs.concept_synonym_name AS name,
                   c.concept_id, c.concept_name, c.domain_id,
                   c.vocabulary_id, c.concept_class_id, c.concept_code,
                   c.standard_concept, c.invalid_reason
            FROM {schema}.concept_synonym cs
            JOIN {schema}.concept c ON cs.concept_id = c.concept_id
            ORDER BY cs.concept_synonym_name, c.concept_id
            {limit_sql}
        """
        resume = f"""
            SELECT cs.concept_synonym_name AS name,
                   c.concept_id, c.concept_name, c.domain_id,
                   c.vocabulary_id, c.concept_class_id, c.concept_code,
                   c.standard_concept, c.invalid_reason
            FROM {schema}.concept_synonym cs
            JOIN {schema}.concept c ON cs.concept_id = c.concept_id
            WHERE cs.concept_synonym_name > %s
            ORDER BY cs.concept_synonym_name, c.concept_id
            {limit_sql}
        """
        self._build_collection_streaming("synonyms", fresh, resume, total_hint=limit or 5_000_000)

    def build_all(self, limit: Optional[int] = None):
        self.build_meddra_collection(limit=limit)
        self.build_synonyms_collection(limit=limit)
        print("\n" + "="*60)
        print("All collections built successfully!")
        print("="*60)


FALLBACK_LOCATIONS = ["europe-west1", "europe-west4", "us-central1"]


def _probe_location(project: str, configured: str) -> str:
    """Try configured location first, then fallbacks. Returns working location or exits."""
    probe_texts = ["Myocardial infarction"]
    candidates = [configured] + [l for l in FALLBACK_LOCATIONS if l != configured]
    print("Probing Vertex AI embedding connection...")
    for location in candidates:
        print(f"  {location} ...", end=" ", flush=True)
        try:
            client = genai.Client(vertexai=True, project=project, location=location)
            client.models.embed_content(
                model=CollectionBuilder.EMBEDDING_MODEL,
                contents=probe_texts,
                config=types.EmbedContentConfig(task_type="RETRIEVAL_DOCUMENT"),
            )
            print("OK")
            if location != configured:
                print(f"  (configured '{configured}' failed — using '{location}')")
            return location
        except Exception as e:
            print(f"FAIL ({e})")
    print("ERROR: no working Vertex AI location found", file=sys.stderr)
    sys.exit(1)


def main():
    config = {
        "pg_host":        os.environ.get("PG_HOST", "localhost"),
        "pg_port":        int(os.environ.get("PG_PORT", 5432)),
        "pg_user":        os.environ.get("PG_USER", "postgres"),
        "pg_password":    os.environ.get("PG_PASSWORD", ""),
        "pg_dbname":      os.environ.get("PG_DBNAME", "hecate"),
        "vocab_schema":   os.environ.get("VOCAB_SCHEMA", "vocab_27_feb_2026"),
        "qdrant_url":     os.environ.get("QDRANT_URL", "http://localhost:6333"),
        "gcp_project":  os.environ.get("GOOGLE_CLOUD_PROJECT", "atlas-development-270609"),
        "gcp_location": os.environ.get("GOOGLE_CLOUD_LOCATION", "europe-north1"),
    }

    parser = argparse.ArgumentParser()
    parser.add_argument("--limit", type=int, default=None,
                        help="Limit rows per collection (for testing)")
    args = parser.parse_args()

    if not config["pg_password"]:
        print("Warning: PG_PASSWORD is empty", file=sys.stderr)

    config["gcp_location"] = _probe_location(config["gcp_project"], config["gcp_location"])

    print("Configuration:")
    print(f"  PostgreSQL: {config['pg_user']}@{config['pg_host']}:{config['pg_port']}/{config['pg_dbname']}")
    print(f"  Vocab Schema: {config['vocab_schema']}")
    print(f"  Qdrant URL: {config['qdrant_url']}")
    print(f"  Embedding Model: {CollectionBuilder.EMBEDDING_MODEL} (Vertex AI, {config['gcp_location']})")
    print()

    builder = CollectionBuilder(**config)
    builder.build_all(limit=args.limit)


if __name__ == "__main__":
    main()
