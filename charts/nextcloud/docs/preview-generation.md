# Preview Generation

This chart separates preview generation into two concerns:

| Concern | Chart values | Runtime owner |
|---|---|---|
| Scheduling | `previews.generator.*` | `cron.php` or the dedicated `preview` CronJob |
| Rendering | `previews.providers.*`, `imaginary.*` | Nextcloud providers, optionally backed by Imaginary |

## Imaginary

Imaginary is a renderer. It receives preview resize and rasterization
requests from Nextcloud over HTTP and returns the rendered image. It does not
own the previewgenerator queue, does not talk to Postgres, and does not
persist preview objects. Nextcloud still decides when preview work runs and
stores the result.

When `imaginary.enabled=true`, the chart deploys an internal `imaginary`
Deployment and Service. Nextcloud uses it only when
`previews.providers.mode` selects an Imaginary-backed provider policy.

The default image is Nextcloud's AIO Imaginary image:
`ghcr.io/nextcloud-releases/aio-imaginary:20260527_140826`. Its entrypoint
already starts Imaginary on port 9000 with Nextcloud-oriented defaults,
including `-return-size`. Leave `imaginary.args` empty for this image. Set
`imaginary.args` only when adding custom flags or replacing the image.

The chart keeps the Imaginary container at `capabilities.drop: [ALL]` by
default. For HEIC previews, Nextcloud's Imaginary guidance requires
`SYS_NICE`; add it explicitly:

```yaml
imaginary:
  containerSecurityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop: [ALL]
      add: [SYS_NICE]
    readOnlyRootFilesystem: true
```

## Provider Modes

`previews.providers.mode=nextcloudDefault` leaves `enabledPreviewProviders`
unset. Nextcloud uses its built-in provider list.

`previews.providers.mode=imaginaryOnly` renders:

```php
'enabledPreviewProviders' => [
  'OC\Preview\Imaginary',
  'OC\Preview\ImaginaryPDF',
],
'preview_imaginary_url' => 'http://nextcloud-nextcloud-imaginary:9000',
```

Use this when the in-chart Imaginary service should handle image and PDF
preview rendering.

`previews.providers.mode=custom` renders `previews.providers.custom`
exactly. Use this only when you intentionally manage the full provider list.

## Generator Modes

`previews.generator.mode=backgroundJob` is the chart default. The chart
auto-enables `previewgenerator` and sets:

```sh
php occ config:app:set --no-interaction previewgenerator job_disabled --value="false" --type=boolean
```

The normal Nextcloud `cron.php` CronJob runs previewgenerator's app
background job.

`previews.generator.mode=dedicatedCronJob` renders the chart's `preview`
CronJob. It runs:

```sh
php /var/www/html/occ preview:pre-generate
```

The apps Job sets:

```sh
php occ config:app:set --no-interaction previewgenerator job_disabled --value="true" --type=boolean
```

This keeps one queue owner and gives operators separate resources, logs, Job
history, and scheduling for preview work.

`previews.generator.mode=disabled` does not auto-enable or configure
previewgenerator.

## Production Profile

For media-heavy HA deployments, use Imaginary plus the dedicated preview
CronJob:

```yaml
imaginary:
  enabled: true

previews:
  providers:
    mode: imaginaryOnly
  generator:
    mode: dedicatedCronJob
    jobMaxExecutionTime: 300
    jobMaxPreviews: 0

preview:
  schedule: "*/10 * * * *"
  resources:
    requests: { cpu: 100m, memory: 256Mi }
    limits:   { memory: 512Mi }
```

## Upgrade Behavior

During schema-changing upgrades, the lifecycle Job always suspends the normal
`cron` CronJob and scales the DB-touching `web` and `notify-push` Deployments
to zero. When `previews.generator.mode=dedicatedCronJob`, it also suspends the
`preview` CronJob and waits for any active preview Job to finish before running
`occ upgrade`.

The chart renders `spec.suspend: false` on CronJobs so Helm can restore them
after the upgrade through three-way merge.
