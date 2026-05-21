#!/bin/sh
set -e

echo "Generating concept index..."
/usr/local/bin/write_pairs

echo "Starting nginx..."
nginx

echo "Starting Hecate API..."
exec "$@"
