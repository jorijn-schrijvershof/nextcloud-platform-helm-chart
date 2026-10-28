# Upgrade runbook

This is the operator-facing procedure. Read [`architecture.md`](architecture.md)
first if you want to understand *why* — this file tells you *how*.

## Before any upgrade

1. **Take a fresh DB backup.** CNPG, pg_dump, snapshot — your normal
   procedure. Multi-major upgrades especially must have one (NC core
   migrations are not reversible).
2. **Check the cluster is healthy.** All web and notify-push pods Ready,
   no failing cron runs in the last hour, gateway/HTTPRoute green. In
   dedicated preview mode, check preview CronJob runs too.
3. **Optional**: wait for any active cron Job to complete before starting.
   In dedicated preview mode, wait for active preview Jobs too. It saves
   a couple of minutes on the tier-2 drain timeout. Watch with:
   ```
   kubectl -n nextcloud get jobs -l app.kubernetes.io/component=cron -w
   # dedicated preview mode only:
   kubectl -n nextcloud get jobs -l app.kubernetes.io/component=preview -w
   ```

## Doing the upgrade

Run `helm upgrade` with a longer-than-default timeout. For example:

```sh
helm upgrade --install nextcloud charts/nextcloud \
  --namespace nextcloud \
  -f my-nextcloud-values.yaml \
  --wait --timeout 30m
```

In a second terminal, watch the orchestration as it runs:

```sh
kubectl -n nextcloud get pods -w
# In a third terminal once the lifecycle Job appears:
kubectl -n nextcloud logs -f -l app.kubernetes.io/component=lifecycle
```

## What you should see

### Tier 0 — no NC version change, no app bumps

Most upgrades. The lifecycle Job logs:

```
state=installed installedat=...
installed database detected; delegating to upgrade orchestrator
Nothing pending.
No upgrade work — skipping orchestration entirely.
```

Helm proceeds with a rolling update of any Deployments whose pod template
changed (image tag, env vars, ConfigMap checksum). Users may notice a
brief moment of slightly slower responses if the rolling update is
across all `web` pods; no errors, no 503s.

Total wall-clock: usually under a minute.

### Tier 1 — app `info.xml` bumped, no migrations

Possible (and rare in practice — most app upgrades include migrations).
The lifecycle Job logs:

```
state=installed installedat=...
installed database detected; delegating to upgrade orchestrator
richdocuments: info.xml version bump
App version bump(s) only — running occ upgrade without scale-down.
Running occ upgrade --no-interaction
[ occ upgrade output ]
Upgrade complete.
```

`occ upgrade` updates `oc_appconfig.installed_version` and runs the app's
repair steps. Old pods continue serving traffic during this; their behavior
is unchanged because their code is still the old version. After Helm rolls
out the new image, new pods see `installed_version` matching `info.xml`
and serve traffic normally.

Total wall-clock: 1–3 minutes typically (the `occ upgrade` itself plus
the rolling Deployment update).

### Tier 2 — pending DB migrations (NC version bump, or app schema change)

The lifecycle Job logs:

```
state=installed installedat=...
installed database detected; delegating to upgrade orchestrator
core: 3 pending migration(s)
richdocuments: 2 pending migration(s)
[ ... ]
Schema work pending — running full orchestration.
Suspending CronJob/nextcloud-cron
Suspending CronJob/nextcloud-preview        # dedicated preview mode only
Scaling Deployment/nextcloud-web to 0
Scaling Deployment/nextcloud-notify-push to 0
Waiting up to 120s for web/notify-push pods to terminate...
Looking for an actively-running cron Job...
No actively-running cron Job found        # or: Waiting up to 300s for job/...
Looking for an actively-running preview generation Job... # dedicated preview mode only
No actively-running preview generation Job found
All DB-touching workloads quiesced; running occ upgrade
Running occ upgrade --no-interaction
[ a lot of occ upgrade output ]
Upgrade complete.
```

Then Helm applies new manifests; Deployments scale back up to their
configured replicas, CronJobs unsuspend, new pods come up on the new
image.

Then the post-upgrade hooks run:
- `apps` Job: `occ app:enable` + `richdocuments:activate-config`.
- `post-upgrade` Job: `occ db:add-missing-{indices,columns,primary-keys}`.

Total wall-clock varies wildly with instance size:
- Small (~10k files, ~1k users): 2–5 minutes.
- Medium (~500k files, ~10k users): 5–15 minutes.
- Large (multi-million files, multi-tenant): 15–45 minutes. Bump
  `jobs.lifecycle.activeDeadlineSeconds` if you're at this scale (see
  [`values-reference.md`](values-reference.md)).

## After the upgrade

### Verify state

```sh
# All resources healthy
kubectl -n nextcloud get pods
# Web image tag is the new one
kubectl -n nextcloud get pod -l app.kubernetes.io/component=web \
  -o jsonpath='{.items[0].spec.containers[*].image}'
# Cron is unsuspended
kubectl -n nextcloud get cronjob nextcloud-cron -o jsonpath='{.spec.suspend}'
# NC reports as installed and not in maintenance
kubectl -n nextcloud exec deploy/nextcloud-web -- php occ status --output=json | jq
# App versions match info.xml
kubectl -n nextcloud exec deploy/nextcloud-web -- php occ app:list --output=json \
  | jq '.enabled.richdocuments'
```

### Run helm test

`helm test` runs the same gate against the post-upgrade DB and asserts
rc=0:

```sh
helm test nextcloud -n nextcloud
```

Expected output: `PASS: gate reports nothing pending.` and the test Pod
auto-deletes. If it fails, see [`failure-modes.md`](failure-modes.md).

### Functional smoke

1. Open the web UI; log in.
2. Browse Files, upload + download a small file.
3. Open a `.docx` or `.odt` document — Collabora editor should load.
4. Admin → Overview should show no upgrade warnings.

### Wait for background migrations (multi-major upgrades only)

After a major NC upgrade, Nextcloud queues background migrations that
run via cron. Wait at least 2–3 cron cycles before initiating the next
major upgrade. See [`sequencing.md`](sequencing.md).

## Idempotency check

Re-run `make nextcloud` immediately. The lifecycle Job log should show:

```
state=installed installedat=...
installed database detected; delegating to upgrade orchestrator
Nothing pending.
No upgrade work — skipping orchestration entirely.
```

Job exits in <5 seconds, no scale-down, no traffic disruption. This is
the proof that the gate is working correctly — if it fires tier 1 or 2
on an immediate re-run, something is broken; see
[`failure-modes.md`](failure-modes.md#gate-falsely-reports-pending-work).

## Tag immutability

This chart assumes published image tags are immutable. The lifecycle
Job pod and the new web Deployment pull the same tag during a single
`helm upgrade`; if the tag's underlying digest changes between those two
pulls, you can end up with the orchestrator running against one image
and the new web pods running another. Set `imagePullPolicy: IfNotPresent`
(chart default) and treat tags as immutable, or pin image references as
`sha256:...` digests for production deployments. Documented at length
in [`failure-modes.md`](failure-modes.md#image-tag-mutation).
