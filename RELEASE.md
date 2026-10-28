# Release

This checklist is the publication gate for the chart repository.

## Chart Checks

There is no CI. Run these checks locally before tagging.

```bash
helm-docs --chart-search-root=charts
git diff --exit-code charts/nextcloud/README.md

helm lint --strict charts/nextcloud -f charts/nextcloud/ci/values-minimal.yaml
helm unittest charts/nextcloud
charts/nextcloud/scripts/gen-schema.sh
git diff --exit-code charts/nextcloud/values.schema.json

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

`kubeconform` is recommended when available:

```bash
kubeconform -strict -summary /tmp/nextcloud-render.yaml
```

## Releases

There are no tagged releases and no chart package is published to a registry.
Install from a checkout of `main`, or pin a commit from a GitOps tool.

## Current Release Inputs

- Nextcloud target: 32.0.10.
- Example image tag: `32.0.10-1`.
- Metrics mode: NC32 serverinfo exporter.
- Routing policy: chart-managed routing requires explicit `trustedProxies`.
- Image policy: production operators build their own compliant image; the
  companion image is a proof-of-concept reference.
