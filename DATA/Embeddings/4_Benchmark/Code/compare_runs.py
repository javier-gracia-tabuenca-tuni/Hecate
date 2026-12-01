#!/usr/bin/env python3
"""
Compare benchmark runs of our system (different settings) with each other and with pantheon.
Reads the summary JSON of each run and writes Results/archive/runs_comparison_608q.md.

Usage: python3 compare_runs.py [--out Results/archive/X.md] [LABEL=SUMMARY_JSON ...]
  default: the two archived 608-query runs (Results/archive/)
"""

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent  # Code/
BASE = HERE.parent  # 4_Benchmark/
KEYS = [("A/all", "A. Curated (all)"), ("A/abbreviation", "  abbreviations"), ("A/eponym", "  eponyms"),
        ("A/lay", "  lay terms"), ("A/misspelling", "  misspellings"), ("B/all", "B. ICD names"),
        ("C/all", "C. Perturbed (all)"), ("C/typo", "  typo"), ("C/word_order", "  word order"),
        ("D/all", "D. Finnish")]


def main():
    args = sys.argv[1:]
    out_path = "Results/archive/runs_comparison_608q.md"
    if args[:1] == ["--out"]:
        out_path, args = args[1], args[2:]
    pairs = args or ["run1 (RETRIEVAL_QUERY)=Results/archive/run1_retrieval_query_608q/summary.json",
                             "run2 (RETRIEVAL_DOCUMENT)=Results/archive/run2_retrieval_document_608q/results_summary.json"]
    runs = {label: json.loads((BASE / path).read_text()) for label, path in (p.split("=", 1) for p in pairs)}
    first = next(iter(runs.values()))
    cols = [f"ours {label}" for label in runs] + ["pantheon"]
    out = ["# Benchmark: runs of our system vs pantheon", "",
           f"MRR per set (Hit@1 in brackets); the best per row in bold. Same {sum(first[f'{s}/all/ours']['n'] for s in 'ABCD')} "
           "queries; pantheon's responses are the same cached ones for every run.", "",
           "| Set | " + " | ".join(cols) + " |", "|---|" + "---|" * len(cols)]
    for key, name in KEYS:
        vals = [r[f"{key}/ours"] for r in runs.values()] + [first[f"{key}/pantheon"]]
        best = max(v["mrr"] for v in vals)
        cells = [(f"**{v['mrr']:.3f}**" if abs(v["mrr"] - best) < 5e-4 else f"{v['mrr']:.3f}") + f" ({v['hit1']:.2f})"
                 for v in vals]
        out.append(f"| {name} | " + " | ".join(cells) + " |")
    out += ["", "Paired comparison with pantheon (MRR ours − pantheon, 95% CI; Hit@1 only ours / only pantheon; McNemar p):", "",
            "| Set | " + " | ".join(runs) + " |", "|---|" + "---|" * len(runs)]
    for st in "ABCD":
        cells = []
        for r in runs.values():
            c = r.get(f"{st}/compare")
            cells.append(f"{c['mrr_diff']:+.3f} ({c['ci_low']:+.3f} to {c['ci_high']:+.3f}); "
                         f"{c['only_ours_hit1']}/{c['only_pantheon_hit1']}; p={c['mcnemar_p']:.2g}" if c else "–")
        out.append(f"| {st} | " + " | ".join(cells) + " |")
    out += ["", "Latency of ours (`/api/search_standard`): " + "; ".join(
        f"{label}: p50 {r['latency/ours']['p50']:.2f} s, p95 {r['latency/ours']['p95']:.2f} s" for label, r in runs.items())]
    (BASE / out_path).write_text("\n".join(out) + "\n")
    print("\n".join(out))


if __name__ == "__main__":
    main()
