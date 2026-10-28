# Migration detection: how the gate decides

The file you want to understand if you're modifying the gate, debugging
why it fired (or didn't), or porting the chart to a future Nextcloud
version. This is the deepest part of the upgrade logic — everything
else is orchestration plumbing.

## What problem the gate solves

For an installed database, we need to answer one question on every lifecycle
run: **does the incoming image require database work against the current
cluster state?** Not "is the version newer" (that's the wrong proxy in this
chart). Not "has anything in the release changed" (most syncs are
config-only). Specifically: are there migrations on the filesystem of the new
image that haven't been recorded as executed in the DB?

The gate must answer this from inside the lifecycle Job pod that boots on the
*new* image but talks to the *old*, restored, or partially-migrated DB.

## The two APIs the gate uses

### `\OC\DB\MigrationService::getAvailableVersions()` + `getMigratedVersions()`

The gate diffs these two public methods on `\OC\DB\MigrationService`:

- `getAvailableVersions()` — array of migration version strings the
  scope has on disk. Internally scans `$appPath/lib/Migration/Version*.php`
  (or `core/Migrations/Version*.php` for the `core` scope).
- `getMigratedVersions()` — array of migration version strings the
  scope has recorded in `oc_migrations`. Internally
  `SELECT version FROM oc_migrations WHERE app = ?`.

Per-scope instance:

```php
$svc = new \OC\DB\MigrationService('core', $conn);                // core/Migrations/
$svc = new \OC\DB\MigrationService('richdocuments', $conn);        // apps/richdocuments/lib/Migration/
                                                                   // or custom_apps/richdocuments/lib/Migration/
```

```php
$available = $svc->getAvailableVersions();
$migrated  = $svc->getMigratedVersions();
$pending   = array_diff($available, $migrated);
// $pending is empty → nothing to migrate for this scope
// $pending is non-empty → run orchestration (for scopes occ will touch)
```

The set-diff itself matches the body of NC's private
`MigrationService::getMigrationsToExecute('latest')` (same input
sources, same `array_diff` semantics). But the diff alone is **not** a
faithful predictor of what `occ upgrade` will actually run — see the
per-app gate below.

Source: `lib/private/DB/MigrationService.php`. The private method's
relevant body, for reference:

```php
private function getMigrationsToExecute($to) {
    $knownMigrations   = $this->getMigratedVersions();
    $availableMigrations = $this->getAvailableVersions();
    $toBeExecuted = [];
    foreach ($availableMigrations as $v) {
        if ($to !== 'latest' && ($this->sortMigrations($v, $to) > 0)) {
            continue;                  // never active when $to = 'latest'
        }
        if ($this->shallBeExecuted($v, $knownMigrations)) {
            $toBeExecuted[] = $v;
        }
    }
    return $toBeExecuted;
}
```

`shallBeExecuted()` is a pure `!in_array($v, $knownMigrations)` check.
With `$to = 'latest'` (the value `migrate()` defaults to), the version
filter is inactive — the diff is just `available \ migrated`.

### `\OCP\App\IAppManager::isUpgradeRequired($appId)`

Returns true if the app's `info.xml` `<version>` differs from its
`oc_appconfig.<app>.installed_version` (string `version_compare`
equality). This is the **app-level version bump signal**.

Source: `lib/private/App/AppManager.php`.

It serves two roles in the gate:

1. **Light-path signal (rc=1).** An app's code was bumped (new
   `info.xml` version) but no schema changes. `MigrationService`
   returns empty for that app; `isUpgradeRequired` returns true. The
   gate distinguishes this and produces rc=1 (light path, no
   scale-down) instead of rc=2 (full orchestration).
2. **Per-app gate on the migration diff.** `occ upgrade` only calls
   `MigrationService::migrate()` for an app when `isUpgradeRequired`
   returns true (`OC\Updater::doAppUpgrade`, server stable32
   `Updater.php:322`). Therefore the gate **must** skip the file-vs-db
   diff for non-core apps where `isUpgradeRequired` is false — anything
   it finds there is a migration `occ upgrade` would silently refuse
   to run, and reporting it would trigger unwarranted full
   orchestration. **Core has no such gate**: `doCoreUpgrade` always
   calls `MigrationService('core', $conn)->migrate()` unconditionally.

The canonical offender for this is **circles**: it pins
`<version>32.0.0</version>` in `info.xml` across the entire v32.x
point-release line (v32.0.0 and later v32.x releases declare the same
version),
but new migration files appear in patch releases. Without the
`isUpgradeRequired` carve-out, every image bump within a NC32.x line
that brings a new circles migration file would falsely flag schema
work pending. The gate matches `occ upgrade`'s actual behavior by
applying the same per-app gate before the diff:

```php
foreach (array_merge(['core'], $apps) as $scope) {
    if ($scope !== 'core' && !$appManager->isUpgradeRequired($scope)) {
        continue; // occ upgrade would skip this app's migrate() call
    }
    // … set-diff …
}
```

## Exit codes

The gate's exit codes are the contract between the PHP script and the
shell orchestrator. **This table is the single source of truth.**

| rc | Meaning | Orchestrator action |
|---|---|---|
| 0 | Nothing pending | exit 0; Helm proceeds with rolling update |
| 1 | At least one app's `info.xml` version > `installed_version`, but `MigrationService` returns empty for everyone | `exec nc-upgrade.sh` (light path, no scale-down) |
| 2 | Pending migrations for `core`, or for any enabled app whose `isUpgradeRequired` is true (i.e. any scope `occ upgrade` will actually invoke `migrate()` on) | Full orchestration: scale-down, drain, then `exec nc-upgrade.sh` |
| 11 | Bootstrap failure or `MigrationService` constructor signature mismatch (NC API drift) | FATAL — Helm release aborts; operator investigates |
| 12 | DB connection accepts but `SELECT 1` fails (auth or query failure distinct from rc=11) | FATAL — same handling |
| ≥20 | Unexpected error | FATAL |

`rc=1` and `rc=2` may overlap in practice (a major NC upgrade has both
pending migrations AND app version bumps). The gate prioritizes rc=2 —
if any migration is pending, the safer full orchestration runs.

## Why this beats `occ status .version`

`occ status .version` returns `\OCP\Util::getVersion()` which loads
`/var/www/html/version.php`. This is the **image** version, not the DB.

`OC::needUpgrade()` also reads from `config.php`'s `version` key — which
in this chart is re-rendered from `version.php` at every pod start. So
`needUpgrade()` returns false structurally in this chart.

Both signals are useless as an upgrade gate. This matters after a database
restore too: the desired image can remain newer while the restored DB is
older, and the rendered config still points at the image version. The DB-side
signals (`oc_migrations` and `oc_appconfig.installed_version`) are the only
durable record of where the installed system actually is.

## Why filename heuristics like `Version${MAJOR}000*` are wrong

NC release branches sometimes ship **future-major migration files** in
the codebase before the next major has tagged. Two concrete examples
in NC32:

- `v32.0.4` shipped `core/Migrations/Version33000Date20251209123503.php`.
- `v32.0.7` shipped `core/Migrations/Version34000Date20260318095645.php`
  (ALTER TABLE `oc_jobs.argument` from string to TEXT).

`MigrationService::migrate('latest')` has no version cap. When you
upgrade to v32.0.7, both the `Version33000*` and `Version34000*`
migrations execute and get recorded in `oc_migrations`.

A naive gate that filtered the image's migration files by major
version would miss these. The current gate doesn't filter — it just
diffs the filesystem against `oc_migrations`. Whatever NC's
MigrationService would run, our gate sees.

## Future-proofing

If NC ever changes the `MigrationService` API (constructor signature,
method names, return types), the gate's self-test catches it and
returns rc=11. The PHP script will need to be updated to match the
new API.

If NC moves migration storage out of `oc_migrations` (unlikely; the
table is a stable contract since NC12 or earlier), the underlying
`getMigratedVersions()` query in `MigrationService` will follow,
and our gate will follow it transitively.

If NC adds a new app-level upgrade signal beyond `isUpgradeRequired`
(e.g., a "needs repair step but no migration" flag), the gate may
miss it. Mitigation: the `helm test` Pod runs the gate after every
install/upgrade; if a regression appears in NC's upgrade behavior, the
test will start failing on a known-good cluster, alerting the operator.

## The `helm test` companion

`charts/nextcloud/templates/tests/test-upgrade-gate.yaml` runs the
same gate after `helm install` / `helm upgrade` and asserts rc=0. This
catches:

- Gate regressions where it falsely reports pending work (would
  cause unnecessary orchestration on subsequent upgrades).
- API drift where future NC releases change the migration framework.
- DB auth misconfiguration after a values change.

```sh
helm test nextcloud -n nextcloud
# PASS: gate reports nothing pending.
```

The test does NOT verify the orchestration body itself (scale-down,
drain). That requires a real version-changing helm upgrade and is
out of scope for a chart self-test.

## Modifying the gate

The PHP source lives in the image-template repository and is baked into the
runtime image at `/usr/local/lib/nc-upgrade-gate.php`. To modify it:

1. Edit the gate source in the image-template repository.
2. Run the image-template syntax check for the gate source.
3. Rebuild the image (with bumped tag).
4. Push.
5. Update the chart's `image.tag` value.
6. Run `helm upgrade` or trigger an Argo sync. The lifecycle Job picks up the
   new gate.

Keep the exit code contract stable — the orchestrator shell script
treats rc=0/1/2 with specific semantics. Adding new codes for new
states is OK; reusing existing codes for different meanings will
break the orchestration.

## Related source files

- Image-template gate source — the gate itself.
- Image-template upgrade orchestrator source — consumer of the gate's
  exit code.
- Image-template upgrade script source — inner script that runs `occ upgrade`,
  invoked by the orchestrator on rc=1 and rc=2.
- `charts/nextcloud/templates/job-lifecycle.yaml` — the lifecycle Job that
  runs install or delegates installed databases to the orchestrator.
- `charts/nextcloud/templates/tests/test-upgrade-gate.yaml` — the
  `helm test` Pod that verifies the gate.
