#!/usr/bin/env python3
"""
Compare gemini-embedding-001 task-type combinations on the benchmark's hard candidates.

For each query of sets A and C, the candidate pool is the expected concept name(s) plus the
names of the top-20 standard concepts both systems returned (results/raw/). Query and
candidates are embedded with a given (query task type, document task type) and the
candidates re-ranked by cosine. Reported: Hit@1 and MRR of the expected concept per config.

This re-ranks a fixed pool of hard negatives (what the systems actually confused); it does
not search the full 8M index. It shows which task types separate the right concept from
near misses, cheaply (a few thousand embeddings).

Usage: GOOGLE_APPLICATION_CREDENTIALS=key.json python task_type_experiment.py [--only TEXT ...]
  --only: run just the configs whose label contains one of the texts; earlier results in
  results/task_types.json are kept and the table is rebuilt from all of them.
Needs google-genai, numpy, pyyaml. Writes results/task_types.md and results/task_types.json.
"""

import csv
import json
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
import yaml
from google import genai
from google.genai import types

HERE = Path(__file__).resolve().parent
CFG = yaml.safe_load(open(HERE.parent / "DATA/data.yaml"))
MODEL = CFG["embeddings"]["model"]
LOCATIONS = CFG["embeddings"]["build_locations"]
POOL = 20

CONFIGS = [  # (label, query task type, document task type, dims)
    ("current: RETRIEVAL_QUERY → RETRIEVAL_DOCUMENT", "RETRIEVAL_QUERY", "RETRIEVAL_DOCUMENT", 768),
    ("RETRIEVAL_DOCUMENT both (symmetric, API-only)", "RETRIEVAL_DOCUMENT", "RETRIEVAL_DOCUMENT", 768),
    ("SEMANTIC_SIMILARITY both", "SEMANTIC_SIMILARITY", "SEMANTIC_SIMILARITY", 768),
    ("CLUSTERING both", "CLUSTERING", "CLUSTERING", 768),
    ("CLASSIFICATION both", "CLASSIFICATION", "CLASSIFICATION", 768),
    ("QUESTION_ANSWERING → RETRIEVAL_DOCUMENT", "QUESTION_ANSWERING", "RETRIEVAL_DOCUMENT", 768),
    ("FACT_VERIFICATION → RETRIEVAL_DOCUMENT", "FACT_VERIFICATION", "RETRIEVAL_DOCUMENT", 768),
    ("current pair at 3072 dims", "RETRIEVAL_QUERY", "RETRIEVAL_DOCUMENT", 3072),
    ("SEMANTIC_SIMILARITY both at 3072 dims", "SEMANTIC_SIMILARITY", "SEMANTIC_SIMILARITY", 3072),
    ("RETRIEVAL_DOCUMENT both at 1024 dims", "RETRIEVAL_DOCUMENT", "RETRIEVAL_DOCUMENT", 1024),
    ("RETRIEVAL_DOCUMENT both at 1536 dims", "RETRIEVAL_DOCUMENT", "RETRIEVAL_DOCUMENT", 1536),
    ("RETRIEVAL_DOCUMENT both at 3072 dims", "RETRIEVAL_DOCUMENT", "RETRIEVAL_DOCUMENT", 3072),
]

clients = [genai.Client(vertexai=True, project=CFG["gcp"]["project"], location=loc) for loc in LOCATIONS]


def embed(texts, task, dims):
    """Embed many texts (250 per request, spread over regions); returns normalised vectors."""
    chunks = [texts[i:i + 250] for i in range(0, len(texts), 250)]

    def one(args):
        i, chunk = args
        for attempt in range(8):
            try:
                r = clients[(i + attempt) % len(clients)].models.embed_content(
                    model=MODEL, contents=chunk,
                    config=types.EmbedContentConfig(task_type=task, output_dimensionality=dims))
                return [e.values for e in r.embeddings]
            except Exception:
                time.sleep(min(30, 2 ** attempt))
        raise RuntimeError("embedding failed")

    with ThreadPoolExecutor(16) as pool:
        vecs = [v for part in pool.map(one, enumerate(chunks)) for v in part]
    a = np.asarray(vecs, dtype=np.float32)
    return a / np.linalg.norm(a, axis=1, keepdims=True)


def candidates(qid):
    names = []
    for system in ("ours", "pantheon"):
        d = json.loads((HERE / f"results/raw/{system}/{qid}.json").read_text())
        best = {}
        for row in json.loads(d["body"]):
            for c in row["concepts"]:
                best.setdefault(c["concept_id"], (row["score"], c["concept_name"]))
        names += [n for _, n in sorted(best.values(), key=lambda x: -x[0])[:POOL]]
    return names


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", help="run only configs whose label contains one of these texts")
    args = ap.parse_args()
    configs = [c for c in CONFIGS if not args.only or any(o in c[0] for o in args.only)]
    queries = [q for q in csv.DictReader(open(HERE / "queries/benchmark_queries.csv")) if q["set"] in ("A", "C")]
    items = []
    for q in queries:
        targets = q["target_names"].split("|")
        pool = list(dict.fromkeys(targets + candidates(q["query_id"])))  # unique, targets first
        items.append((q, {t.lower() for t in targets}, pool))
    doc_texts = sorted({n for _, _, pool in items for n in pool})
    query_texts = [q["query"] for q, _, _ in items]
    print(f"{len(items)} queries, {len(doc_texts)} unique candidate names, {len(configs)} configs", flush=True)

    saved = HERE / "results/task_types.json"
    results = json.loads(saved.read_text()) if saved.exists() else {}
    for label, qt, dt, dims in configs:
        t = time.time()
        qv = embed(query_texts, qt, dims)
        dv = embed(doc_texts, dt, dims)
        index = {n: i for i, n in enumerate(doc_texts)}
        per = {}
        for (q, targets, pool), v in zip(items, qv):
            scores = dv[[index[n] for n in pool]] @ v
            target_score = max(s for n, s in zip(pool, scores) if n.lower() in targets)
            rank = 1 + int(np.sum(scores > target_score))
            key = q["set"] if q["set"] == "C" else f"A/{q['category']}"
            per.setdefault(key, []).append(rank)
            per.setdefault(q["set"], []).append(rank) if q["set"] == "A" else None
        results[label] = {k: {"n": len(r), "hit1": float(np.mean([x == 1 for x in r])),
                              "mrr": float(np.mean([1 / x for x in r]))} for k, r in per.items()}
        print(f"{label:<50} A MRR {results[label]['A']['mrr']:.3f}  C MRR {results[label]['C']['mrr']:.3f}"
              f"  ({time.time() - t:.0f}s)", flush=True)

    (HERE / "results/task_types.json").write_text(json.dumps(results, indent=1))
    keys = ["A", "A/abbreviation", "A/eponym", "A/lay", "A/misspelling", "C"]
    best = {k: max(results[c][k]["mrr"] for c in results) for k in keys}
    lines = ["# gemini-embedding-001 task types on the benchmark's hard candidates", "",
             f"Each query's candidates: expected concept + top {POOL} standard concepts from each system "
             f"(sets A and C, {len(items)} queries, {len(doc_texts)} candidate names). Re-ranked by cosine; "
             "this compares task types on near misses, not full-index search. MRR (Hit@1); best per column in bold.", "",
             "| Query → document task type | " + " | ".join(keys) + " |", "|---|" + "---|" * len(keys)]
    for label in [c[0] for c in CONFIGS if c[0] in results]:
        cells = []
        for k in keys:
            m = results[label][k]
            v = f"{m['mrr']:.3f} ({m['hit1']:.2f})"
            cells.append(f"**{v}**" if abs(m["mrr"] - best[k]) < 1e-9 else v)
        lines.append(f"| {label} | " + " | ".join(cells) + " |")
    (HERE / "results/task_types.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
