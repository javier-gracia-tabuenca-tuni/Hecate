#!/usr/bin/env python3
"""
Check the Qdrant collections against the input vocabulary tables, and write the outputs
that need a full pass over the points:

  3_OutputEmbeddings/all_pairs.txt          concept_name_lower -> [point ids] (concepts), loaded by the API
  3_OutputEmbeddings/validation_report.txt  every check, PASS/FAIL
  3_OutputEmbeddings/README.md              stats of the build + validation summary

Checks (must match exactly; concepts dropped from truncated payloads are the only allowed gap):
  concepts    points == distinct concept_name; concept ids == CONCEPT.csv ids
  synonyms  points == distinct concept_synonym_name; (name, concept_id) pairs == CONCEPT_SYNONYM rows
  custom    all concept_id > 2,000,000,000 in concepts; all Finnish synonyms in synonyms
  vectors   collection size == configured dimensions; sampled vectors have that length

Usage: python validate_collections.py --work-dir work [--qdrant-url URL] [--output-dir DIR]
Exits 1 if any check fails.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

from qdrant_client import QdrantClient

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_collections import CONFIG, DEFAULT_OUTPUT_DIR, EMB, log, open_vocabulary  # noqa: E402

FINNISH = 4181730
CUSTOM_MIN = 2_000_000_000


def scroll(qdrant, collection, fields):
    offset = None
    while True:
        points, offset = qdrant.scroll(collection, limit=10000, offset=offset,
                                       with_payload=fields, with_vectors=False)
        yield from points
        if offset is None:
            break


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work-dir", required=True, type=Path)
    ap.add_argument("--qdrant-url", default=os.environ.get("QDRANT_URL", "http://localhost:6343"))
    ap.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT_DIR)
    args = ap.parse_args()
    out = args.output_dir
    qdrant = QdrantClient(url=args.qdrant_url, timeout=600)
    con = open_vocabulary(args.work_dir)
    checks = []  # (name, expected, actual, passed, note)

    def check(name, expected, actual, note="", ok=None):
        passed = (expected == actual) if ok is None else ok
        checks.append((name, expected, actual, passed, note))
        log(f"{'PASS' if passed else 'FAIL'}  {name}: expected {expected:,} actual {actual:,} {note}")

    # ── Expected values from the CSVs ────────────────────────────────────────
    log("Reading expected values from the CSVs")
    id_name = dict(con.sql("SELECT concept_id, concept_name FROM concept").fetchall())
    concept_ids = set(id_name)
    n_concept_names = con.sql("SELECT count(DISTINCT concept_name) FROM concept").fetchone()[0]
    syn_pairs = con.sql("""SELECT DISTINCT s.concept_synonym_name, s.concept_id FROM concept_synonym s
                           JOIN concept c ON c.concept_id = s.concept_id""").fetchall()
    n_syn_names = len({n for n, _ in syn_pairs})
    fi_names = {r[0] for r in con.sql(f"""SELECT DISTINCT s.concept_synonym_name FROM concept_synonym s
        JOIN concept c ON c.concept_id = s.concept_id WHERE s.language_concept_id = {FINNISH}""").fetchall()}
    custom_ids = {i for i in concept_ids if i > CUSTOM_MIN}
    custom_fi_pairs = set(con.sql(f"""SELECT DISTINCT concept_synonym_name, concept_id FROM concept_synonym
        WHERE language_concept_id = {FINNISH} AND concept_id > {CUSTOM_MIN}""").fetchall())

    # ── concepts ───────────────────────────────────────────────────────────────
    log("Scrolling 'concepts'")
    seen_ids, truncated, pairs, n_points = set(), [], defaultdict(list), 0
    for p in scroll(qdrant, "concepts", ["concept_name_lower", "concepts", "concepts_truncated", "concept_name"]):
        n_points += 1
        pairs[p.payload["concept_name_lower"]].append(str(p.id))
        seen_ids.update(c["concept_id"] for c in p.payload["concepts"])
        if p.payload.get("concepts_truncated"):
            truncated.append(p.payload["concept_name"])
    missing = concept_ids - seen_ids
    # concepts missing only because their name's payload was truncated
    trunc_names = set(truncated)
    missing_names = {i: id_name[i] for i in missing}
    unexplained = [i for i, n in missing_names.items() if n not in trunc_names]
    check("concepts points = distinct concept_name", n_concept_names, n_points)
    check("concepts concept ids = CONCEPT.csv rows", len(concept_ids), len(seen_ids),
          f"(missing {len(missing):,}, all from {len(truncated)} truncated payloads)" if not unexplained else
          f"(missing {len(missing):,}, {len(unexplained):,} NOT explained by truncation)",
          ok=not unexplained and not (seen_ids - concept_ids))
    check("custom concepts (id > 2B) in concepts", len(custom_ids), len(custom_ids & seen_ids))

    (out / "all_pairs.txt").write_text(json.dumps(pairs))
    n_pair_ids = sum(len(v) for v in pairs.values())
    check("all_pairs.txt point ids = concepts points", n_points, n_pair_ids, f"({len(pairs):,} lowercase names)")
    concepts_truncated = truncated

    # ── synonyms ─────────────────────────────────────────────────────────────
    log("Scrolling 'synonyms'")
    seen_pairs, seen_names, truncated, n_points = set(), set(), [], 0
    for p in scroll(qdrant, "synonyms", ["concept_name", "concepts", "concepts_truncated"]):
        n_points += 1
        name = p.payload["concept_name"]
        seen_names.add(name)
        seen_pairs.update((name, c["concept_id"]) for c in p.payload["concepts"])
        if p.payload.get("concepts_truncated"):
            truncated.append(name)
    expected_pairs = set(syn_pairs)
    missing_pairs = expected_pairs - seen_pairs
    unexplained = [m for m in missing_pairs if m[0] not in set(truncated)]
    check("synonyms points = distinct concept_synonym_name", n_syn_names, n_points)
    check("synonyms (name, concept_id) pairs = CONCEPT_SYNONYM rows", len(expected_pairs), len(seen_pairs),
          f"(missing {len(missing_pairs):,}, from {len(truncated)} truncated payloads)",
          ok=not unexplained and not (seen_pairs - expected_pairs))
    check("Finnish synonym names in synonyms", len(fi_names), len(fi_names & seen_names))
    check("Finnish synonyms on custom concepts", len(custom_fi_pairs), len(custom_fi_pairs & seen_pairs))
    syn_truncated = truncated

    # ── vectors ──────────────────────────────────────────────────────────────
    info = {}
    for c in ("concepts", "synonyms"):
        ci = qdrant.get_collection(c)
        info[c] = ci
        size = ci.config.params.vectors.size
        check(f"{c} vector size", EMB["dimensions"], size)
        sample, _ = qdrant.scroll(c, limit=100, with_vectors=True, with_payload=False)
        check(f"{c} sampled vectors with {EMB['dimensions']} dims", len(sample),
              sum(len(p.vector) == EMB["dimensions"] for p in sample))

    # ── Report ───────────────────────────────────────────────────────────────
    passed = all(c[3] for c in checks)
    now = datetime.now(timezone.utc).isoformat(timespec="seconds")
    lines = [f"Validation of Qdrant collections vs input vocabulary ({now})",
             f"Result: {'PASS' if passed else 'FAIL'}", ""]
    lines += [f"{'PASS' if ok else 'FAIL'}  {n}: expected {e:,}, actual {a:,} {note}" for n, e, a, ok, note in checks]
    lines += ["", "Truncated payloads (point kept, concepts list cut to fit Qdrant's request limit):"]
    lines += [f"  concepts: {n}" for n in concepts_truncated] + [f"  synonyms: {n}" for n in syn_truncated]
    (out / "validation_report.txt").write_text("\n".join(lines) + "\n")

    write_readme(out, checks, passed, info, now)
    log(f"Validation {'PASSED' if passed else 'FAILED'}; report in {out / 'validation_report.txt'}")
    sys.exit(0 if passed else 1)


def dir_size(path: Path) -> str:
    try:
        return subprocess.run(["du", "-sh", str(path)], capture_output=True, text=True).stdout.split()[0]
    except Exception:
        return "?"


def write_readme(out: Path, checks, passed, info, now):
    stats = {c: json.loads((out / f"build_stats_{c}.json").read_text())
             for c in ("concepts", "synonyms") if (out / f"build_stats_{c}.json").exists()}
    price = CONFIG["embeddings"]["price_usd_per_million_tokens"]
    eur = CONFIG["embeddings"]["usd_to_eur"]
    cost = {c: s.get("tokens", 0) / 1e6 * price * eur for c, s in stats.items()}
    rows = []
    for c, s in stats.items():
        hours = s["seconds"] / 3600
        rows.append(f"| `{c}` | {info[c].points_count:,} | {s['names_embedded']:,} | {s['concepts_in_payloads']:,} | "
                    f"{s['requests']:,} | {s['flushes']:,} | {s['retries']:,} | {len(s['truncated'])} | "
                    f"{hours:.2f} h | {s['names_embedded'] / max(s['seconds'], 1):,.0f} | {s['resumed']} | "
                    f"{s.get('tokens', 0):,} | € {cost[c]:,.2f} |")
    first = min((s["started"] for s in stats.values()), default="?")
    last = max((s.get("finished", "?") for s in stats.values()), default="?")
    check_rows = "\n".join(f"| {'✅' if ok else '❌'} | {n} | {e:,} | {a:,} | {note} |" for n, e, a, ok, note in checks)
    (out / "README.md").write_text(f"""# Output: embeddings

Generated by `../2_GenerateEmbeddings/build.sh` (`build_collections.py`, then `validate_collections.py`).
The full run log is in `log.txt`.

- `qdrant_storage/`: Qdrant {CONFIG['embeddings']['qdrant_image'].split(':')[-1]} storage with the `concepts` and `synonyms` collections ({dir_size(out / 'qdrant_storage')}). Mounted at `/data/embeddings` in the Hecate container.
- `all_pairs.txt`: concept_name_lower → point ids for `concepts` ({dir_size(out / 'all_pairs.txt')}), loaded by the API at startup.
- `validation_report.txt`: every check against the input tables.
- `build_stats_*.json`: raw build statistics.
- `log.txt`: log of the run.

## Run

| | |
|---|---|
| Model | `{EMB['model']}`, {EMB['dimensions']} dims, task type `{EMB['document_task_type']}`, text prefix `{EMB.get('text_prefix', '')!r}`, Vertex AI regions {', '.join(EMB.get('build_locations') or [CONFIG['gcp']['location']])} |
| Started / finished (UTC) | {first} / {last} |
| Total time | {sum(s["seconds"] for s in stats.values()) / 3600:.2f} h |
| Estimated cost | **€ {sum(cost.values()):,.2f}** ({sum(s.get("tokens", 0) for s in stats.values()):,} tokens × ${price} per 1M tokens × {eur} EUR/USD; the GCP bill is authoritative) |
| Validation ({now}) | {'✅ all checks pass' if passed else '❌ some checks fail'} |

| Collection | Points | Names embedded | Concepts in payloads | API requests | Batches (5,000–10,000 names) | Retries | Truncated payloads | Time | Names/s | Resumes | Tokens | Estimated cost |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
{chr(10).join(rows)}

Each API request embeds up to 250 names. Each point is one distinct name; its payload lists every concept with that name.

## Validation

| | Check | Expected | Actual | Note |
|---|---|---|---|---|
{check_rows}
""")


if __name__ == "__main__":
    main()
