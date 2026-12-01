#!/bin/bash
# Loads the vocabulary CSVs into $VOCAB_SCHEMA. Runs inside the temporary
# Postgres container started by generate_postgres_db.sh.
#   /data     unzipped vocabulary CSVs (+ PHOEBE.csv)
#   /scripts  this folder
# Stops at the first error: a failed COPY must not silently leave a table empty.
set -euo pipefail

: "${VOCAB_SCHEMA:?}" "${POSTGRES_DB:?}"
PSQL=(psql -v ON_ERROR_STOP=1 --username postgres --dbname "$POSTGRES_DB" -v VOCAB_SCHEMA="$VOCAB_SCHEMA")

"${PSQL[@]}" -f /scripts/01-init-users-and-schema.sql
"${PSQL[@]}" -f /scripts/02-create-tables.sql

# OMOP vocabulary files are tab-separated and unquoted; QUOTE E'\b' disables quote handling.
load_tab() {
    local file=$1 table=$2
    echo "Loading $file -> ${VOCAB_SCHEMA}.${table}"
    "${PSQL[@]}" -c "\\timing on" -c "COPY ${VOCAB_SCHEMA}.${table} FROM '/data/${file}' WITH (FORMAT CSV, HEADER true, DELIMITER E'\\t', QUOTE E'\\b', ENCODING 'UTF8');"
}

load_tab VOCABULARY.csv           vocabulary
load_tab DOMAIN.csv               domain
load_tab CONCEPT_CLASS.csv        concept_class
load_tab RELATIONSHIP.csv         relationship
load_tab CONCEPT.csv              concept
load_tab CONCEPT_RELATIONSHIP.csv concept_relationship
load_tab CONCEPT_SYNONYM.csv      concept_synonym
load_tab CONCEPT_ANCESTOR.csv     concept_ancestor
load_tab DRUG_STRENGTH.csv        drug_strength

# PHOEBE.csv (Hecate-specific) is comma-separated
echo "Loading PHOEBE.csv -> ${VOCAB_SCHEMA}.phoebe"
"${PSQL[@]}" -c "\\timing on" -c "COPY ${VOCAB_SCHEMA}.phoebe FROM '/data/PHOEBE.csv' WITH (FORMAT CSV, HEADER true, DELIMITER ',', ENCODING 'UTF8');"

echo "Creating indexes"
"${PSQL[@]}" -c "\\timing on" -f /scripts/03-create-indexes.sql
