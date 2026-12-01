# Postgres database

**Step:** load the vocabulary tables into Postgres and dump the result. Hecate's API reads the database at runtime for
concept details, relationships ("Maps to"), ancestors/descendants and PHOEBE recommendations.

| Folder / file | Purpose |
|---|---|
| `generate_postgres_db/generate_postgres_db.sh` | Runs the whole step: unzips the input into `work/`, starts a temporary Postgres container, loads, checks row counts, dumps, and writes the output README and log |
| `generate_postgres_db/01-init-users-and-schema.sql` | Creates the schema and the `hecate_app` / `hecate_readonly` roles |
| `generate_postgres_db/02-create-tables.sql` | OMOP vocabulary tables + `phoebe` (names and codes as TEXT; FinOMOP codes exceed the OHDSI length limits) |
| `generate_postgres_db/03-create-indexes.sql` | Indexes for the API's lookups |
| `generate_postgres_db/load_csv.sh` | Runs inside the container; loads each CSV and stops on the first error |
| `output_postgres_db/` | Output: `hecate.pgdump`, `README.md` (stats), `log.txt` |

```bash
DATA/xCopyToPostgres/generate_postgres_db/generate_postgres_db.sh          # needs docker, unzip, python3 + PyYAML
```

Settings (schema name, Postgres version) come from `DATA/data.yaml`. The Postgres version must match the one in the
Hecate image (17).
