# Architecture

## The problem Nextcloud doesn't solve for you

Nextcloud's upgrade model assumes a single PHP process tree with exclusive
DB access. `occ upgrade` rewrites the codebase, mutates the schema, and
expects nothing else to be touching either while it runs. None of that is
true for a multi-replica Kubernetes deployment.

There is no upstream HA upgrade pattern. The official Nextcloud Helm
chart sidesteps the question by defaulting to single-replica + `Recreate`
strategy. Nextcloud GmbH has not built HA upgrade coordination into core
([`nextcloud/server#55324`](https://github.com/nextcloud/server/issues/55324)).
This chart's contribution is the orchestration that makes HA upgrades
deterministic.

## The lifecycle Job and three-tier gate

One lifecycle Job (`templates/job-lifecycle.yaml`) handles first install and
installed-system upgrade checks. In Helm mode it runs as
`post-install,pre-upgrade`: first install needs chart ConfigMaps and Secret
references to exist, while upgrade checks must complete before workload images
roll. In Argo CD mode it runs as a `Sync` hook in wave `-10`; ConfigMaps and
ServiceAccounts/RBAC render in wave `-20`, app reconciliation in wave `-5`,
post-upgrade repair in wave `-4`, and normal workloads stay in the default
wave.

On an empty database, the lifecycle Job runs `maintenance:install`. On an
installed database, it runs the PHP gate
(`/usr/local/lib/nc-upgrade-gate.php` in the image) that decides what needs to
happen. Three upgrade outcomes:

```
                    ┌─────────────────────────────────────┐
                    │  php /usr/local/lib/nc-upgrade-gate │
                    └────────────────┬────────────────────┘
                                     │
              ┌──────────────────────┼──────────────────────┐
              ↓                      ↓                      ↓
        ┌──────────┐         ┌─────────────┐         ┌─────────────┐
        │  rc = 0  │         │   rc = 1    │         │   rc = 2    │
        │ nothing  │         │ app version │         │  pending    │
        │ pending  │         │ bump only   │         │ migrations  │
        └────┬─────┘         └──────┬──────┘         └──────┬──────┘
             │                       │                       │
             │                       │                       ▼
             │                       │              ┌─────────────────┐
             │                       │              │ suspend cron    │
             │                       │              │ scale to 0:     │
             │                       │              │  web/notify-push│
             │                       │              │ suspend preview │
             │                       │              │  CronJob when   │
             │                       │              │  dedicated      │
             │                       │              │ wait pod drain  │
             │                       │              │ wait active     │
             │                       │              │  cron/preview   │
             │                       │              │  Jobs           │
             │                       │              └────────┬────────┘
             │                       │                       │
             │                       ▼                       ▼
             │              ┌───────────────────────────────────┐
             │              │ exec /usr/local/bin/nc-upgrade.sh │
             │              │   occ upgrade --no-interaction    │
             │              └─────────────────┬─────────────────┘
             │                                │
             └──────────────┬─────────────────┘
                            ▼
                ┌─────────────────────────┐
                │ Apply manifests         │
                │  → Deployments restored │
                │  → CronJobs unsuspended │
                └────────────┬────────────┘
                             │
                             ▼
                ┌─────────────────────────┐
                │ post-upgrade hooks      │
                │  job-apps   (weight 10) │
                │  job-post-upgrade (20)  │
                └─────────────────────────┘
```

Tier 0 (no-op): a config tweak, replica count change, sidecar bump with no
NC image change. The orchestrator exits in <5s; Helm or Argo rolls
Deployments normally. This is the common case.

Tier 1 (light): an app's `info.xml` version bumped without a schema change.
`occ upgrade` writes the new `installed_version` to `oc_appconfig` and
runs the app's repair steps. Old pods continue serving traffic; the new
pods Helm rolls out see `oc_appconfig.installed_version` matching their
`info.xml` and don't show the upgrade page.

Tier 2 (full): pending DB migrations. Pods are drained because old code
against migrated schema corrupts data.

## Why the gate doesn't use `occ status .version`

`occ status .version` and `OC::needUpgrade()` are both unreliable
signals in this chart. Their source-of-truth chain:

```
occ status .version  →  OCP\Util::getVersion()  →  /var/www/html/version.php
OC::needUpgrade()    →  config.php['version']   →  rendered from version.php
```

The chart's render init container writes `'version' => '${NC_VERSION}'`
into `config.php` at every pod start, where `NC_VERSION` is computed from
`version.php` of the running image. So `config.php['version']` always
matches `version.php`. `needUpgrade()` returns false structurally, and
`occ status .version` reports the image version — never the
DB-installed version. Neither can answer "is migration work pending?"

The gate reads ground truth from the DB side instead:

- `\OC\DB\MigrationService::{getAvailableVersions,getMigratedVersions}()` —
  diff between `Version*.php` files in the image and `oc_migrations`
  rows, reproducing the body of NC's private
  `getMigrationsToExecute('latest')`.
- `\OCP\App\IAppManager::isUpgradeRequired($app)` — comparison between
  `oc_appconfig.installed_version` and `info.xml` `<version>`.

Both are the canonical NC APIs that `Updater::doCoreUpgrade()` and
`AppManager::upgradeApp()` invoke internally
(`lib/private/Updater.php`, `lib/private/App/AppManager.php`).

`isUpgradeRequired` plays two roles: it produces the rc=1 light-path
signal (version bump without schema work), and it gates the per-app
migration diff (`occ upgrade` only calls `migrate()` for apps where
`isUpgradeRequired` is true, so the gate applies the same filter
before reporting per-app pending migrations — otherwise apps like
circles, which ship migration files in point releases without bumping
`info.xml` version, produce false positives). `core` migrations run
unconditionally in `doCoreUpgrade`, so the gate does not apply the
filter there.

See [`migration-detection.md`](migration-detection.md) for the deep dive.

## Why scale-to-zero, not probe drain

Two reasons specific to this chart:

1. **Per-pod config is not a traffic gate.** With
   `opcache.validate_timestamps = 0` (production setting), changes to
   `config.php` on disk are not re-read by running php-fpm workers. A
   config write in one pod has no effect on other pods. The only reliable
   way to gate DB-touching traffic is to terminate those pods.
2. **A version-change upgrade rotates pods anyway.** Helm's manifest-apply
   creates a new ReplicaSet; the old pods are about to die. Probe drain
   keeps them alive only to remove them from the load balancer — wasted
   ceremony. Scaling to zero up front is identical in effect and simpler
   in mechanism.

## Upgrade command contract

The upgrade orchestrator quiesces Kubernetes workloads, waits for active
cron/preview work to finish or time out, runs `nc-upgrade.sh`, and lets Helm
restore the desired Deployment/CronJob state. `nc-upgrade.sh` runs
`occ upgrade --no-interaction` directly. The chart flow does not run separate
Nextcloud maintenance wrapper commands.

For tier 2, all DB-touching pods are already scaled to zero before the
command runs. For tier 1, no schema work is pending, so existing pods can
continue serving old code until Helm rolls them.

## The Helm three-way merge restore

The orchestrator imperatively patches running resources:
`spec.replicas: 0` on the web and notify-push Deployments,
`spec.suspend: true` on the cron CronJob, and, when dedicated preview
generation is enabled, `spec.suspend: true` on the preview CronJob.
These changes persist until Helm's manifest-apply phase.

When Helm applies the new manifests after the lifecycle Job succeeds, it
computes a three-way merge:
- **Last-applied**: the manifest from the previous release revision.
- **Live**: the current cluster state (our imperative patches included).
- **Target**: the new manifest the chart renders.

The chart unconditionally declares `spec.replicas: {{ .Values.replicas.X }}`
and `spec.suspend: false`. The diff between live and target patches
both fields back to declared values. Kubernetes scales pods back up
and unsuspends CronJobs.

Worked example, after the orchestrator has scaled `nextcloud-web` to 0:

```
$ kubectl get deployment nextcloud-web -o jsonpath='{.spec.replicas}'
0

# Helm runs apply, patching back to declared (3 replicas in this case):
$ helm upgrade nextcloud ... --debug
...
upgrade.go: PATCH deployment/nextcloud-web {"spec":{"replicas":3}}
...

$ kubectl get deployment nextcloud-web -o jsonpath='{.spec.replicas}'
3
```

**Load-bearing requirement**: the chart MUST declare `spec.replicas` and
`spec.suspend` unconditionally — never conditional on an "upgrading"
flag. The current chart honours this; review the templates carefully
if you ever consider templating those fields based on a sentinel value.

## The HPA trap

If anyone adds a HorizontalPodAutoscaler externally (the chart does not
ship one), the HPA also writes `spec.replicas` and will fight the
scale-to-zero orchestration. Scale-down works, but the HPA scales back
up immediately, defeating the drain. New pods come up on the old image
running against a migrating DB.

If you must use an HPA, add a `Quiesce` lifecycle around it (suspend
the HPA before `helm upgrade`, resume after) or use the Flux
field-manager pattern. Argo users should enable the chart's Argo mode;
see [`gitops.md`](gitops.md).

## Failure surface, in three sentences

If the orchestrator can't reach the DB, `occ upgrade` fails, or a Job
hook times out, Helm aborts the release. The cluster is left in
whatever partial state was reached — for tier 2, that's usually
"pods scaled to 0, cron suspended, DB partially migrated." Recovery
is documented in [`failure-modes.md`](failure-modes.md).

## Why the chart deliberately does NOT do these things

- **Probe-based traffic drain.** OPcache makes it ineffective — see above.
- **Sentinel writes to `oc_appconfig`.** Adds state to maintain for no
  benefit over `MigrationService::getMigrationsToExecute`.
- **Filename heuristics like `Version${MAJOR}000*.php`.** NC patch
  releases ship future-major migration files (e.g., NC32.0.7 ships
  `Version34000Date...`); filtering by major silently misses them. See
  [`migration-detection.md`](migration-detection.md#why-filename-heuristics-like-versionmajor000-are-wrong).
- **Blue/green with DB clone.** Possible with CNPG, but the downtime
  budget (≤5 min for typical upgrades) is acceptable; the complexity
  cost of dual-database orchestration is not.
- **Always running `occ upgrade` regardless of need.** The tier-0
  fast-path is the point — most `helm upgrade` invocations should be
  no-ops orchestration-wise.
