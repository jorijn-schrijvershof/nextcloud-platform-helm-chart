# Multi-major upgrade sequencing

## You cannot skip a major

Nextcloud enforces "one major version at a time" upgrades. From
`OC_VersionCanBeUpgradedFrom` (`lib/private/Setup.php`): NC32 lists
NC31 and NC32 as allowed previous-major versions; NC33 will list NC32
and NC33; etc. `Updater::isUpgradePossible()` calls `version_compare`
against this allowlist, and `occ upgrade` throws if the gap is too
wide:

```
"Updates between multiple major versions and downgrades are unsupported."
```

So upgrading from NC31 to NC33 means: NC31 → NC32 → NC33. Two separate
`helm upgrade` cycles. You cannot collapse them.

## Why you must wait between majors

`occ upgrade` migrates the schema and registers background jobs to do
data-heavy work asynchronously (file scans, encryption re-key,
notification cleanups, etc.). These jobs run via the cron CronJob.

If you immediately initiate the next major upgrade before the
background jobs from the previous one finish:
- The new core code may rely on data shapes that the previous
  major's background jobs were supposed to produce.
- The next-major migrations may try to ALTER TABLE on rows the
  previous-major background job hasn't finished updating, causing
  lock contention or constraint failures.
- The orchestration window for the second upgrade can be longer than
  expected because the queued jobs add to the migration backlog.

Nextcloud's release notes for each major include guidance like
"after upgrading, ensure background jobs have completed before
upgrading to the next major." This is the operational contract.

## How long to wait

It depends on your cron schedule and the size of the queued work.

With the chart's default `cron.schedule: "*/5 * * * *"` (every 5 min):

| Instance size | Expected wait |
|---|---|
| Small (~10k files, ~1k users) | 2–3 cycles, ~10–15 min |
| Medium (~500k files, ~10k users) | 5–10 cycles, ~25–50 min |
| Large (multi-million files) | 30+ cycles, hours possible |

With `cron.schedule: "*/15 * * * *"` (every 15 min), triple these.

These are heuristics. **Always verify by inspecting the queue.**

## Verifying background jobs have drained

```sh
# How many background jobs are queued, and which ones?
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  php occ background-job:list --output=json | jq

# A clean state has jobs with `last_run` close to "now" and no
# obviously-stale entries.

# Specific NC core jobs to watch:
kubectl -n nextcloud exec deploy/nextcloud-web -- \
  php occ background-job:list --output=json \
  | jq '.[] | select(.class | contains("Migration") or contains("Repair"))'
```

If jobs are slow to drain, you can force more frequent execution by
running `occ cron` ad-hoc:

```sh
# Run the cron loop once, ad-hoc. Repeat as needed.
kubectl -n nextcloud exec deploy/nextcloud-web -- php cron.php
```

Or temporarily shorten the cron schedule:

```yaml
# In your values
cron:
  schedule: "*/2 * * * *"   # every 2 min during catch-up
```

`helm upgrade` to apply, wait for the queue to drain, restore to
default.

## Worked sequence: NC31 → NC33

```
1.  DB backup.
2.  helm upgrade nextcloud ... --set image.tag=32.0.X-Y --timeout 30m
3.  Verify NC32: occ status, web UI, helm test.
4.  Wait 15–30 min on default cron schedule.
5.  Verify queue: occ background-job:list (no obvious stale entries).
6.  DB backup again (cheap insurance).
7.  helm upgrade nextcloud ... --set image.tag=33.0.X-Y --timeout 30m
8.  Verify NC33: same checks.
9.  Wait again before any further major upgrade.
```

## App compatibility windows

In addition to NC core's version gates, individual apps may have
narrower compatibility windows. For example, `richdocuments-9.0.6`
declares `<nextcloud min-version="32" max-version="32"/>`. It supports
NC32 only — not NC31, not NC33.

For multi-major sequences, you need an image variant that ships the
right app version for each NC major:

- NC31 → NC32 step: image with `richdocuments-9.0.6` (NC32-compatible).
- NC32 → NC33 step: image with `richdocuments-10.x` (NC33-compatible,
  whenever that's released).

If you try NC32 → NC33 with `richdocuments-9.0.6` baked in, the
post-upgrade `apps` Job will fail enabling `richdocuments` because
it's incompatible with NC33. Plan the app set per major.

## When NC's minimum supported version drifts

The chart targets the current and previous NC majors. If your install
fell behind (e.g., still on NC30 when the chart only supports NC31+),
you need to first upgrade to a chart version that still supports your
current NC major, run that intermediate upgrade, then upgrade the
chart and target the next major.

This is exactly the scenario where you keep a careful inventory of:
- Current NC major and patch.
- Chart version that's compatible with that NC major.
- All bundled apps' compatibility ranges.

…and plan a sequence of (chart-version, NC-major) pairs to walk through.

## Verification gates between steps

After each major upgrade, before initiating the next:

| Check | Command |
|---|---|
| NC major matches target | `occ status --output=json \| jq .versionstring` |
| No pending migrations | `helm test nextcloud -n nextcloud` |
| No queued repair-style background jobs | `occ background-job:list \| grep -i repair` |
| Web UI accessible | manual: log in, browse files |
| Collabora editor opens | manual: open a `.docx` |
| Cron is running on schedule | `kubectl -n nextcloud get cronjob` (LAST SCHEDULE recent) |

If any check fails, do NOT proceed to the next major. Roll forward
(fix the issue, re-run the current major's upgrade) or roll back
(restore DB, revert image) — both are documented in
[`failure-modes.md`](failure-modes.md).
