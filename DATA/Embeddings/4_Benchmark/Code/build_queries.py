#!/usr/bin/env python3
"""
Build the benchmark query sets (queries/benchmark_queries.csv).

  A  curated (queries/set_A_curated.csv): lay terms, eponyms, abbreviations, misspellings
     -> standard concept resolved by name (SNOMED Condition preferred)
  B  English names of ICD10 / ICD9CM codes used in FinnGen -> their "Maps to" standard concepts
  C  perturbed names of standard concepts used in FinnGen (typo, word order), not present
     verbatim in the index -> the original concept
  D  Finnish synonyms of FinOMOP codes used in FinnGen -> their "Maps to" standard concepts

Usage: python build_queries.py --vocab-dir DIR [--counts PATH] [--seed 42]
  DIR holds CONCEPT.csv, CONCEPT_SYNONYM.csv, CONCEPT_RELATIONSHIP.csv (from the FinOMOP zip).
"""

import argparse
import csv
import hashlib
import json
import random
from pathlib import Path

import duckdb

HERE = Path(__file__).resolve().parent  # Code/
BASE = HERE.parent  # 4_Benchmark/
FINNISH = 4181730
N_B, N_C_PER_TYPE, N_D = 200, 100, 150


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vocab-dir", required=True, type=Path)
    ap.add_argument("--counts", type=Path,
                    default=BASE.parents[1] / "Counts/record_counts/ConceptRecordCounts.json")
    ap.add_argument("--seed", type=int, default=42)
    args = ap.parse_args()
    rng = random.Random(args.seed)

    con = duckdb.connect()
    con.execute("SET memory_limit='6GB'")
    opts = "delim='\t', quote='', escape='', header=true, all_varchar=true"
    v = args.vocab_dir
    con.execute(f"CREATE VIEW concept AS SELECT * FROM read_csv('{v / 'CONCEPT.csv'}', {opts})")
    con.execute(f"CREATE VIEW synonym AS SELECT * FROM read_csv('{v / 'CONCEPT_SYNONYM.csv'}', {opts})")
    con.execute(f"""CREATE TABLE maps AS
        SELECT r.concept_id_1 AS src, c.concept_id AS tgt, c.concept_name AS tgt_name
        FROM read_csv('{v / 'CONCEPT_RELATIONSHIP.csv'}', {opts}) r
        JOIN concept c ON c.concept_id = r.concept_id_2
        WHERE r.relationship_id = 'Maps to' AND coalesce(r.invalid_reason, '') = ''
          AND c.standard_concept = 'S' AND coalesce(c.invalid_reason, '') = ''""")
    counts = json.load(open(args.counts))
    con.execute("CREATE TABLE counts (concept_id VARCHAR, n BIGINT)")
    con.executemany("INSERT INTO counts VALUES (?, ?)",
                    [(k, v["n"] if isinstance(v, dict) else v) for k, v in counts.items()])
    # every text Hecate indexes (names + synonyms), lowercase: used to flag exact matches
    con.execute("""CREATE TABLE indexed AS
        SELECT DISTINCT lower(concept_name) AS t FROM concept
        UNION SELECT DISTINCT lower(concept_synonym_name) FROM synonym""")
    log = lambda m: print(m, flush=True)
    rows = []

    def targets_of(src_ids):
        out = {}
        for src, tgt, name in con.execute("SELECT src, tgt, tgt_name FROM maps WHERE src IN (SELECT unnest(?))",
                                          [list(src_ids)]).fetchall():
            out.setdefault(src, []).append((tgt, name))
        return out

    # ── A: curated ───────────────────────────────────────────────────────────
    with open(HERE / "queries/set_A_curated.csv") as f:
        curated = list(csv.DictReader(f))
    for q in curated:
        cands = con.execute("""SELECT concept_id, concept_name, vocabulary_id, domain_id FROM concept
            WHERE lower(concept_name) = lower(?) AND standard_concept = 'S' AND coalesce(invalid_reason, '') = ''
            ORDER BY (vocabulary_id = 'SNOMED') DESC, (domain_id = 'Condition') DESC""", [q["target_name"]]).fetchall()
        if not cands:  # fall back to a synonym of a standard concept (e.g. "Chickenpox" -> Varicella)
            cands = con.execute("""SELECT c.concept_id, c.concept_name, c.vocabulary_id, c.domain_id FROM synonym s
                JOIN concept c ON c.concept_id = s.concept_id
                WHERE lower(s.concept_synonym_name) = lower(?) AND c.standard_concept = 'S'
                  AND coalesce(c.invalid_reason, '') = ''
                ORDER BY (c.vocabulary_id = 'SNOMED') DESC, (c.domain_id = 'Condition') DESC""",
                                [q["target_name"]]).fetchall()
            if cands:
                log(f"A: {q['target_name']!r} resolved via synonym to {cands[0][1]!r}")
        if not cands:
            log(f"A: UNRESOLVED target {q['target_name']!r} for {q['query']!r} (skipped)")
            continue
        if len(cands) > 1:
            log(f"A: {len(cands)} candidates for {q['target_name']!r}, using {cands[0]}")
        rows.append(("A", q["category"], q["query"], [(cands[0][0], cands[0][1])]))

    # ── B: ICD10 / ICD9CM names used in FinnGen ──────────────────────────────
    src = con.execute("""SELECT c.concept_id, c.concept_name, c.vocabulary_id FROM concept c
        JOIN counts k ON k.concept_id = c.concept_id
        WHERE c.vocabulary_id IN ('ICD10', 'ICD9CM') AND c.concept_id IN (SELECT src FROM maps)
        ORDER BY c.concept_id""").fetchall()
    sample = rng.sample(src, min(N_B, len(src)))
    tmap = targets_of([s[0] for s in sample])
    for cid, name, vocab in sample:
        rows.append(("B", vocab, name, tmap[cid]))
    log(f"B: {len(sample)} of {len(src)} ICD10/ICD9CM concepts with FinnGen records")

    # ── C: perturbed standard names used in FinnGen ──────────────────────────
    std = con.execute("""SELECT c.concept_id, c.concept_name FROM concept c
        JOIN counts k ON k.concept_id = c.concept_id
        WHERE c.standard_concept = 'S' AND c.domain_id IN ('Condition', 'Procedure', 'Measurement', 'Observation')
          AND length(c.concept_name) BETWEEN 12 AND 80 AND c.concept_name LIKE '% %'
        ORDER BY c.concept_id""").fetchall()
    rng.shuffle(std)
    indexed_check = lambda t: con.execute("SELECT 1 FROM indexed WHERE t = lower(?)", [t]).fetchone() is not None
    made = {"typo": 0, "word_order": 0}
    for cid, name in std:
        kind = "typo" if made["typo"] < N_C_PER_TYPE else "word_order"
        if made[kind] >= N_C_PER_TYPE:
            break
        q = perturb(name, kind, rng)
        if q and q.lower() != name.lower() and not indexed_check(q):
            rows.append(("C", kind, q, [(cid, name)]))
            made[kind] += 1
    log(f"C: {made}")

    # ── D: Finnish synonyms of FinOMOP codes used in FinnGen ─────────────────
    fi = con.execute(f"""SELECT s.concept_id, s.concept_synonym_name FROM synonym s
        JOIN counts k ON k.concept_id = s.concept_id
        WHERE s.language_concept_id = '{FINNISH}' AND CAST(s.concept_id AS BIGINT) > 2000000000
          AND s.concept_id IN (SELECT src FROM maps)
        ORDER BY s.concept_id""").fetchall()
    sample = rng.sample(fi, min(N_D, len(fi)))
    tmap = targets_of([s[0] for s in sample])
    vocab_of = dict(con.execute("SELECT concept_id, vocabulary_id FROM concept WHERE concept_id IN (SELECT unnest(?))",
                                [[s[0] for s in sample]]).fetchall())
    for cid, name in sample:
        rows.append(("D", vocab_of[cid], name, tmap[cid]))
    log(f"D: {len(sample)} of {len(fi)} Finnish synonyms of used FinOMOP codes with Maps to")

    out = HERE / "queries/benchmark_queries.csv"
    with open(out, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["query_id", "set", "category", "query", "target_ids", "target_names", "exact_in_our_index"])
        for s, cat, q, tg in rows:
            # stable id from the query text, so adding queries keeps the cached responses valid
            w.writerow([f"{s}-{hashlib.md5(q.encode()).hexdigest()[:10]}", s, cat, q, "|".join(str(t) for t, _ in tg),
                        "|".join(n for _, n in tg), int(indexed_check(q))])
    log(f"Wrote {len(rows)} queries to {out}")


def perturb(name: str, kind: str, rng: random.Random):
    words = name.split()
    if kind == "typo":
        idx = [i for i, w in enumerate(words) if len(w) >= 5 and w.isalpha()]
        if not idx:
            return None
        i = rng.choice(idx)
        w = words[i]
        j = rng.randrange(1, len(w) - 2)
        op = rng.choice(["delete", "swap"])
        words[i] = w[:j] + w[j + 1:] if op == "delete" else w[:j] + w[j + 1] + w[j] + w[j + 2:]
        return " ".join(words)
    # word order: move the first word to the end ("Fracture of femur" -> "of femur Fracture" is odd),
    # so swap the two halves around "of"/"with"/"due to" when present, else reverse two adjacent words
    for sep in (" of ", " with ", " due to ", " in "):
        if sep in name:
            a, b = name.split(sep, 1)
            return f"{b} {a}"
    if len(words) < 2:
        return None
    i = rng.randrange(len(words) - 1)
    words[i], words[i + 1] = words[i + 1], words[i]
    return " ".join(words)


if __name__ == "__main__":
    main()
