# Nextcloud Platform Helm Chart

Unofficial, highly opinionated high-availability Helm chart for Nextcloud on
Kubernetes.

Built and maintained by [Jorijn Schrijvershof](https://jorijn.com).

This project is not affiliated with Nextcloud GmbH. It is built for operators
who want a contract-driven, high-availability Nextcloud runtime on Kubernetes
with external PostgreSQL, Redis, S3-compatible primary storage, rolling web
pods, dedicated background workloads, and a compliant Nextcloud FPM image.

## Status

**Proof of concept, not actively maintained.** This chart runs in production,
but it is published as a reference implementation. There is no support, no
release schedule, and no prebuilt runtime image: build your own from the
[image template](https://github.com/jorijn-schrijvershof/nextcloud-platform-image-template).
Issues and pull requests are welcome but may go unanswered. Forks are
encouraged.

## Repository Location

The canonical repository is:

- <https://github.com/jorijn-schrijvershof/nextcloud-platform-helm-chart>

## What This Repo Contains

- `charts/nextcloud/` - the Helm chart, chart docs, tests, and schema.
- `examples/` - non-secret example values for common install modes.

The chart is image-contract-driven. It is not a generic chart for arbitrary
Nextcloud images. See
[`charts/nextcloud/docs/image-contract.md`](charts/nextcloud/docs/image-contract.md)
for the runtime image contract.

## Why This Chart

Use this chart instead of a general-purpose community chart when you want these
opinions baked into the release process:

- **High availability first.** Web, notify_push, cron, preview generation,
  metrics, install, app-management, upgrade, and post-upgrade work are separate
  Kubernetes workloads instead of one large all-purpose pod.
- **Nextcloud-aware upgrades.** The pre-upgrade gate classifies upgrades as
  no-op, app-only, or schema-changing work. Routine changes keep rolling;
  schema-changing upgrades quiesce only the DB-touching workloads that must
  stop.
- **External production dependencies.** PostgreSQL, Redis, object storage,
  routing, certificates, and Secrets are operator-owned. The chart wires them
  together without hiding ownership of production dependencies.
- **S3 primary storage by design.** Object storage is treated as part of the
  primary data model from the first install, with database, object store, and
  instance Secret documented as one backup/restore unit.
- **Contract-driven images.** The chart consumes stable runtime paths from a
  compliant Nextcloud FPM image. The companion image is a proof of concept; the
  image-template repo is the production customization path.
- **Explicit edge trust.** Managed routing supports Gateway API, Ingress, and
  Traefik IngressRoute, but requires explicit `trustedProxies` instead of
  trusting broad private ranges by default.
- **Operational visibility.** Metrics, ServiceMonitor, PrometheusRule,
  Grafana dashboard, ClamAV, imaginary, preview generation, and notify_push are
  first-class chart surfaces.
- **Strict public API.** Values are schema-checked, generated docs are
  committed, examples must render, and Helm unit tests cover the workload and
  security contracts.

A general-purpose chart is likely a better fit when you want embedded
dependencies, local PVC-first storage, arbitrary image compatibility, or a
minimal single-node Nextcloud install.

## High Availability

High availability is the main reason this chart exists. The chart separates
web, cron, preview generation, notify_push, metrics, and maintenance jobs so
Nextcloud can keep serving traffic through ordinary rollouts and can quiesce
only the workloads that must stop for schema-changing upgrades.

Start with these docs:

- [`charts/nextcloud/docs/upgrades/architecture.md`](charts/nextcloud/docs/upgrades/architecture.md)
  explains the HA upgrade architecture and workload roles.
- [`charts/nextcloud/docs/upgrades/sequencing.md`](charts/nextcloud/docs/upgrades/sequencing.md)
  describes the tiered no-op, app-only, and schema-migration upgrade paths.
- [`charts/nextcloud/docs/upgrades/runbook.md`](charts/nextcloud/docs/upgrades/runbook.md)
  is the operator-facing upgrade procedure.
- [`charts/nextcloud/docs/upgrades/migration-detection.md`](charts/nextcloud/docs/upgrades/migration-detection.md)
  documents how the pre-upgrade gate decides whether orchestration is needed.
- [`charts/nextcloud/docs/upgrades/failure-modes.md`](charts/nextcloud/docs/upgrades/failure-modes.md)
  covers recovery paths when upgrade orchestration fails.
- [`charts/nextcloud/docs/upgrades/gitops.md`](charts/nextcloud/docs/upgrades/gitops.md)
  covers GitOps-specific upgrade behavior.
- [`charts/nextcloud/docs/preview-generation.md`](charts/nextcloud/docs/preview-generation.md)
  explains dedicated preview generation so expensive preview work does not run
  in the web pods.

## Prerequisites You Provide

This chart expects platform components to exist before installation:

- Kubernetes 1.28+
- PostgreSQL 15+ and PgBouncer or an equivalent stable PostgreSQL endpoint
- Redis with a stable TCP endpoint
- S3-compatible object storage for primary storage
- An ingress, Gateway API, or IngressRoute controller when chart-managed
  routing is enabled
- Kubernetes Secrets containing database, Redis, object-store, instance, and
  admin credentials

The chart does not generate Kubernetes Secrets and does not accept plaintext
credentials in values files.

## Install

Start with the generated chart README and examples:

- [`charts/nextcloud/README.md`](charts/nextcloud/README.md)
- [`examples/minimal-values.yaml`](examples/minimal-values.yaml)
- [`examples/ingress-values.yaml`](examples/ingress-values.yaml)
- [`examples/gateway-values.yaml`](examples/gateway-values.yaml)
- [`examples/metrics-values.yaml`](examples/metrics-values.yaml)
- [`examples/clamav-values.yaml`](examples/clamav-values.yaml)

Example local install from a checkout:

```bash
helm install cloud charts/nextcloud \
  --namespace nextcloud --create-namespace \
  -f my-nextcloud-values.yaml
```

## Development Checks

```bash
helm-docs --chart-search-root=charts
git diff --exit-code charts/nextcloud/README.md

charts/nextcloud/scripts/gen-schema.sh
git diff --exit-code charts/nextcloud/values.schema.json

helm lint --strict charts/nextcloud -f charts/nextcloud/ci/values-minimal.yaml
helm unittest charts/nextcloud
helm template testrelease charts/nextcloud \
  -f charts/nextcloud/ci/values-minimal.yaml \
  >/tmp/nextcloud-render.yaml

for f in examples/*.yaml; do
  helm template testrelease charts/nextcloud \
    -f charts/nextcloud/ci/values-minimal.yaml \
    -f "$f" \
    >/tmp/nextcloud-example.yaml
done

helm package charts/nextcloud -d /tmp
```

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
