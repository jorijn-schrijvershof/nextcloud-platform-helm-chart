#!/usr/bin/env bash
# Regeneration helper for charts/nextcloud/values.schema.json.
#
# The schema is intentionally hand-authored — there is no upstream tool
# that produces a faithful Draft-07 schema from a Helm values.yaml with
# our comment conventions. This script's job is to assert that the schema
# stays consistent with the values file by running helm lint --strict
# against the chart's ci values-minimal.yaml.
#
# Run before committing any values.yaml change.

set -euo pipefail

cd "$(dirname "$0")/.."

echo "Linting chart with values.schema.json enforcement..."
helm lint . --strict

echo "Rendering with ci/values-minimal.yaml (schema validated)..."
helm template testrelease . -f ci/values-minimal.yaml > /dev/null

echo "Rendering with empty values (must fail with required-field errors)..."
if helm template testrelease . > /dev/null 2>&1; then
  echo "ERROR: empty values should fail schema validation but didn't"
  exit 1
fi

echo "Schema OK."
