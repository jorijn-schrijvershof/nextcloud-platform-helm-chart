# Upgrades

This directory documents how the Nextcloud Helm chart handles install and
upgrade lifecycle work — the design decisions, the operator-facing procedures,
and the failure modes. Each file is self-contained; read the one closest to
your question.

## In one paragraph

The chart renders one lifecycle Job. In Helm mode it runs as
`post-install,pre-upgrade`; in Argo CD mode it runs as a `Sync` hook after its
ConfigMaps and RBAC exist. On an empty DB it performs
`maintenance:install`. On an installed DB it asks "is migration work pending?"
and decides between three upgrade outcomes: **(0)** no work at all; **(1)** an
app's version bumped but no DB migrations, so `occ upgrade` runs without
scaling pods down; **(2)** pending migrations for core or any app, so cron is
suspended, `web`/`notify-push` scale to zero, and dedicated preview generation
is suspended and drained before `occ upgrade`. Helm or Argo then applies the
normal workload manifests and restores declared workload state.

## Find what you need

| You want to… | Read |
|---|---|
| Understand why the chart works this way | [`architecture.md`](architecture.md) |
| Do an actual upgrade safely | [`runbook.md`](runbook.md) |
| Diagnose a failed upgrade | [`failure-modes.md`](failure-modes.md) |
| Configure Argo CD or Flux to coexist with the chart | [`gitops.md`](gitops.md) |
| Maintain or modify the migration-detection gate | [`migration-detection.md`](migration-detection.md) |
| Sequence multiple major upgrades (e.g., NC31 → NC32 → NC33) | [`sequencing.md`](sequencing.md) |
| Tune the values that affect upgrade behavior | [`values-reference.md`](values-reference.md) |

## Where else upgrade information lives

`templates/NOTES.txt` is the short in-cluster summary printed after
`helm install` / `helm upgrade`. It links into the files here for detail.
