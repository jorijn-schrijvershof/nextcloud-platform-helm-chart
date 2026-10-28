# Values reference: upgrade-relevant knobs

Quick reference for the `values.yaml` settings that affect upgrade
behavior. See `values.yaml` itself for the full chart values surface;
this file only documents what's relevant to upgrades.

## `jobs.upgrade.cronDrainTimeoutSeconds`

**Default**: `300` (5 minutes)
**Range**: 60 to 600 (the CronJob's own `activeDeadlineSeconds` is 600)
**Tier**: applies only to tier 2 (full orchestration)

Maximum time the orchestrator waits for an *actively-running* cron Job
or dedicated preview generation Job to complete before aborting the
upgrade. These jobs typically finish in seconds to minutes; this timeout
exists for cases where one invocation is unusually slow.

### When to tune

- **Smaller** (e.g., `120`): if your cron jobs are tightly-scoped and
  you want faster failure when something hangs.
- **Larger** (e.g., `600`): if your cron jobs include expensive
  background work (large file scans, preview generation, encryption
  operations) and you
  prefer waiting to retrying.

### Symptoms of needing more time

- Tier-2 upgrades fail with: `error: timed out waiting for the
  condition on jobs/<job-name>`.
- The named cron or preview Job, inspected afterward, shows active
  progress in its logs but didn't complete within the budget.

If you increase this, also bump `jobs.lifecycle.activeDeadlineSeconds` so
the total budget doesn't get truncated by the parent Job's deadline.

## `jobs.lifecycle.activeDeadlineSeconds`

**Default**: `3600` (1 hour)
**Range**: 600 (no headroom) to 7200+ (large instances)
**Tier**: applies to first install, tier 1, and tier 2 (this is the lifecycle
Job's own deadline; install or upgrade orchestration must complete within it)

Maximum total wall-clock time for the lifecycle Job pod. If exceeded,
Kubernetes kills the pod, the Job is marked Failed, and Helm or Argo aborts
the release.

### Budget breakdown (tier 2)

```
Total = pod-drain (≤120s)
      + cron/preview-drain (≤ cronDrainTimeoutSeconds per active Job)
      + occ upgrade duration
      + a small constant overhead
```

`occ upgrade` duration varies by instance size:

| Instance size | Typical `occ upgrade` time |
|---|---|
| Small (~10k files, ~1k users) | 30–120 s |
| Medium (~500k files, ~10k users) | 2–10 min |
| Large (multi-million files) | 10–45 min |

### When to tune

Bump to `7200` if your `oc_filecache` has > 5M rows, you have many
enabled apps with their own migrations, or you've seen the previous
lifecycle Job get killed by the deadline.

### Symptoms of needing more time

- The lifecycle Job pod shows `Status: Failed` after exactly
  `activeDeadlineSeconds` seconds.
- The Job pod's `lastState.terminated.reason` is `DeadlineExceeded`.
- The `occ upgrade` output was still progressing when the pod was
  killed.

## `cron.schedule`

**Default**: `"*/5 * * * *"` (every 5 minutes)
**Tier**: affects the post-upgrade background-migration drain window

Standard cron expression. Faster schedules drain background migrations
between sequential major upgrades faster (see
[`sequencing.md`](sequencing.md)).

### Trade-offs

- **`*/2 * * * *`** (every 2 min): faster background drain, but cron
  Job pods take more cluster resources at idle.
- **`*/15 * * * *`** (every 15 min): less resource churn, but multi-
  major upgrades require longer waits between steps.

You can temporarily shorten `cron.schedule` during a major upgrade
sequence to accelerate the background drain, then restore it.

## `web.replicas`, `notifyPush.replicas`

**Defaults**: `3` web, `2` notifyPush
**Tier**: affects scale-down/scale-up timing in tier 2

The orchestrator scales these to 0 imperatively, then Helm's three-way
merge restores them to these declared counts. Larger replica counts
mean longer scale-down (more pods to drain) and longer scale-up (more
pods to become Ready).

## `previews.generator.mode`

**Default**: `backgroundJob`
**Tier**: affects tier 2's scheduled-work drain

When set to `dedicatedCronJob`, the chart renders a separate `preview`
CronJob for `previewgenerator`. During tier-2 orchestration, the upgrade
Job suspends that CronJob and waits for any actively-running preview Job
to complete before `occ upgrade`.

When set to `backgroundJob`, previewgenerator work remains under the
normal Nextcloud cron flow and the upgrade orchestrator only suspends and
drains the normal `cron` CronJob. When set to `disabled`, the chart does
not auto-enable or configure previewgenerator.

## `preview.schedule`

**Default**: `"*/10 * * * *"`
**Tier**: affects dedicated preview generation only

Schedule for the dedicated preview CronJob when
`previews.generator.mode=dedicatedCronJob`. Faster schedules drain
previewgenerator's queue sooner but create more scheduled Job churn.

## `image.repository`, `image.tag`, `image.digest` (if used)

**Tier**: affects every tier — but specifically critical for tier 1 / 2

For tier-1 and tier-2 correctness, the lifecycle Job pod and the
new Deployment pods must pull the same image. With mutable tags and a
re-push between the two pulls, they can diverge silently. See
[`failure-modes.md`](failure-modes.md#image-tag-mutation).

**Recommendation**: treat tags as immutable in your CI, or pin
references as digests for production deployments.

## `serviceAccount.automountServiceAccountToken`

**Default**: `false` (chart-wide)
**Tier**: indirectly affects lifecycle Job auth

The chart-wide ServiceAccount has `automountServiceAccountToken:
false` for least privilege. The dedicated upgrade ServiceAccount
(`templates/rbac-upgrade.yaml`) overrides this to `true` because the
installed-system orchestrator needs the SA token to call `kubectl`. Do not
flip this back to false on the upgrade SA.

## What is NOT a value (and shouldn't become one)

- The lifecycle and upgrade-gate exit code contracts are hard-coded in the
  runtime scripts. Lifecycle state uses `rc=0/10/12/13`; the installed-system
  upgrade gate uses `rc=0/1/2/11/12`. Changing them requires a chart and image
  code change, not a values change.
- The 120-second pod-drain timeout is hard-coded in
  `nc-orchestrate-upgrade.sh`. It scales naturally with replica
  count and `terminationGracePeriodSeconds`; revisit only if you've
  customized either far from defaults.
- The hook/sync waves (`-20`, `-10`, `-5`, `-4`, and the Helm weights
  `-20`, `-10`, `10`, `20`) are deliberate. Changing them risks racing
  lifecycle, app reconciliation, and post-upgrade repair against their
  dependencies or against workload apply.
