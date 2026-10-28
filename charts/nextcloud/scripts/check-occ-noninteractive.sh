#!/usr/bin/env bash
set -euo pipefail

CHART_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

missing="$(
  rg -n '^[[:space:]]*php .*occ config:app:set' "${CHART_DIR}/templates" \
    | awk '!/--no-interaction/' \
    || true
)"

if [[ -n "${missing}" ]]; then
  echo "Chart-managed config:app:set commands must include --no-interaction:" >&2
  echo "${missing}" >&2
  exit 1
fi
