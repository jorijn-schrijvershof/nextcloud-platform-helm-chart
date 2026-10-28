# Contributing

This project is pre-1.0. Breaking changes are allowed when they reduce future
ambiguity, but they require migration notes, chart minor version bumps,
and tests.

Public docs describe current state. Do not add non-public cluster details or
local hostnames to public docs.

For chart changes:

- add or update focused `helm-unittest` coverage for behavioral changes;
- regenerate `charts/nextcloud/values.schema.json` after `values.yaml` schema
  changes;
- run `helm-docs --chart-search-root=charts` after README or values comments
  change;
- keep examples non-secret and renderable with
  `charts/nextcloud/ci/values-minimal.yaml`;
- keep chart runtime assumptions limited to the published image contract.
