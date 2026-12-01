#!/usr/bin/env bash
# Runs one step: loads the environment, clears the step's output folder in
# 3_Data/ and calls the step's script, script/<step_name>.R.
set -euo pipefail

# --- usage --------------------------------------------------------------------

usage() {
  cat <<EOF
Usage: $(basename "$0") [--run=source|standard] [-h|--help] [ENV]

  ENV          environment file ENVIRONMENTS/<ENV>.env to load (default: build)
  --run=RUN    the concept column the step works on: source or standard
               (all steps except CreateMeds)
  -h, --help   print this help and exit

Output: 3_Data/<step folder>/ (and /<RUN>/ when --run is given),
with <Step>.log, README.md and the step's local files.

Examples:
  $(basename "$0")                         # build environment
  $(basename "$0") --run=source preview    # source run in the sandbox
EOF
}

# --- arguments ----------------------------------------------------------------

ENV="build"
RUN=""
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    --run=*) RUN="${arg#--run=}" ;;
    -*) echo "unknown option: $arg" >&2; usage >&2; exit 1 ;;
    *) ENV="$arg" ;;
  esac
done
if [[ -n "$RUN" && "$RUN" != "source" && "$RUN" != "standard" ]]; then
  echo "--run must be source or standard, not '$RUN'" >&2; exit 1
fi

# --- paths --------------------------------------------------------------------

STEP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STEP_FOLDER="$(basename "$STEP_DIR")"
STEP_NAME="${STEP_FOLDER#*_}"
ROOT="$(dirname "$STEP_DIR")"
SCRIPT_NAME="$(echo "$STEP_NAME" | sed -E 's/([a-z0-9])([A-Z])/\1_\2/g' | tr '[:upper:]' '[:lower:]')"
SCRIPT="$STEP_DIR/script/$SCRIPT_NAME.R"
OUT_DIR="$(dirname "$ROOT")/3_Data/$STEP_FOLDER"
[[ -n "$RUN" ]] && OUT_DIR="$OUT_DIR/$RUN"

# --- environment --------------------------------------------------------------

ENV_FILE="$ROOT/ENVIRONMENTS/$ENV.env"
if [[ ! -f "$ENV_FILE" ]]; then
  echo "environment file not found: $ENV_FILE (copy ENVIRONMENTS/$ENV.template.env)" >&2; exit 1
fi
set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a
RSCRIPT="${RSCRIPT:-Rscript}"
for v in GOOGLE_CLOUD_PROJECT DATASET_OMOP DATASET_WRITE OUTPUT_PREFIX; do
  if [[ -z "${!v:-}" ]]; then echo "$v is not set in $ENV_FILE" >&2; exit 1; fi
done

# --- inputs -------------------------------------------------------------------

if [[ ! -f "$SCRIPT" ]]; then echo "step script not found: $SCRIPT" >&2; exit 1; fi

# --- output folder ------------------------------------------------------------

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

# --- run ----------------------------------------------------------------------

cd "$STEP_DIR"
"$RSCRIPT" "$SCRIPT" --env="$ENV" --run="$RUN" --out="$OUT_DIR" --root="$ROOT"
