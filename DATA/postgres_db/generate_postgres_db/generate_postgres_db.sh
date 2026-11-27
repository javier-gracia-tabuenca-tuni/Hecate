#!/bin/bash
# Builds the Hecate vocabulary database and dumps it to ../output_postgres_db/.
#
#   1. unzip the vocabulary CSVs (DATA/input_vocabulary) into ./work/
#   2. start a temporary Postgres container and load them (load_csv.sh)
#   3. check row counts against the CSV files and collect stats
#   4. pg_dump -Fc -> output_postgres_db/hecate.pgdump
#   5. write output_postgres_db/README.md (stats) and log.txt
#
# Needs: docker, unzip, python3 with PyYAML. Run from anywhere:
#   ./generate_postgres_db.sh [--keep]     # --keep: keep ./work and the container
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
CONFIG="$DATA_DIR/data.yaml"
KEEP=false
[[ "${1:-}" == "--keep" ]] && KEEP=true

cfg() { python3 -c "import yaml,sys; d=yaml.safe_load(open('$CONFIG'))
for k in sys.argv[1].split('.'): d=d[k]
print(d)" "$1"; }

SCHEMA="$(cfg postgres_db.schema)"
DB="$(cfg postgres_db.database)"
PG_IMAGE="$(cfg postgres_db.postgres_image)"
ZIP="$DATA_DIR/$(cfg vocabulary.zip)"
PHOEBE="$DATA_DIR/$(cfg vocabulary.phoebe_csv)"
DUMP="$DATA_DIR/$(cfg postgres_db.output_dump)"
OUT_DIR="$(dirname "$DUMP")"
WORK="$SCRIPT_DIR/work"
CONTAINER="hecate-pg-build"

mkdir -p "$OUT_DIR"
exec > >(tee "$OUT_DIR/log.txt") 2>&1

STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "== generate_postgres_db started $STARTED"
echo "schema=$SCHEMA db=$DB image=$PG_IMAGE"
echo "zip=$ZIP"

# ── 1. Unzip ────────────────────────────────────────────────────────────────
t0=$SECONDS
rm -rf "$WORK"; mkdir -p "$WORK"
unzip -q "$ZIP" -d "$WORK"
cp "$PHOEBE" "$WORK/PHOEBE.csv"
chmod -R a+rX "$WORK"
T_UNZIP=$((SECONDS - t0))
echo "== unzipped in ${T_UNZIP}s"; ls -la "$WORK"

# ── 2. Temporary Postgres + load ────────────────────────────────────────────
t0=$SECONDS
docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
# Throwaway database: durability settings off for a faster bulk load
docker run -d --name "$CONTAINER" \
    -e POSTGRES_PASSWORD=build_only -e POSTGRES_DB="$DB" \
    -v "$WORK":/data:ro -v "$SCRIPT_DIR":/scripts:ro \
    "$PG_IMAGE" \
    -c fsync=off -c synchronous_commit=off -c full_page_writes=off \
    -c maintenance_work_mem=1GB -c max_wal_size=8GB >/dev/null
echo "== waiting for Postgres"
# TCP only answers once the image's init phase is over and the real server runs
until docker exec "$CONTAINER" psql -h 127.0.0.1 -U postgres -d "$DB" -c 'select 1' >/dev/null 2>&1; do sleep 2; done

docker exec -e VOCAB_SCHEMA="$SCHEMA" -e POSTGRES_DB="$DB" "$CONTAINER" bash /scripts/load_csv.sh
T_LOAD=$((SECONDS - t0))
echo "== loaded and indexed in ${T_LOAD}s"

q() { docker exec "$CONTAINER" psql -U postgres -d "$DB" -At -F $'\t' -c "$1"; }

# ── 3. Validate row counts and collect stats ────────────────────────────────
echo "== row counts (CSV vs database)"
TABLE_ROWS=""
FAILED=0
for pair in VOCABULARY:vocabulary DOMAIN:domain CONCEPT_CLASS:concept_class RELATIONSHIP:relationship \
            CONCEPT:concept CONCEPT_RELATIONSHIP:concept_relationship CONCEPT_SYNONYM:concept_synonym \
            CONCEPT_ANCESTOR:concept_ancestor DRUG_STRENGTH:drug_strength PHOEBE:phoebe; do
    f=${pair%%:*}; t=${pair##*:}
    csv=$(( $(wc -l < "$WORK/$f.csv") - 1 ))
    db=$(q "select count(*) from $SCHEMA.$t")
    ok="✅"; [[ "$csv" == "$db" ]] || { ok="❌"; FAILED=1; }
    echo "$t csv=$csv db=$db $ok"
    TABLE_ROWS+="| \`$t\` | $(printf "%'d" "$csv") | $(printf "%'d" "$db") | $ok |"$'\n'
done

N_CUSTOM=$(q "select count(*) from $SCHEMA.concept where concept_id > 2000000000")
N_FI_SYN=$(q "select count(*) from $SCHEMA.concept_synonym where language_concept_id = 4181730")
N_FI_SYN_CUSTOM=$(q "select count(*) from $SCHEMA.concept_synonym where language_concept_id = 4181730 and concept_id > 2000000000")
N_CUSTOM_MAPS=$(q "select count(distinct concept_id_1) from $SCHEMA.concept_relationship where concept_id_1 > 2000000000 and relationship_id = 'Maps to'")
CUSTOM_BY_VOCAB=$(q "select '| ' || c.vocabulary_id || ' | ' || count(*) || ' | ' || count(s.concept_id) || ' | ' || count(m.concept_id_1) || ' |'
    from $SCHEMA.concept c
    left join (select distinct concept_id from $SCHEMA.concept_synonym where language_concept_id = 4181730) s on s.concept_id = c.concept_id
    left join (select distinct concept_id_1 from $SCHEMA.concept_relationship where relationship_id = 'Maps to') m on m.concept_id_1 = c.concept_id
    where c.concept_id > 2000000000 group by c.vocabulary_id order by count(*) desc")
SYN_BY_LANG=$(q "select '| ' || s.language_concept_id || ' | ' || coalesce(c.concept_name, '?') || ' | ' || count(*) || ' |'
    from $SCHEMA.concept_synonym s left join $SCHEMA.concept c on c.concept_id = s.language_concept_id
    group by s.language_concept_id, c.concept_name order by count(*) desc limit 10")
DB_SIZE=$(q "select pg_size_pretty(pg_database_size('$DB'))")

# ── 4. Dump ─────────────────────────────────────────────────────────────────
t0=$SECONDS
echo "== pg_dump -> $DUMP"
docker exec "$CONTAINER" pg_dump -Fc -U postgres "$DB" > "$DUMP"
T_DUMP=$((SECONDS - t0))
DUMP_SIZE=$(du -h "$DUMP" | cut -f1)
echo "== dumped in ${T_DUMP}s, size $DUMP_SIZE"

if ! $KEEP; then
    docker rm -f "$CONTAINER" >/dev/null
    rm -rf "$WORK"
fi

FINISHED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
STATUS="✅ all row counts match"; [[ $FAILED == 0 ]] || STATUS="❌ row count mismatch, see table"

# ── 5. README with stats ────────────────────────────────────────────────────
cat > "$OUT_DIR/README.md" <<EOF
# Output: Postgres vocabulary database

Generated by \`../generate_postgres_db/generate_postgres_db.sh\`. The full run log is in \`log.txt\`.

- \`hecate.pgdump\`: \`pg_dump -Fc\` of database \`$DB\`, schema \`$SCHEMA\`. The Hecate container restores it into its own Postgres on first start.
- \`log.txt\`: log of the last run.

## Run

| | |
|---|---|
| Started / finished (UTC) | $STARTED / $FINISHED |
| Input | \`$(basename "$ZIP")\` + \`$(basename "$PHOEBE")\` |
| Postgres image | \`$PG_IMAGE\` |
| Time: unzip / load and index / dump | ${T_UNZIP}s / ${T_LOAD}s / ${T_DUMP}s |
| Database size / dump size | $DB_SIZE / $DUMP_SIZE |
| Validation | $STATUS |

## Rows per table

| Table | CSV rows | Database rows | Match |
|---|---|---|---|
$TABLE_ROWS
## FinOMOP custom concepts (concept_id > 2,000,000,000)

- Custom concepts: $(printf "%'d" "$N_CUSTOM")
- Finnish synonyms (language 4181730): $(printf "%'d" "$N_FI_SYN") in total, $(printf "%'d" "$N_FI_SYN_CUSTOM") on custom concepts
- Custom concepts with a "Maps to" relationship: $(printf "%'d" "$N_CUSTOM_MAPS")

| Vocabulary | Custom concepts | With Finnish synonym | With "Maps to" |
|---|---|---|---|
$CUSTOM_BY_VOCAB

## Synonyms by language (top 10)

| language_concept_id | Language | Synonyms |
|---|---|---|
$SYN_BY_LANG
EOF

echo "== done ($STATUS). README: $OUT_DIR/README.md"
[[ $FAILED == 0 ]]
