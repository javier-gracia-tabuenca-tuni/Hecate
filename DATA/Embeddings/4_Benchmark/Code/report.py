#!/usr/bin/env python3
"""
Compute metrics from Results/results.csv and write them into README.md (between the
RESULTS markers), Results/summary.json, and RESULTS.md (summary + per-query
details with each system's rank and top 3, read from Results/raw/).

Per set (and category) and system: Hit@1, Hit@5, Hit@10, MRR (reciprocal rank, 0 if the
target is not in the top 100), share not found, latency p50/p95. Only queries whose target
exists in BOTH systems are scored. Paired comparison ours vs pantheon: bootstrap 95% CI of the
MRR difference and an exact McNemar test on Hit@1.

Standard library only. Usage: python3 report.py
"""

import csv
import json
import math
import random
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent  # Code/
BASE = HERE.parent  # 4_Benchmark/
SETS = {"A": "Curated (omop-emb style)", "B": "ICD10/ICD9CM names → standard", "C": "Perturbed standard names",
        "D": "Finnish synonyms → standard"}


def metrics(ranks):
    n = len(ranks)
    hit = lambda k: sum(1 for r in ranks if r is not None and r <= k) / n
    return {"n": n, "hit1": hit(1), "hit5": hit(5), "hit10": hit(10),
            "mrr": sum(1 / r for r in ranks if r is not None) / n,
            "not_found": sum(1 for r in ranks if r is None) / n}


def pct(values, p):
    v = sorted(values)
    return v[min(len(v) - 1, int(round(p / 100 * (len(v) - 1))))] if v else float("nan")


def mcnemar(b, c):
    """Exact two-sided McNemar p-value (binomial on the discordant pairs)."""
    n = b + c
    if n == 0:
        return 1.0
    k = min(b, c)
    p = sum(math.comb(n, i) for i in range(k + 1)) / 2 ** n
    return min(1.0, 2 * p)


def compare(pairs, rng):
    """pairs: list of (rank_ours, rank_pantheon)."""
    rr = lambda r: 1 / r if r is not None else 0.0
    diffs = [rr(a) - rr(b) for a, b in pairs]
    boots = sorted(sum(rng.choice(diffs) for _ in diffs) / len(diffs) for _ in range(2000))
    h1 = lambda r: r is not None and r <= 1
    b = sum(1 for a, p in pairs if h1(a) and not h1(p))
    c = sum(1 for a, p in pairs if h1(p) and not h1(a))
    return {"mrr_diff": sum(diffs) / len(diffs), "ci_low": boots[50], "ci_high": boots[1949],
            "only_ours_hit1": b, "only_pantheon_hit1": c, "mcnemar_p": mcnemar(b, c)}


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--results", default="Results/results.csv")
    ap.add_argument("--ours-name", default="ours", help="raw-response folder of our system (for the top 3)")
    ap.add_argument("--md", default="RESULTS.md")
    ap.add_argument("--title", default="", help="extra text for the results.md title, e.g. the setting")
    ap.add_argument("--no-readme", action="store_true", help="don't update README.md / summary.json")
    global ARGS
    ARGS = ap.parse_args()
    rows = list(csv.DictReader(open(BASE / ARGS.results)))
    by_q = defaultdict(dict)
    for r in rows:
        by_q[r["query_id"]][r["system"]] = r
    rank = lambda r: int(r["rank"]) if r["rank"] else None
    scored = {qid: s for qid, s in by_q.items()
              if all(s[x]["status"] == "200" and s[x]["target_present"] == "1" for x in ("ours", "pantheon"))}
    excluded = len(by_q) - len(scored)
    rng = random.Random(0)

    groups = defaultdict(list)
    for qid, s in scored.items():
        groups[(s["ours"]["set"], "all")].append(s)
        groups[(s["ours"]["set"], s["ours"]["category"])].append(s)
    summary, lines = {}, []
    lines.append("| Set | Category | n | System | Hit@1 | Hit@5 | Hit@10 | MRR | Not found | Exact match (top score 1.0) |")
    lines.append("|---|---|---|---|---|---|---|---|---|---|")
    for (st, cat) in sorted(groups, key=lambda k: (k[0], k[1] != "all", k[1])):
        g = groups[(st, cat)]
        if cat != "all" and st in ("B", "D"):
            continue  # per-vocabulary breakdown is not interesting here
        ms = {system: metrics([rank(s[system]) for s in g]) for system in ("ours", "pantheon")}
        best_mrr = max(m["mrr"] for m in ms.values())
        for system in ("ours", "pantheon"):
            m = ms[system]
            exact = sum(1 for s in g if s[system]["top_score"] and float(s[system]["top_score"]) >= 0.9999) / len(g)
            summary[f"{st}/{cat}/{system}"] = {**m, "exact_top": exact}
            label = f"**{st}. {SETS[st]}**" if cat == "all" else ""
            # bold only the higher MRR of the two systems (neither when tied)
            tied = abs(ms["ours"]["mrr"] - ms["pantheon"]["mrr"]) < 5e-4
            wins = m["mrr"] == best_mrr and not tied
            mrr = f"**{m['mrr']:.3f}**" if wins else f"{m['mrr']:.3f}"
            name = f"**{system}**" if wins else system  # the system with the higher MRR is bold too
            lines.append(f"| {label if system == 'ours' else ''} | {cat if system == 'ours' else ''} | "
                         f"{m['n'] if system == 'ours' else ''} | {name} | {m['hit1']:.2f} | {m['hit5']:.2f} | "
                         f"{m['hit10']:.2f} | {mrr} | {m['not_found']:.2f} | {exact:.2f} |")

    comp = ["| Set | n | MRR ours − pantheon (95% CI) | Hit@1 only ours / only pantheon | McNemar p |", "|---|---|---|---|---|"]
    for st in sorted(SETS):
        g = groups.get((st, "all"))
        if not g:
            continue
        c = compare([(rank(s["ours"]), rank(s["pantheon"])) for s in g], rng)
        summary[f"{st}/compare"] = c
        comp.append(f"| {st}. {SETS[st]} | {len(g)} | {c['mrr_diff']:+.3f} ({c['ci_low']:+.3f} to {c['ci_high']:+.3f}) | "
                    f"{c['only_ours_hit1']} / {c['only_pantheon_hit1']} | {c['mcnemar_p']:.3g} |")

    lat = ["| System | p50 | p95 | max |", "|---|---|---|---|"]
    for system in ("ours", "pantheon"):
        v = [float(r["latency_s"]) for r in rows if r["system"] == system and r["status"] == "200"]
        lat.append(f"| {system} | {pct(v, 50):.2f} s | {pct(v, 95):.2f} s | {max(v):.2f} s |")
        summary[f"latency/{system}"] = {"p50": pct(v, 50), "p95": pct(v, 95), "max": max(v)}

    missing = defaultdict(int)
    for qid, s in by_q.items():
        for x in ("ours", "pantheon"):
            if s[x]["status"] != "200":
                missing[f"{x} error"] += 1
            elif s[x]["target_present"] == "0":
                missing[f"target not in {x}"] += 1

    block = "\n".join([
        "<!-- RESULTS:START (generated by report.py) -->",
        f"Scored queries: **{len(scored)}** of {len(by_q)}. Excluded {excluded}: "
        + (", ".join(f"{k} {v}" for k, v in sorted(missing.items())) or "none") + ".",
        "", "### Retrieval", "", *lines, "", "### Paired comparison", "", *comp, "",
        "### Latency (`/api/search_standard`, limit 100, as measured from the VM)", "", *lat,
        "<!-- RESULTS:END -->"])
    if not ARGS.no_readme:
        readme = BASE / "README.md"
        text = readme.read_text()
        a, b = text.index("<!-- RESULTS:START"), text.index("<!-- RESULTS:END -->") + len("<!-- RESULTS:END -->")
        readme.write_text(text[:a] + block + text[b:])
        (BASE / "Results/summary.json").write_text(json.dumps(summary, indent=1))
    else:
        (BASE / ARGS.md.replace(".md", "_summary.json")).write_text(json.dumps(summary, indent=1))
    write_results_md(block, by_q, scored, rank)
    print(block)


def top3(system, qid):
    """Top 3 concepts (score, name, vocabulary) from the cached raw response."""
    raw = BASE / f"Results/raw/{ARGS.ours_name if system == 'ours' else system}/{qid}.json"
    if not raw.exists():
        return "(raw response not available)"
    d = json.loads(raw.read_text())
    if d["status"] != 200:
        return f"HTTP {d['status']}"
    best = {}
    for row in json.loads(d["body"]):
        for c in row["concepts"]:
            if c["concept_id"] not in best or row["score"] > best[c["concept_id"]][0]:
                best[c["concept_id"]] = (row["score"], c["concept_name"], c["vocabulary_id"])
    items = sorted(best.values(), key=lambda x: -x[0])[:3]
    return "<br>".join(f"{sc:.2f} {name[:45]} ({vocab})" for sc, name, vocab in items) or "(no results)"


def write_results_md(block, by_q, scored, rank):
    queries = {r["query_id"]: r for r in csv.DictReader(open(HERE / "queries/benchmark_queries.csv"))}
    fmt = lambda r: str(r) if r is not None else "–"
    out = [f"# Benchmark results: ours vs hecate.pantheon-hds.com{ARGS.title}", "",
           "Generated by `Code/report.py` from `Results/results.csv` and the cached responses in `Results/raw/`. Design and analysis: "
           "[`README.md`](README.md).", "",
           "## How to read the tables", "",
           "**Retrieval** (one row per set or category and system):", "",
           "- **n**: number of scored queries.",
           "- **Hit@1 / Hit@5 / Hit@10**: share of queries where the expected standard concept is ranked 1st / in the top 5 "
           "/ in the top 10.",
           "- **MRR** (mean reciprocal rank): average of 1/rank (rank 1 → 1, rank 2 → 0.5, …; 0 if not in the top 100). "
           "The main score; the higher of the two systems is in bold, and so is that system's name (neither when tied).",
           "- **Not found**: share of queries whose expected concept is not in the top 100.",
           "- **Exact match**: share of queries whose top result has score 1.0, i.e. the query text matched a concept name "
           "or synonym exactly (rather than through embedding similarity).", "",
           "**Paired comparison** (same queries for both systems):", "",
           "- **MRR ours − pantheon (95% CI)**: positive = ours better; the interval comes from 2,000 bootstrap resamples. "
           "If it includes 0, the difference is not significant.",
           "- **Hit@1 only ours / only pantheon**: queries where only one system ranks the expected concept first.",
           "- **McNemar p**: test on those two counts; below 0.05 = the Hit@1 difference is unlikely to be chance.", "",
           "**Latency**: response time of `/api/search_standard` (p50 = median, p95 = 95th percentile), measured from the VM.", "",
           "**Per-query tables** (sections A–D):", "",
           "- **Expected concept**: the standard concept(s) the query should find (several = any of them counts).",
           "- **Rank ours / Rank pantheon**: rank of the expected concept in each system (1 = first, – = not in the top 100); "
           "the better rank is in bold. Concepts with equal scores share a rank.",
           "- **Top 3**: each system's three best standard concepts as score, name (vocabulary). Scores are not comparable "
           "between systems: each embedding model spreads them differently.", "",
           block.replace("<!-- RESULTS:START (generated by report.py) -->", "").replace("<!-- RESULTS:END -->", ""), ""]
    for st, title in SETS.items():
        ids = [q for q in scored if q.startswith(st)]
        if not ids:
            continue
        if st == "A":
            show, note = ids, "All queries."
        else:
            show = [q for q in ids if rank(scored[q]["ours"]) != rank(scored[q]["pantheon"])]
            note = f"Only the {len(show)} of {len(ids)} queries where the two systems give a different rank."
        out += [f"## {st}. {title}", "", note, "",
                "| Query | Category | Expected concept | Rank ours | Rank pantheon | Top 3 ours | Top 3 pantheon |",
                "|---|---|---|---|---|---|---|"]
        for qid in sorted(show, key=lambda q: (queries[q]["category"], q)):
            q, s = queries[qid], scored[qid]
            ro, rp = rank(s["ours"]), rank(s["pantheon"])
            mark = lambda a, b: f"**{fmt(a)}**" if a is not None and (b is None or a < b) else fmt(a)
            target = q["target_names"].replace("|", " / ")[:60]
            out.append(f"| {q['query'][:50]} | {q['category']} | {target} | {mark(ro, rp)} | {mark(rp, ro)} | "
                       f"{top3('ours', qid)} | {top3('pantheon', qid)} |")
        out.append("")
    (BASE / ARGS.md).write_text("\n".join(out))


if __name__ == "__main__":
    main()
