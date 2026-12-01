#!/bin/bash
# Prepares Postgres before supervisord starts all services.
# On the first start (empty $PGDATA volume) it creates the cluster and restores
# the precomputed vocabulary dump; later starts skip this.
set -euo pipefail

PG_BIN=/usr/lib/postgresql/17/bin

mkdir -p "$PGDATA" /run/postgresql
chown -R postgres:postgres "$PGDATA" /run/postgresql
chmod 700 "$PGDATA"

if [ ! -s "$PGDATA/PG_VERSION" ]; then
    echo "== First start: initialising Postgres and restoring $PG_DUMP_PATH"
    [ -f "$PG_DUMP_PATH" ] || { echo "ERROR: $PG_DUMP_PATH not found (mount DATA/xCopyToPostgres/output_postgres_db)"; exit 1; }

    pwfile=$(mktemp); echo "$PG__PASSWORD" > "$pwfile"; chown postgres "$pwfile"
    su postgres -c "$PG_BIN/initdb -D '$PGDATA' --username=postgres --pwfile='$pwfile' --auth-local=trust --auth-host=scram-sha-256 --encoding=UTF8"
    rm -f "$pwfile"
    echo "listen_addresses = '127.0.0.1'" >> "$PGDATA/postgresql.conf"

    su postgres -c "$PG_BIN/pg_ctl -D '$PGDATA' -o '-c listen_addresses=' -w start"
    su postgres -c "psql -v ON_ERROR_STOP=1 -c 'CREATE DATABASE $PG__DBNAME;'"
    # Roles are global objects, not part of pg_dump
    su postgres -c "psql -v ON_ERROR_STOP=1 -d $PG__DBNAME" <<'EOSQL'
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'hecate_app') THEN
    CREATE ROLE hecate_app WITH LOGIN PASSWORD 'hecate_app_password'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'hecate_readonly') THEN
    CREATE ROLE hecate_readonly WITH LOGIN PASSWORD 'hecate_readonly_password'; END IF;
END $$;
EOSQL
    echo "== Restoring (takes several minutes)"
    su postgres -c "pg_restore --jobs=$(nproc) --dbname=$PG__DBNAME '$PG_DUMP_PATH'"
    su postgres -c "$PG_BIN/pg_ctl -D '$PGDATA' -m fast -w stop"
    echo "== Restore complete"
fi

exec "$@"
