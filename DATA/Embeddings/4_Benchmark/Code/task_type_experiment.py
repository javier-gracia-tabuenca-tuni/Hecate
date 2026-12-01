#!/usr/bin/env python3
"""
Compare embedding settings (gemini-embedding-001 task types, gemini-embedding-2 task prefixes,
dimensions) on the benchmark's hard candidates.

For each query of sets A and C, the candidate pool is the expected concept name(s) plus the
names of the top-20 standard concepts both systems returned (Results/raw/<ours-name>, pantheon). Query and
candidates are embedded with a given (query task type, document task type) and the
candidates re-ranked by cosine. Reported: Hit@1 and MRR of the expected concept per config.

This re-ranks a fixed pool of hard negatives (what the systems actually confused); it does
not search the full 8M index. It shows which task types separate the right concept from
near misses, cheaply (a few thousand embeddings).

gemini-embedding-001 takes a task_type; gemini-embedding-2 has none and takes the task as a text
prefix instead ("task: search result | query: {text}", documents "title: none | text: {text}"),
served only from the "eu"/"global" endpoints, one text per request.

Usage: GOOGLE_APPLICATION_CREDENTIALS=key.json python task_type_experiment.py [--only TEXT ...] [--ours-name ours_rd]
  --only: run just the configs whose label contains one of the texts; earlier results in
  Results/task_types.json are kept and the table is rebuilt from all of them.
Needs google-genai, numpy, pyyaml. Writes Results/task_types.md and Results/task_types.json.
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

HERE = Path(__file__).resolve().parent  # Code/
BASE = HERE.parent  # 4_Benchmark/
CFG = yaml.safe_load(open(BASE.parents[1] / "data.yaml"))
MODEL = CFG["embeddings"]["model"]
LOCATIONS = CFG["embeddings"]["build_locations"]
POOL = 20

G2 = "gemini-embedding-2"
G2_QUERY = "task: search result | query: {}"
G2_DOC = "title: none | text: {}"
G2_SIM = "task: sentence similarity | query: {}"
G2_CLASS = "task: classification | query: {}"
G2_CLUST = "task: clustering | query: {}"

MED = "Medical term: {}"

CONFIGS = [  # (label, query task type, document task type, dims[, model[, text format]]);
    #          for gemini-embedding-2 the task types are text formats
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
    ("g2: search result query → document", G2_QUERY, G2_DOC, 768, G2),
    ("g2: document format both", G2_DOC, G2_DOC, 768, G2),
    ("g2: sentence similarity both", G2_SIM, G2_SIM, 768, G2),
    ("g2: classification both", G2_CLASS, G2_CLASS, 768, G2),
    ("g2: clustering both", G2_CLUST, G2_CLUST, 768, G2),
    ("g2: no prefix both", "{}", "{}", 768, G2),
    ("g2: search result query → document at 3072 dims", G2_QUERY, G2_DOC, 3072, G2),
    ("g2: document format both at 3072 dims", G2_DOC, G2_DOC, 3072, G2),
    # instruction / domain prefixes, same text on both sides
    ("001 RETRIEVAL_DOCUMENT both + 'Medical term:'", "RETRIEVAL_DOCUMENT", "RETRIEVAL_DOCUMENT", 768, MODEL, MED),
    ("001 RETRIEVAL_DOCUMENT both + 'Medical term:' on the query only (no rebuild)", "RETRIEVAL_DOCUMENT",
     "RETRIEVAL_DOCUMENT", 768, MODEL, MED, "{}"),
    ("g2: 'Medical term:' (no task prefix) both", MED, MED, 768, G2),
    ("g2: sentence similarity + 'Medical term:' both", G2_SIM.format(MED), G2_SIM.format(MED), 768, G2),
    ("g2: custom task 'medical term similarity' both", "task: medical term similarity | query: {}",
     "task: medical term similarity | query: {}", 768, G2),
    ("g2: sentence similarity + full medical instruction both",
     G2_SIM.format("Medical concept (diagnosis, procedure, drug or abbreviation): {}"),
     G2_SIM.format("Medical concept (diagnosis, procedure, drug or abbreviation): {}"), 768, G2),
]
LABELS = ["Medical term: {}", "Clinical term: {}", "Medical concept: {}", "Clinical concept: {}", "Medical: {}",
          "Medicine: {}", "Medical terminology: {}", "Healthcare: {}", "Diagnosis: {}", "In medicine, {}",
          "SNOMED CT term: {}", "OMOP concept: {}", "Medical condition, procedure, drug or measurement: {}",
          "Medical term (may be an abbreviation, synonym or misspelling): {}", "{} (medical term)"]
CONFIGS += [(f"001 label: {lab}", "RETRIEVAL_DOCUMENT", "RETRIEVAL_DOCUMENT", 768, MODEL, lab) for lab in LABELS]

clients = [genai.Client(vertexai=True, project=CFG["gcp"]["project"], location=loc) for loc in LOCATIONS]
g2_client = genai.Client(vertexai=True, project=CFG["gcp"]["project"], location="eu")


def embed_g2(texts, fmt, dims):
    """gemini-embedding-2: one text per request, task as a text prefix."""
    def one(text):
        for attempt in range(8):
            try:
                r = g2_client.models.embed_content(model=G2, contents=fmt.format(text),
                                                   config=types.EmbedContentConfig(output_dimensionality=dims))
                return r.embeddings[0].values
            except Exception:
                time.sleep(min(30, 2 ** attempt))
        raise RuntimeError("embedding failed")

    with ThreadPoolExecutor(32) as pool:
        a = np.asarray(list(pool.map(one, texts)), dtype=np.float32)
    return a / np.linalg.norm(a, axis=1, keepdims=True)


def embed(texts, task, dims, model=MODEL, fmt=None, doc_fmt=None):
    if fmt:
        texts = [fmt.format(x) for x in texts]
    if model == G2:
        return embed_g2(texts, task, dims)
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


def candidates(qid, ours_name):
    names = []
    for system in (ours_name, "pantheon"):
        d = json.loads((BASE / f"Results/raw/{system}/{qid}.json").read_text())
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
    ap.add_argument("--ours-name", default="ours_rd", help="raw-response folder of our system for the candidate pool")
    args = ap.parse_args()
    configs = [c for c in CONFIGS if not args.only or any(o in c[0] for o in args.only)]
    queries = [q for q in csv.DictReader(open(HERE / "queries/benchmark_queries.csv")) if q["set"] in ("A", "C")]
    items = []
    for q in queries:
        targets = q["target_names"].split("|")
        pool = list(dict.fromkeys(targets + candidates(q["query_id"], args.ours_name)))  # unique, targets first
        items.append((q, {t.lower() for t in targets}, pool))
    doc_texts = sorted({n for _, _, pool in items for n in pool})
    query_texts = [q["query"] for q, _, _ in items]
    print(f"{len(items)} queries, {len(doc_texts)} unique candidate names, {len(configs)} configs", flush=True)

    saved = BASE / "Results/task_types.json"
    results = json.loads(saved.read_text()) if saved.exists() else {}
    ranks_path = BASE / "Results/task_types_ranks.json"  # per-query ranks, for paired comparisons
    all_ranks = json.loads(ranks_path.read_text()) if ranks_path.exists() else {}
    for label, qt, dt, dims, *model in configs:
        t = time.time()
        qv = embed(query_texts, qt, dims, *model[:2])
        dv = embed(doc_texts, dt, dims, *(model[:1] + model[2:3] if len(model) > 2 else model[:2]))
        index = {n: i for i, n in enumerate(doc_texts)}
        per = {}
        for (q, targets, pool), v in zip(items, qv):
            scores = dv[[index[n] for n in pool]] @ v
            target_score = max(s for n, s in zip(pool, scores) if n.lower() in targets)
            rank = 1 + int(np.sum(scores > target_score))
            key = q["set"] if q["set"] == "C" else f"A/{q['category']}"
            per.setdefault(key, []).append(rank)
            all_ranks.setdefault(label, {})[q["query_id"]] = rank
            per.setdefault(q["set"], []).append(rank) if q["set"] == "A" else None
        results[label] = {k: {"n": len(r), "hit1": float(np.mean([x == 1 for x in r])),
                              "mrr": float(np.mean([1 / x for x in r]))} for k, r in per.items()}
        print(f"{label:<50} A MRR {results[label]['A']['mrr']:.3f}  C MRR {results[label]['C']['mrr']:.3f}"
              f"  ({time.time() - t:.0f}s)", flush=True)

    (BASE / "Results/task_types.json").write_text(json.dumps(results, indent=1))
    ranks_path.write_text(json.dumps(all_ranks))
    keys = ["A", "A/abbreviation", "A/eponym", "A/lay", "A/misspelling", "C"]
    best = {k: max(results[c][k]["mrr"] for c in results) for k in keys}
    lines = ["# Embedding settings on the benchmark's hard candidates", "",
             "gemini-embedding-001 rows: task types; `g2:` rows: gemini-embedding-2 with task prefixes. 768 dims unless "
             "stated.", "",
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
    (BASE / "Results/task_types.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
