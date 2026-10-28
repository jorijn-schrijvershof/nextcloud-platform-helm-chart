# Failure modes

When an upgrade goes wrong, read the table below first to find your
failure mode, then jump to the section for diagnosis and recovery.

| Symptom | Section |
|---|---|
| `helm upgrade` or Argo sync reports lifecycle hook failure and pod logs say `state=db-error` or `FATAL: DB auth/query failed` | [DB auth failure (rc=12)](#db-auth-failure-rc12) |
| Job logs say `state=partial-install` or `FATAL: partial install detected` | [Partial install state (rc=13)](#partial-install-state-rc13) |
| Job logs say `FATAL: MigrationService API mismatch` | [Gate API drift (rc=11)](#gate-api-drift-rc11) |
| Job logs say `FATAL: bootstrap failed` | [Bootstrap failure (rc=11)](#bootstrap-failure-rc11) |
| `kubectl wait` timed out waiting for pods to drain | [Pod drain timeout](#pod-drain-timeout) |
| `kubectl wait` timed out waiting for cron or preview Job | [Cron or preview drain timeout](#cron-or-preview-drain-timeout) |
| `occ upgrade` failed; some migrations ran, others didn't | [Partial migration](#partial-migration) |
| `occ upgrade` failed before any migration ran | [Pre-migration occ failure](#pre-migration-occ-failure) |
| Web pods return 503 / "Upgrade is required" after a successful helm upgrade | [New pods see upgrade page](#new-pods-see-upgrade-page) |
| CronJob stayed suspended after helm upgrade completed | [CronJob suspended after upgrade](#cronjob-suspended-after-upgrade) |
| `helm test` fails with `gate returned rc=1`, `rc=2`, etc. | [Gate falsely reports pending work](#gate-falsely-reports-pending-work) |
| Upgrade silently runs against an unmigrated DB | [Image tag mutation](#image-tag-mutation) |

## DB auth failure (rc=12)

The lifecycle Job's DB-state check or PHP gate could not query the database.
The DB listener accepts connections (otherwise the `wait-for-db` init
container wouldn't have completed) but the lifecycle credentials are not valid
for the app database.

### Diagnose

```sh
# Inspect the Secret the lifecycle Job reads
kubectl -n nextcloud get secret nc-db -o yaml | yq '.data | to_entries[].key'
# Compare to what the DB expects (CNPG-managed user, password rotation, etc.)
kubectl -n data get cluster nextcloud-pg -o yaml | yq '.status'
```

Common causes:
- Secret was rotated externally but the chart values still reference the
  old secret name.
- CNPG re-issued a cert / password and the connection pooler hasn't
  synced.
- DB role lost CONNECT on the app database (see [the CNPG pooler
  CONNECT-grant note in project memory](#)).

### Recover

Fix the credential. Re-run `helm upgrade` or trigger another Argo sync. Helm
mode uses revision-suffixed lifecycle Jobs; Argo mode recreates the fixed-name
hook before each sync.

## Partial install state (rc=13)

The lifecycle DB-state classifier found Nextcloud tables, but the durable
`core.installedat` marker is missing. This usually means a failed first install,
an incomplete restore, or a manually modified database. The chart refuses to
guess because running `maintenance:install` against a non-empty Nextcloud DB can
mutate data that should be recovered instead.

### Diagnose

```sh
kubectl -n nextcloud logs -l app.kubernetes.io/component=lifecycle --tail=-1
# Look for: state=partial-install reason=...

kubectl -n data exec nextcloud-pg-1 -c postgres -- \
  psql -U postgres -d nextcloud -c \
  "SELECT tablename FROM pg_tables WHERE schemaname='public' AND tablename LIKE 'oc!_%' ESCAPE '!' ORDER BY tablename LIMIT 20;"
```

### Recover

Decide whether this database should be restored or discarded:

- For a failed or partial restore, restore a complete database snapshot and
  trigger another Helm upgrade or Argo sync.
- For a failed first install with no data to keep, replace the app database with
  a truly empty database, then rerun the lifecycle Job.

## Gate API drift (rc=11)

The PHP gate tried to instantiate `\OC\DB\MigrationService('core', $conn)`
and got a constructor signature mismatch. This means Nextcloud changed
its migration framework API in the new image.

### Diagnose

```sh
kubectl -n nextcloud logs job/nextcloud-lifecycle-<rev>
# Look for: FATAL: MigrationService API mismatch: <reason>
```

### Recover

This requires a code change to the image-template gate source. Read the new
MigrationService constructor signature in the NC release notes or source
(`lib/private/DB/MigrationService.php`). Update the gate, rebuild the image,
push, retry.

Until the gate is fixed, no upgrades to this NC version are possible.
You can roll back to the previous image tag (`helm rollback`) without
data risk because no migrations ran.

## Bootstrap failure (rc=11)

The PHP gate tried `require_once '/var/www/html/lib/base.php'` and
failed. Could be:
- Volume mount issue (`config.php` not rendered into the writable
  emptyDir by the prep-writable-config init container).
- DI container initialization failure.
- PHP fatal error before bootstrap finishes.

### Diagnose

```sh
kubectl -n nextcloud logs job/nextcloud-lifecycle-<rev>
# Read the FATAL line and the stack trace
```

### Recover

This is usually a chart bug or a chart values misconfiguration. Roll
back to the previous release with `helm rollback`. Investigate the
specific bootstrap error before retrying.

## Pod drain timeout

`kubectl wait --for=delete pod -l <selector> --timeout=120s` exceeded
120 seconds. The web or notify-push pods didn't terminate.

### Diagnose

```sh
kubectl -n nextcloud get pods
# Are there pods stuck in Terminating?
kubectl -n nextcloud describe pod <stuck-pod>
# Look for: terminationGracePeriodSeconds exceeded, finalizer blocking
```

Common causes:
- `terminationGracePeriodSeconds` is high (default 30s) and N pods × 30s
  exceeds the 120s budget.
- A finalizer (e.g., an admission webhook) is blocking deletion.
- The kubelet on a node is unresponsive.

### Recover

The Helm Job has failed; the web and notify-push Deployments are scaled
to 0; the cron CronJob is suspended. In dedicated preview generation
mode, the preview CronJob is suspended too. Recover by either:

1. Wait for the stuck pods to terminate (force-delete if needed:
   `kubectl delete pod <name> --grace-period=0 --force`), then re-run
   `helm upgrade`. The gate detects pending migrations, orchestration
   resumes from a clean scale-down state.
2. Manually scale back up (`kubectl scale deployment/X --replicas=N`),
   unsuspend the cron CronJob (`kubectl patch cronjob/Y --type=merge -p
   '{"spec":{"suspend":false}}'`), and, in dedicated preview mode,
   unsuspend the preview CronJob too. Then investigate why the drain
   stalls and adjust before retrying.

## Cron or preview drain timeout

`kubectl wait --for=condition=complete job/<active-job>` exceeded
`jobs.upgrade.cronDrainTimeoutSeconds` (default 300).

### Diagnose

```sh
kubectl -n nextcloud get jobs -l app.kubernetes.io/component=cron
kubectl -n nextcloud logs job/<active-cron-job>
# dedicated preview mode only:
kubectl -n nextcloud get jobs -l app.kubernetes.io/component=preview
kubectl -n nextcloud logs job/<active-preview-job>
```

If the Job is still actively progressing (logs are advancing), bump the
timeout in `values.yaml`:

```yaml
jobs:
  upgrade:
    cronDrainTimeoutSeconds: 600
```

…and re-run `helm upgrade`.

If the Job is stuck (no log progress), it is a Nextcloud background work
bug. Delete the stuck Job (`kubectl delete job <name>`) — Nextcloud is
designed to tolerate interruption of cron and previewgenerator work —
then re-run.

## Partial migration

`occ upgrade` ran some migrations and then failed mid-way. This is
the *worst* failure mode because the schema is partially modified.

### Diagnose

```sh
kubectl -n nextcloud logs job/nextcloud-lifecycle-<rev>
# Find the migration that errored
kubectl -n data exec nextcloud-pg-1 -c postgres -- \
  psql -U postgres -d nextcloud -c \
  "SELECT app, version FROM oc_migrations ORDER BY version DESC LIMIT 20;"
```

### Recover

**Do NOT scale back to the old image.** Old code against a partially-
migrated schema will corrupt data. Two options:

1. **Roll forward**: identify the failed migration, fix the underlying
   issue (most often a constraint violation from inconsistent existing
   data), and re-run `helm upgrade`. NC's MigrationService is
   set-based: it will re-attempt only migrations not in `oc_migrations`.
2. **Restore from backup**: `helm rollback` to the previous release
   AND restore the DB from your pre-upgrade snapshot. The DB rollback
   is the critical step — without it, you're back at the partial-migration
   state with old code.

Always have a fresh DB backup before any NC version upgrade.

## Pre-migration occ failure

`occ upgrade` failed before running any migration. Most often an
incompatible enabled app (its `info.xml` declares a higher
`<nextcloud min-version>` than the current major).

### Diagnose

```sh
kubectl -n nextcloud logs job/nextcloud-lifecycle-<rev>
# Look for: "App X is not compatible with this version of Nextcloud"
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  php occ app:list --output=json | jq '.enabled'
```

### Recover

Safe to roll back to the previous image — no schema migrations ran.

`helm rollback nextcloud <prev-rev> -n nextcloud --wait --timeout 5m`.

Investigate the incompatible app: either upgrade to a compatible version,
disable it (`occ app:disable X`), or wait for a compatible release.
Re-run the helm upgrade once the app set is compatible with the target
NC version.

## New pods see upgrade page

After a successful `helm upgrade` or Argo sync, web pods return HTTP 503 with the
"Upgrade is required" message.

### Diagnose

```sh
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  php occ status --output=json
# What does `needsDbUpgrade` say?
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  php occ app:list --output=json | jq '.enabled'
# Compare oc_appconfig.installed_version against info.xml versions
```

Most common cause: a tier-2 upgrade orchestrated correctly, but one of
the apps' migrations failed silently inside `occ upgrade`. The DB
has the new core schema but `oc_appconfig.<app>.installed_version`
is still the old value, and the new pod's `info.xml` for that app
is higher.

### Recover

```sh
# Inspect: which app is behind?
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  php occ upgrade --no-interaction
# Watch which app errors. Fix the underlying problem, then re-run:
helm upgrade ...
```

The post-upgrade `apps` Job should have caught this; if it didn't, its
log will explain why.

## CronJob suspended after upgrade

`kubectl get cronjob nextcloud-cron -o jsonpath='{.spec.suspend}'`
returns `true` after a successful upgrade. In dedicated preview mode,
the same can happen to `nextcloud-preview`. The orchestrator suspended
the CronJob but Helm's three-way merge didn't restore it.

### Diagnose

Verify the chart template still declares `spec.suspend: false` in
`charts/nextcloud/templates/cronjob-cron.yaml` and, for dedicated preview
generation, `charts/nextcloud/templates/cronjob-preview.yaml`. If absent,
the three-way merge has no value to restore.

### Recover

```sh
kubectl -n nextcloud patch cronjob nextcloud-cron \
  --type=merge -p '{"spec":{"suspend":false}}'
```

Then audit the template change that removed the explicit declaration.

## Gate falsely reports pending work

`helm test nextcloud -n nextcloud` fails immediately after a successful
upgrade. The gate returned a non-zero exit code when it should have
returned 0.

### Diagnose

```sh
kubectl -n nextcloud logs <test-pod-name>
# What does the gate report?
```

If the report says `core: N pending migration(s)`:
- `occ upgrade` claimed success but didn't actually run all migrations.
- Possible causes: a migration class threw inside a try/catch that
  swallowed the error; a migration was added in a hot-patch image but
  the operator didn't run upgrade.

```sh
# Inspect the diff: image migration files vs oc_migrations
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  ls /var/www/html/core/Migrations/Version*.php
kubectl -n data exec nextcloud-pg-1 -c postgres -- \
  psql -U postgres -d nextcloud -c "SELECT version FROM oc_migrations WHERE app='core';"
```

If the report says `<app>: info.xml version bump`:
- `occ upgrade`'s `doAppUpgrade()` didn't write `oc_appconfig.<app>.installed_version`.
- Force it: `kubectl exec deploy/nextcloud-web -- php occ upgrade`.

### Recover

Most often: re-run `helm upgrade`. The gate will trip tier 1 or tier 2,
`occ upgrade` runs again, the missing work completes. Re-run `helm test`
to confirm.

## Image tag mutation

This is the highest-blast-radius silent failure. The lifecycle Job pod
and the new web Deployment can in theory pull *different* images
if the registry's tag was re-pushed between their `docker pull`s.

Concrete scenario:
1. Lifecycle Job pod starts. Pulls `registry/nextcloud:NC_VERSION-2`,
   which resolves to digest `sha256:AAA...`.
2. Gate reports rc=2, orchestration runs against schema as if migrating
   to the version baked into `sha256:AAA...`.
3. Between steps 2 and 4, the CI/CD pipeline re-pushes `NC_VERSION-2`
   with a different image content (digest `sha256:BBB...`).
4. Helm applies manifests; new web Deployment pulls `NC_VERSION-2` —
   now resolving to `sha256:BBB...`. New pods run different code than
   the orchestrator did.

Symptoms vary depending on what changed. Could be subtle data
inconsistencies; could be visible 503s.

### Prevent

- **Treat published tags as immutable.** Never re-push the same tag with
  different content. Build a new tag (`NC_VERSION-3`) instead.
- **For production**: pin image references as digests in values:
  ```yaml
  image:
    repository: registry/nextcloud
    tag: ""
    digest: "sha256:AAA..."
  ```
  (Requires the chart's image helper to support digest pinning; check
  before adopting.)
- **`imagePullPolicy: IfNotPresent`** (chart default) is necessary but
  not sufficient — once a node has a different image cached under the
  same tag, subsequent pulls keep the cached version. Only digest
  pinning fully eliminates the race.

### Diagnose

```sh
# Compare the image digest the lifecycle Job pulled vs the web pods
kubectl -n nextcloud get pods -l app.kubernetes.io/component=lifecycle \
  -o jsonpath='{.items[*].status.containerStatuses[*].imageID}'
kubectl -n nextcloud get pods -l app.kubernetes.io/component=web \
  -o jsonpath='{.items[*].status.containerStatuses[*].imageID}'
# If the digests differ, you've hit this failure mode.
```

### Recover

Roll back to a known-good image digest. Restore DB from backup if
schema migrations ran against a different code version than the new
pods are using.
