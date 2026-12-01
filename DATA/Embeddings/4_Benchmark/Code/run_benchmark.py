#!/usr/bin/env python3
"""
Run the benchmark queries against both Hecate systems and record where the target
standard concept ranks.

  ours      our Hecate (FinOMOP, gemini-embedding-001, names + synonyms)
  pantheon  https://hecate.pantheon-hds.com (public)

Each query calls /api/search_standard?q=...&limit=100. Raw responses are cached in
Results/raw/<system>/<query_id>.json, so re-running only fetches what is missing.
The target's rank: concepts are ranked by their best score; concepts with the same score
share a rank (1 + number of concepts with a higher score). Several targets: best rank.
If a target is not in the results, /api/concepts/{id} is checked to tell "missed" from
"target not in that system's vocabulary".

Standard library only. Usage: python3 run_benchmark.py [--ours URL] [--delay 1.0]
  [--ours-name ours_rd --out Results/results_rd.csv]   # another run of ours; pantheon responses are reused
"""

import argparse
import csv
import json
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent  # Code/
BASE = HERE.parent  # 4_Benchmark/
LIMIT = 100


def fetch(url, timeout=60):
    t = time.time()
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return r.status, r.read().decode(), time.time() - t
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace"), time.time() - t
    except Exception as e:  # timeouts, connection errors
        return 0, str(e), time.time() - t


def rank_of(data, targets):
    best = {}
    for row in data:
        score = row.get("score") or 0.0
        for c in row["concepts"]:
            best[c["concept_id"]] = max(score, best.get(c["concept_id"], -1.0))
    ranks = [1 + sum(1 for s in best.values() if s > best[t]) for t in targets if t in best]
    top = max(best.items(), key=lambda x: x[1]) if best else (None, None)
    return (min(ranks) if ranks else None), top, len(best)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ours", default="http://localhost:8080/api")
    ap.add_argument("--pantheon", default="https://hecate.pantheon-hds.com/api")
    ap.add_argument("--delay", type=float, default=1.0, help="seconds between requests to pantheon")
    ap.add_argument("--ours-name", default="ours",
                    help="raw-response folder for our system, to keep runs with different settings apart")
    ap.add_argument("--out", default="Results/results.csv")
    args = ap.parse_args()
    systems = {"ours": args.ours, "pantheon": args.pantheon}

    with open(HERE / "queries/benchmark_queries.csv") as f:
        queries = list(csv.DictReader(f))
    exists_cache_path = BASE / "Results/raw/concept_exists.json"
    exists = json.loads(exists_cache_path.read_text()) if exists_cache_path.exists() else {}
    out_rows = []
    t0 = time.time()
    for i, q in enumerate(queries, 1):
        targets = [int(t) for t in q["target_ids"].split("|")]
        for system, base in systems.items():
            raw = BASE / f"Results/raw/{args.ours_name if system == 'ours' else system}/{q['query_id']}.json"
            raw.parent.mkdir(parents=True, exist_ok=True)
            if raw.exists():
                cached = json.loads(raw.read_text())
                status, body, latency = cached["status"], cached["body"], cached["latency_s"]
            else:
                url = f"{base}/search_standard?" + urllib.parse.urlencode({"q": q["query"], "limit": LIMIT})
                status, body, latency = fetch(url)
                raw.write_text(json.dumps({"query": q["query"], "status": status, "latency_s": latency, "body": body}))
                if system == "pantheon":
                    time.sleep(args.delay)
            rank, top, n = (None, (None, None), 0)
            if status == 200:
                rank, top, n = rank_of(json.loads(body), targets)
            present = 1
            if status == 200 and rank is None:
                present = 0
                for t in targets:
                    key = f"{system}:{t}"
                    if key not in exists:
                        st, b, _ = fetch(f"{base}/concepts/{t}")
                        exists[key] = int(st == 200 and b.strip() not in ("", "[]"))
                        if system == "pantheon":
                            time.sleep(args.delay)
                    present = max(present, exists[key])
            out_rows.append({"query_id": q["query_id"], "set": q["set"], "category": q["category"],
                             "query": q["query"], "exact_in_our_index": q["exact_in_our_index"], "system": system,
                             "status": status, "rank": rank if rank is not None else "", "target_present": present,
                             "top1_id": top[0] if top[0] is not None else "",
                             "top_score": f"{top[1]:.4f}" if top[1] is not None else "",
                             "n_concepts": n, "latency_s": f"{latency:.3f}"})
        if i % 50 == 0 or i == len(queries):
            print(f"[{time.strftime('%H:%M:%S')}] {i}/{len(queries)} queries ({time.time() - t0:.0f}s)", flush=True)
            exists_cache_path.write_text(json.dumps(exists))

    with open(BASE / args.out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(out_rows[0]))
        w.writeheader()
        w.writerows(out_rows)
    exists_cache_path.write_text(json.dumps(exists))
    errors = sum(1 for r in out_rows if r["status"] != 200)
    print(f"Wrote {len(out_rows)} rows to {args.out} ({errors} non-200 responses)")


if __name__ == "__main__":
    main()
