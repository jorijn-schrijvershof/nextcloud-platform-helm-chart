# AGENTS.md

This file gives agents the rules for working in the public chart repository.
Read it before editing chart templates, values, schema, tests, docs, examples,
or release docs.

## Repository Scope

This repository owns the highly opinionated public Nextcloud Helm chart:
templates, values, schema, helm-unittest suites, chart-scoped docs, examples,
and release packaging.

It does not own custom image build scripts.

## Chart Rules

1. Secrets come from `existingSecret` or `valueFrom.secretKeyRef`. Never
   generate Secrets in templates and never accept plaintext credentials in
   `values.yaml`.
2. `values.schema.json` is the public API contract. Edit `values.yaml`, run
   `charts/nextcloud/scripts/gen-schema.sh`, and commit both files together.
3. Workload subtrees keep the same public shape. Deployments expose the full
   deployment shape; Jobs and CronJobs expose the pod-level parts and document
   deliberate asymmetry inline.
4. Workload inheritance goes through `nextcloud.mergeWorkload`. Do not read
   `.Values.global.*` directly in workload templates.
5. `_validate.tpl` is the only template that calls `fail`.
6. Helm hook Jobs need `hook-weight` and a documented `hook-delete-policy`.
   Use `before-hook-creation` only for fixed-name Jobs.
7. Three-way-merge fields that the upgrade orchestrator mutates at runtime must
   always render with default desired values.
8. Names come from `nextcloud.componentName`; selector labels come from
   `nextcloud.selectorLabels`.
9. Every main container has startup, liveness, and readiness probes.
10. Every Deployment, Job, and CronJob exposes extension hooks: `extraEnv`,
    `extraVolumes`, `extraVolumeMounts`, `extraInitContainers`,
    `extraContainers`, `podAnnotations`, and `podLabels`.
11. `readOnlyRootFilesystem: true` is the default. Document any exception.
12. A new `*.config.php` key only takes effect when the file is also mounted
    through `nextcloud.configVolumeMounts` with an explicit `subPath`.
13. The chart consumes only stable runtime image contract paths. Do not exec
    architecture-specific app internals.
14. Public docs describe current state. Do not reference private clusters or
    local hostnames.
15. Runbook and chart-doc URLs in rendered output and public docs must point
    at the canonical repository on code.jorijn.dev.

## Commit Hygiene

Every commit on `main` must use a valid Conventional Commit subject:

```text
<type>[optional scope]: <description>
```

Use lowercase types such as `feat`, `fix`, `deps`, `ci`, `docs`, `test`, or
`chore`. Do not push title-case or free-form subjects such as
`Fix chart release checks`.

When merging UI-created PRs, squash/reword the merge commit title before merge
so the subject is conventional.

## Required Checks

```bash
helm-docs --chart-search-root=charts
git diff --exit-code charts/nextcloud/README.md
helm lint --strict charts/nextcloud -f charts/nextcloud/ci/values-minimal.yaml
helm unittest charts/nextcloud
charts/nextcloud/scripts/gen-schema.sh
git diff --exit-code charts/nextcloud/values.schema.json
charts/nextcloud/scripts/check-occ-noninteractive.sh
helm template testrelease charts/nextcloud \
  -f charts/nextcloud/ci/values-minimal.yaml \
  >/tmp/nextcloud-render.yaml
for f in examples/*.yaml; do
  helm template testrelease charts/nextcloud \
    -f charts/nextcloud/ci/values-minimal.yaml \
    -f "$f" \
    >/tmp/nextcloud-example.yaml
done
```

## Current Product Decisions

- Target Nextcloud: 32.0.10.
- Metrics for 1.0: NC32 serverinfo exporter.
- `trustedProxies`: empty by default; required when chart-managed routing is
  enabled.
- Image contract: required for every supported runtime image.
