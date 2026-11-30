# nextcloud

![Version](https://img.shields.io/badge/Version-0.17.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 32.0.10](https://img.shields.io/badge/AppVersion-32.0.10-informational?style=flat-square)

Nextcloud HA Helm chart for self-hosted Kubernetes with external Postgres
(via PgBouncer / CNPG), Redis Sentinel (via TCP VIP), and S3 (MinIO/Ceph)
as primary storage. Runtime image must satisfy the published image contract.

This is a highly opinionated, image-contract-driven high-availability chart for
Nextcloud on Kubernetes. High availability is the primary feature: web,
notify_push, cron, preview generation, metrics, lifecycle, app-management, and
post-upgrade work are separate Kubernetes workloads with explicit upgrade
orchestration.

It is not a generic chart for arbitrary Nextcloud images.

## Why This Chart

Use this chart instead of a general-purpose community chart when you want these
opinions baked into the release process:

- **High availability first.** Web, notify_push, cron, preview generation,
  metrics, lifecycle, app-management, and post-upgrade work are separate
  Kubernetes workloads instead of one large all-purpose pod.
- **Nextcloud-aware lifecycle.** One lifecycle Job classifies first install,
  no-op syncs, app-only upgrades, and schema-changing upgrades. Routine changes
  keep rolling; schema-changing upgrades quiesce only the DB-touching workloads
  that must stop.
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

## High Availability And Upgrades

The chart keeps routine rollouts boring and makes schema-changing upgrades
explicit. The lifecycle Job classifies each install/upgrade/sync as first
install, no-op, app-only, or schema work. Only schema work quiesces
DB-touching workloads before running `occ upgrade`; ordinary Deployment
changes stay rolling.

Read the HA and upgrade docs:

- [`docs/upgrades/architecture.md`](docs/upgrades/architecture.md) explains the
  HA workload model and upgrade orchestrator.
- [`docs/upgrades/sequencing.md`](docs/upgrades/sequencing.md) describes the
  no-op, app-only, and schema-migration paths.
- [`docs/upgrades/runbook.md`](docs/upgrades/runbook.md) is the operator
  procedure for running and watching upgrades.
- [`docs/upgrades/migration-detection.md`](docs/upgrades/migration-detection.md)
  documents how pending migrations are detected.
- [`docs/upgrades/failure-modes.md`](docs/upgrades/failure-modes.md) covers
  recovery paths.
- [`docs/upgrades/gitops.md`](docs/upgrades/gitops.md) covers GitOps-specific
  behavior.
- [`docs/preview-generation.md`](docs/preview-generation.md) explains how
  dedicated preview generation keeps expensive work out of web pods.

## Runtime Image Contract

The public companion image is a proof-of-concept reference for fast testing.
Production operators should build their own compliant image from the image
template workflow. See [`docs/image-contract.md`](docs/image-contract.md).

## Trust, TLS, And Private CAs

Trust and TLS behavior is split between the runtime image contract and the
chart values that wire specific clients:

- [`docs/custom-ca-trust.md`](docs/custom-ca-trust.md) explains the general
  Nextcloud outbound HTTPS trust model.
- [`docs/postgresql-tls.md`](docs/postgresql-tls.md) documents why PostgreSQL
  TLS is out of scope for the chart on Nextcloud 32.
- [`docs/redis-tls.md`](docs/redis-tls.md) covers Redis TLS peer verification
  and client scheme normalization.
- [`docs/s3-collabora-private-ca.md`](docs/s3-collabora-private-ca.md) covers
  private CA trust for S3 and Collabora.
- [`docs/ca-rotation.md`](docs/ca-rotation.md) covers CA rotation patterns.

**Homepage:** <https://github.com/jorijn-schrijvershof/nextcloud-platform-helm-chart>

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| jorijn | <jorijn@jorijn.com> |  |

## Source Code

* <https://github.com/jorijn-schrijvershof/nextcloud-platform-helm-chart>

## Runtime Contracts

### Object Storage

S3 is primary object storage, not optional secondary storage. Configure it from
the first install. Use one exclusive bucket for one Nextcloud instance; object
names are opaque Nextcloud implementation details. Treat the database, object
store, and instance Secret (`instanceid`, `passwordsalt`, `secret`) as one
backup/restore unit. Enabling `objectStore.*` is not a local-to-S3 migration
path for existing local files.

### Reverse Proxy Trust

TLS terminates upstream and the pod sees plaintext HTTP. The chart does not set
`overwriteprotocol` by default; Nextcloud derives the public scheme from
trusted `X-Forwarded-*` headers. When chart-managed routing is enabled,
`trustedProxies` is required and must name the ingress controller, gateway,
tunnel, or service-mesh addresses that are allowed to set forwarded headers.
The chart does not trust a broad private CIDR by default.

### Metrics

For the 1.0 roadmap, metrics use the NC32 serverinfo exporter path:
configure `serverinfo.tokenSecret` and enable `metrics.enabled` when the chart
should deploy the exporter. Native NC33 OpenMetrics support is future work.

## Email (SMTP)

Outbound email is opt-in via the `mail` block (`mail.enabled: true`). Credentials
are secret-only — reference an existing Secret via `mail.secretKeys.{name,password}`;
the chart never generates a Secret. Configure both for an authenticated relay, or
neither for an unauthenticated in-cluster relay.

Under `config_is_read_only` the admin **Settings → Basic settings → Email server**
form is read-only (expected). The **Send test email** button still works and is the
recommended way to validate the relay (set the admin's personal email first).

| Provider | host | port | secure | auth |
|---|---|---|---|---|
| AWS SES | `email-smtp.<region>.amazonaws.com` | 587 | `""` | yes (IAM SMTP creds) |
| SendGrid | `smtp.sendgrid.net` | 587 | `""` | yes (username literal `apikey`) |
| Mailgun | `smtp.mailgun.org` (**not** `.com` — cert CN) | 587 | `""` | yes |
| Implicit-TLS SaaS | (provider) | 465 | `"ssl"` | yes |
| In-cluster relay | `relay.svc.cluster.local` | 25 | `""` | no (omit secretKeys) |
| Self-signed relay | `relay.internal` | 587 | `""` | optional + `tls.verifyPeer: false` |

`tls.verifyPeer: false` is a trusted-network-only escape hatch — it voids transport
authentication (MITM exposure). For advanced TLS (custom `peer_name`/`cafile`), use
the raw `mail.streamOptions` passthrough, which overrides `tls.verifyPeer`.

## Routing And trustedProxies

The chart exposes the `web` and `notify-push` Services through one of three
mutually-exclusive flavors (or none — set all to `enabled: false` if traffic
reaches the Services another way, e.g. a Cloudflare Tunnel). Enable at most one:

| Flavor | `routing.*.enabled` | Resource | TLS reference |
|---|---|---|---|
| Gateway API | `routing.gateway` | `HTTPRoute` | Gateway listener (operator-owned) |
| Classic Ingress | `routing.ingress` | `Ingress` | `routing.ingress.tls.secretName` |
| Traefik | `routing.ingressRoute` | `IngressRoute` + `Middleware` | `routing.ingressRoute.tls.secretName` |

Nextcloud config is identical across flavors: TLS terminates upstream and the
pod sees plaintext HTTP. The chart does not set `overwriteprotocol` by default;
Nextcloud derives the scheme from forwarded headers sent by explicitly trusted
proxies. When chart-managed routing is enabled, `trustedProxies` is required.
The chart does not default to a broad private CIDR because proxy trust is
cluster-specific. Set it to the ingress controller, gateway, tunnel, or
service-mesh addresses that are allowed to set `X-Forwarded-*` headers.
`overwrite.cli.url` is derived from `publicHost`. The chart ships no
controller-specific annotation defaults.

### notify_push

`notifyPush.routing.mode` defaults to `hostname` (a dedicated host such as
`push.example.com`): a plain `/` route with no prefix rewrite, identical across
all flavors. Set `notifyPush.routing.host`. The alternative, `subpath`, serves
notify_push at `<publicHost>/push` and strips the prefix per-flavor — on classic
Ingress this is **nginx-only** and you must supply the rewrite annotation via
`routing.ingress.annotations` yourself.

### Per-controller operational settings

These edge-proxy defaults differ by controller and affect Nextcloud; set them on
your controller (not in this chart):

| Concern | nginx Ingress | Traefik | Gateway API |
|---|---|---|---|
| Upload body size | `proxy-body-size: "0"` (default 1m → 413) | unlimited by default | unlimited by default |
| WebSocket / upload-assembly read timeout | `proxy-read-timeout: "3600"` (default 60s) | generous default | route timeout if exposed |
| Proxy buffer size (large WebDAV PROPFIND) | tune `proxy-buffer-size` | default ok | default ok |

`routing.ingressRoute` requires Traefik's CRDs to be installed in the cluster.
Existing Traefik middleware can be attached to the primary Nextcloud web route
with `routing.ingressRoute.middlewares`. References use Traefik's native shape;
`namespace` is optional and only works when Traefik allows cross-namespace CRD
references. The chart does not create these middleware resources, and it does
not copy them onto the notify_push route. Use mapping entries as shown below;
bare middleware-name strings are intentionally rejected by the values schema:

```yaml
routing:
  ingressRoute:
    middlewares:
      - name: nextcloud-headers
      - name: shared-rate-limit
        namespace: traefik-system
```

## Preview Generation

Preview scheduling and rendering are documented in
[`docs/preview-generation.md`](docs/preview-generation.md). In short,
`previews.generator.*` decides when preview work runs, while `imaginary.*` is
only the optional rendering backend.

## Additional Nextcloud System Config

Use `nextcloudConfig.extra` for non-secret Nextcloud `$CONFIG` options that do
not have a first-class chart value:

```yaml
nextcloudConfig:
  extra:
    allow_local_remote_servers: true
    user_oidc:
      some_future_option: false
```

Values must be JSON-compatible booleans, strings, numbers, lists, or nested
maps. The chart serializes them as JSON and decodes them in a chart-owned
`zz-extra.config.php`; raw PHP is never evaluated. Everything in this block is
visible in a ConfigMap, so never put passwords, tokens, credentials, or other
secrets here. The serialized JSON is limited to 65536 bytes. Prefer first-class
values when available: the chart rejects paths it already owns, including
database, Redis, object-store, instance, mail, read-only-config, routing,
logging, preview, and other runtime settings.

Each top-level key supplied by `extra` replaces that key from an earlier
Nextcloud config file. Nested chart-owned subpaths that are explicitly allowed
to coexist (`user_oidc` and `log.condition`) are carried into the final file by
the chart.

> [!WARNING]
> `allow_local_remote_servers: true` allows Nextcloud to connect to local and
> private addresses. Only enable it for a deliberate integration, and restrict
> pod egress (for example with NetworkPolicy and an egress proxy) to limit SSRF
> impact.

## Examples

Public, non-secret overlays live in [`../../examples`](../../examples). Merge
them with `charts/nextcloud/ci/values-minimal.yaml` or with your own Secret
references before rendering.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| adminUser | object | `{"secretKeys":{"password":{"key":"password","secretName":""},"username":{"key":"username","secretName":""}}}` | Admin credentials used only at first install. Required. |
| adminUser.secretKeys | object | `{"password":{"key":"password","secretName":""},"username":{"key":"username","secretName":""}}` | Per-value Secret references. Each value is { secretName, key }. |
| apps | object | `{"disable":[],"enable":["firstrunwizard"]}` | Apps to ensure enabled post-install/upgrade. |
| apps.disable | list | `[]` | Apps to ensure disabled post-install/upgrade. |
| clamav | object | `{"avBlockUnreachable":true,"enabled":false,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"freshclam":{"enabled":true},"image":{"digest":"","pullPolicy":"IfNotPresent","repository":"clamav/clamav","tag":"1.5.3"},"podAnnotations":{},"podDisruptionBudget":{"maxUnavailable":1},"podLabels":{},"podSecurityContext":{"fsGroup":101,"runAsGroup":101,"runAsUser":100},"probes":{},"replicas":2,"resources":{"limits":{"ephemeral-storage":"4Gi","memory":"4Gi"},"requests":{"cpu":"250m","ephemeral-storage":"2Gi","memory":"2Gi"}},"runAsGroup":101,"runAsUser":100,"strategy":{"rollingUpdate":{"maxSurge":1,"maxUnavailable":0},"type":"RollingUpdate"},"streamMaxLength":17179869184,"topologySpread":[{"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway"}]}` | ClamAV antivirus scanning via the files_antivirus app. When enabled, the chart deploys a clamd Deployment + Service and auto-configures the Nextcloud app via occ. The files_antivirus app is baked into the image. |
| clamav.avBlockUnreachable | bool | `true` | Block uploads when clamd cannot be reached. Disable this to keep uploads available during ClamAV outages, accepting that they will not be scanned. |
| clamav.enabled | bool | `false` | Deploy ClamAV clamd daemon for upload-time virus scanning. |
| clamav.freshclam.enabled | bool | `true` | Enable live virus definition updates via freshclam. Set to false to use the image's pre-seeded definitions without internet access. Update definitions by pinning a newer image tag. |
| clamav.image.digest | string | `""` | Image digest (sha256:...). When set, wins over `tag`. Mutually exclusive with `tag`. _validate.tpl enforces this. |
| clamav.image.tag | string | `"1.5.3"` | Image tag. Mutually exclusive with `digest`. |
| clamav.podSecurityContext | object | `{"fsGroup":101,"runAsGroup":101,"runAsUser":100}` | Pod-level security context override. ClamAV runs as UID/GID 100 (clamav), not 33 (www-data). fsGroup must match so emptyDir volumes are writable. |
| clamav.runAsUser | int | `100` | UID the ClamAV container runs as. The official Alpine image defines user clamav (100) / group clamav (101). |
| clamav.streamMaxLength | int | `17179869184` | Maximum stream size clamd accepts (bytes). The chart syncs this to files_antivirus av_stream_max_length automatically. Acts as an effective upload size limit when av_block_unreachable is enabled. |
| collabora | object | `{"url":"","wopiAllowlist":[],"wopiCallbackUrl":""}` | Optional Collabora integration (configures richdocuments app to point at it). |
| collabora.url | string | `""` | Full https URL of the Collabora install (empty disables integration). |
| collabora.wopiAllowlist | list | `[]` | richdocuments `wopi_allowlist` — CIDRs allowed to call WOPI callbacks. |
| collabora.wopiCallbackUrl | string | `""` | Internal URL Collabora uses for the WOPI back-channel. |
| cron | object | `{"affinity":null,"containerSecurityContext":null,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"nodeSelector":null,"podAnnotations":{},"podLabels":{},"podSecurityContext":null,"priorityClassName":null,"resources":{"limits":{"ephemeral-storage":"5Gi","memory":"2Gi"},"requests":{"cpu":"100m","ephemeral-storage":"1Gi","memory":"512Mi"}},"runtimeClassName":null,"schedule":"*/5 * * * *","tolerations":null,"topologySpread":[]}` | Cron CronJob. |
| cron.schedule | string | `"*/5 * * * *"` | Cron schedule. |
| customCommands | object | `{"commands":[],"extraEnv":[]}` | User-supplied shell commands run inside the apps Job on EVERY deploy (post-install + post-upgrade), AFTER the chart's own app configuration, so a command reconfiguring an app the chart also touches wins. For apps the chart has no native block for (e.g. drawio). Commands run under `set -eu`; a failing command fails the deploy — append `|| true` to opt one into best-effort. Commands MUST be idempotent (they re-run on every deploy). Write the full `php /var/www/html/occ ...`; nothing is rewritten. |
| customCommands.commands | list | `[]` | Shell commands run verbatim in the apps Job on every deploy, after the chart's own app configuration. Write the full `php /var/www/html/occ ...`. |
| customCommands.extraEnv | list | `[]` | Env for the commands above. Standard EnvVar shape, so secretKeyRef, configMapKeyRef, fieldRef etc. all work. Use secretKeyRef for secrets and configMapKeyRef for non-secret config — neither lands in the manifest. A plaintext `value:` is allowed (quick non-secret flags) but emits a NOTES.txt warning, because plaintext leaks into the rendered manifest, `kubectl describe job`, and the container's process args. |
| database | object | `{"notifyPushSecretKeys":{},"secretKeys":{"host":{"key":"host","secretName":""},"name":{"key":"dbname","secretName":""},"password":{"key":"password","secretName":""},"port":{"key":"port","secretName":""},"user":{"key":"username","secretName":""}}}` | External PostgreSQL connection (via PgBouncer). Defaults match CNPG-generated Secrets (dbname/username). Tip: keep all keys in one Secret with a YAML merge-key anchor in your own values:   database:     secretKeys:       host: { <<: &dbref { secretName: nc-db }, key: host }       port: { <<: *dbref, key: port } |
| database.notifyPushSecretKeys | object | `{}` | Optional per-key override for notify_push only. notify_push (sqlx) collides under PgBouncer transaction pooling; point host at the unpooled primary. Any key omitted here falls back to secretKeys above. host is required when this block is present (see _validate.tpl). |
| defaultPhoneRegion | string | `""` | Default region for validating phone numbers entered without a country code, as an uppercase ISO 3166-1 alpha-2 code (e.g. "NL", "US", "GB"). Surfaces as `default_phone_region` in config.php. Left empty: Nextcloud rejects profile phone numbers entered without a country code and shows an admin-overview notice (numbers in +E.164 form are still accepted). Must be uppercase — Nextcloud's notice only checks presence, but libphonenumber silently fails to parse a lowercase or malformed code. |
| extraManifests | list | `[]` | Generic passthrough for routing setups no first-class flavor models (custom Middlewares, IngressRouteTCP, ServersTransport, multi-cluster). Each entry is a string rendered with `tpl` against the root context, so it may use {{ include "nextcloud.componentName" ... }} / {{ .Release.* }}. NOT mutually exclusive with the flavors above. |
| fullnameOverride | string | `""` | Override the full release name used as the base for resource names. |
| gitops | object | `{"argocd":{"enabled":false}}` | GitOps controller integration. |
| gitops.argocd.enabled | bool | `false` | Render Argo CD hook/sync-wave annotations instead of Helm hook annotations for lifecycle Jobs. Required when Argo CD manages the chart because Argo cannot distinguish Helm install from upgrade. |
| global.affinity | object | `{}` |  |
| global.clusterDomain | string | `"cluster.local"` | Kubernetes cluster DNS domain. Override when the cluster uses a non-default --cluster-domain (e.g. "cluster.internal"). |
| global.commonAnnotations | object | `{}` | commonAnnotations added to every chart-managed resource's metadata.annotations. |
| global.commonLabels | object | `{}` | commonLabels added to every chart-managed resource's metadata.labels. |
| global.containerSecurityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container-level securityContext applied to main containers unless a workload overrides. |
| global.imagePullSecrets | list | `[]` | imagePullSecrets applied to every pod. |
| global.nodeSelector | object | `{}` | Default scheduling overrides. |
| global.podSecurityContext | object | `{"fsGroup":33,"runAsGroup":33,"runAsNonRoot":true,"runAsUser":33,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod-level securityContext applied unless a workload overrides. Only fields valid at PodSpec.securityContext. |
| global.priorityClassName | string | `""` | Default priorityClass. |
| global.runtimeClassName | string | `""` | Default runtimeClassName (gVisor / Kata / etc.). Empty means "use cluster default RuntimeClass". |
| global.tolerations | list | `[]` |  |
| image | object | `{"digest":"","pullPolicy":"IfNotPresent","repository":"ghcr.io/jorijn-schrijvershof/nextcloud-platform-image-template","tag":""}` | Compliant Nextcloud FPM runtime image. See docs/image-contract.md. |
| image.digest | string | `""` | Image digest (sha256:...). When set, wins over `tag` and the image reference becomes `repo@sha256:...`. Recommended for production: pinned digests survive registry tag mutation. Mutually exclusive with `tag`. |
| image.pullPolicy | string | `"IfNotPresent"` | Pull policy. |
| image.repository | string | `"ghcr.io/jorijn-schrijvershof/nextcloud-platform-image-template"` | Image repository. |
| image.tag | string | `""` | Image tag (matches Nextcloud version + build number; e.g. "32.0.10-1"). Mutually exclusive with `digest` — set one, not both. _validate.tpl enforces this. |
| imaginary | object | `{"args":[],"enabled":false,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"image":{"digest":"","pullPolicy":"IfNotPresent","repository":"ghcr.io/nextcloud-releases/aio-imaginary","tag":"20260527_140826"},"podAnnotations":{},"podDisruptionBudget":{"maxUnavailable":1},"podLabels":{},"probes":{},"replicas":2,"resources":{"limits":{"ephemeral-storage":"2Gi","memory":"1Gi"},"requests":{"cpu":"250m","ephemeral-storage":"1Gi","memory":"256Mi"}},"runAsUser":65534,"strategy":{"rollingUpdate":{"maxSurge":"25%","maxUnavailable":"25%"},"type":"RollingUpdate"},"topologySpread":[{"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway"}]}` | Imaginary image-preview service (optional). |
| imaginary.args | list | `[]` | Extra Imaginary server arguments. The default AIO entrypoint already sets -return-size, -max-allowed-resolution, and listens on PORT=9000. Use this for custom flags or when replacing the image. |
| imaginary.image.digest | string | `""` | Image digest (sha256:...). When set, rendered manifests use repository@digest. |
| imaginary.runAsUser | int | `65534` | UID/GID the imaginary container runs as. The AIO image declares USER 65534; keep it explicit so pod-level www-data defaults do not change it. |
| instance | object | `{"secretKeys":{"instanceid":{"key":"instanceid","secretName":""},"passwordsalt":{"key":"passwordsalt","secretName":""},"secret":{"key":"secret","secretName":""}}}` | Stable per-install identifiers. Required, never rotated.   kubectl create secret generic nc-instance \     --from-literal=instanceid=$(openssl rand -hex 16) \     --from-literal=passwordsalt=$(openssl rand -hex 32) \     --from-literal=secret=$(openssl rand -hex 32) |
| instance.secretKeys | object | `{"instanceid":{"key":"instanceid","secretName":""},"passwordsalt":{"key":"passwordsalt","secretName":""},"secret":{"key":"secret","secretName":""}}` | Per-value Secret references. Each value is { secretName, key }. |
| jobs | object | `{"apps":{"activeDeadlineSeconds":600,"affinity":null,"containerSecurityContext":null,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"nodeSelector":null,"podAnnotations":{},"podLabels":{},"podSecurityContext":null,"priorityClassName":null,"resources":{"limits":{"ephemeral-storage":"5Gi","memory":"2Gi"},"requests":{"cpu":"250m","ephemeral-storage":"1Gi","memory":"512Mi"}},"runtimeClassName":null,"tolerations":null,"topologySpread":[]},"lifecycle":{"activeDeadlineSeconds":3600,"affinity":null,"containerSecurityContext":null,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"nodeSelector":null,"podAnnotations":{},"podLabels":{},"podSecurityContext":null,"priorityClassName":null,"resources":{"limits":{"ephemeral-storage":"5Gi","memory":"2Gi"},"requests":{"cpu":"250m","ephemeral-storage":"1Gi","memory":"512Mi"}},"runtimeClassName":null,"tolerations":null,"topologySpread":[]},"postUpgrade":{"activeDeadlineSeconds":7200,"affinity":null,"containerSecurityContext":null,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"nodeSelector":null,"podAnnotations":{},"podLabels":{},"podSecurityContext":null,"priorityClassName":null,"repairExpensive":true,"resources":{"limits":{"ephemeral-storage":"5Gi","memory":"2Gi"},"requests":{"cpu":"250m","ephemeral-storage":"1Gi","memory":"512Mi"}},"runtimeClassName":null,"tolerations":null,"topologySpread":[]},"upgrade":{"cronDrainTimeoutSeconds":300,"rbac":{"create":true}}}` | Lifecycle and hook Job tuning. |
| jobs.apps.activeDeadlineSeconds | int | `600` | Worst case: app enable/disable across a large app set. |
| jobs.lifecycle.activeDeadlineSeconds | int | `3600` | Worst case: first install, pod drain, cron drain, and occ upgrade on a large instance. On multi-million-row oc_filecache instances, bump to 7200. |
| jobs.postUpgrade | object | `{"activeDeadlineSeconds":7200,"affinity":null,"containerSecurityContext":null,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"nodeSelector":null,"podAnnotations":{},"podLabels":{},"podSecurityContext":null,"priorityClassName":null,"repairExpensive":true,"resources":{"limits":{"ephemeral-storage":"5Gi","memory":"2Gi"},"requests":{"cpu":"250m","ephemeral-storage":"1Gi","memory":"512Mi"}},"runtimeClassName":null,"tolerations":null,"topologySpread":[]}` | Post-upgrade Job tuning. |
| jobs.upgrade.cronDrainTimeoutSeconds | int | `300` | Max seconds to wait for an active cron or dedicated preview Job pod to finish during lifecycle orchestration. The lifecycle Job's own activeDeadlineSeconds can cap runtime before this drain timeout. |
| jobs.upgrade.rbac.create | bool | `true` | Render the chart-owned Role and RoleBinding used by the lifecycle Job's installed-system upgrade orchestrator. Disable to provide a complete custom Role and RoleBinding through extraManifests; bind them to the chart-owned *-upgrade ServiceAccount. |
| logging | object | `{"adminAudit":{"enabled":false}}` | Logging configuration. |
| logging.adminAudit | object | `{"enabled":false}` | Admin audit logging. When enabled, the chart ensures the admin_audit app is enabled and sends its INFO-level events to the container error log without lowering the global WARN threshold. Turning this off removes the logging config but does not disable an already-enabled app; list admin_audit under apps.disable when that is desired. |
| logging.adminAudit.enabled | bool | `false` | Enable and configure the admin_audit app. |
| mail | object | `{"domain":"","enabled":false,"fromAddress":"no-reply","host":"","port":587,"secretKeys":{"name":{"key":"smtp_name","secretName":""},"password":{"key":"smtp_password","secretName":""}},"secure":"","smtpmode":"smtp","streamOptions":{},"timeout":null,"tls":{"verifyPeer":true}}` | Outbound email (SMTP). Disabled by default. All mail config renders into a single mail.config.php via the nc-secrets path. Under config_is_read_only the admin "Email server" UI is greyed out (expected); the "Send test email" button still works after the admin user has a personal email address configured. |
| mail.domain | string | `""` | Mail domain. Required when enabled (the hostname fallback is unreliable behind a reverse proxy and risks an unusable local-only From domain). |
| mail.enabled | bool | `false` | Enable outbound SMTP. When false, mail.config.php is an empty no-op. |
| mail.fromAddress | string | `"no-reply"` | From-address LOCAL PART only; NC composes "<fromAddress>@<domain>". Must NOT contain '@' (validated) — a full email yields a broken From header. |
| mail.host | string | `""` | SMTP relay host. Required when enabled. |
| mail.port | int | `587` | 587 = STARTTLS (secure: ""), 465 = implicit TLS (secure: "ssl"), 25 = plain. |
| mail.secretKeys | object | `{"name":{"key":"smtp_name","secretName":""},"password":{"key":"smtp_password","secretName":""}}` | SMTP AUTH credentials. Secret-only (no plaintext path). Presence-driven: configure BOTH and AUTH turns on; configure NEITHER for an unauthenticated relay. Configuring exactly one is a validation error — SMTP AUTH needs a username (a missing one becomes '' and the relay rejects with 535). |
| mail.secure | string | `""` | Transport security: "" (STARTTLS-auto / none) or "ssl" (implicit TLS). Nextcloud has NO 'tls' value (Symfony Mailer only branches on 'ssl'); validated. |
| mail.smtpmode | string | `"smtp"` | Always 'smtp' (the image ships no local MTA). Validated to 'smtp'. |
| mail.streamOptions | object | `{}` | Raw mail_smtpstreamoptions passthrough (escape hatch). When non-empty it WINS over tls.verifyPeer. Use for advanced TLS needs such as a custom ssl.peer_name or ssl.cafile, e.g.   { ssl: { peer_name: relay.internal } }. |
| mail.timeout | string | `nil` | Optional connection timeout (seconds). Omitted when null (NC default 10). Bump to ~30 for relays with greylisting / slow TLS handshakes. |
| mail.tls | object | `{"verifyPeer":true}` | TLS peer verification for the relay connection. |
| mail.tls.verifyPeer | bool | `true` | Set false for a relay with a self-signed / internal-CA cert. SECURITY: this voids transport authentication (MITM exposure) — trusted-network relays only. Applies on STARTTLS and implicit TLS alike. |
| maintenanceWindowStart | int | `1` | Hour (UTC, 0-23) at which Nextcloud's daily maintenance window opens. Time-insensitive background jobs (activity cleanup, update checks, suspicious-login training) are deferred to the 4-hour window [start, start+4) instead of running during peak usage; time-sensitive jobs still run every cron tick. Surfaces as `maintenance_window_start` in config.php. NOTE: UTC, not server-local time — shift it for US-centric instances (e.g. 9-11 lands the window in US overnight hours). Only takes effect under system cron (this chart's cron mode); ignored by AJAX/webcron. |
| metrics | object | `{"affinity":null,"enabled":false,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"grafanaDashboard":{"enabled":false,"labels":{"grafana_dashboard":"1"},"namespace":""},"image":{"digest":"","pullPolicy":"IfNotPresent","repository":"ghcr.io/xperimental/nextcloud-exporter","tag":"0.9.1"},"infoApps":false,"infoUpdate":false,"nextcloudUrl":"","nodeSelector":null,"podAnnotations":{},"podDisruptionBudget":{},"podLabels":{},"probes":{},"prometheusRule":{"additionalRules":[],"builtinAlerts":{"nextcloudScrapeErrors":{"enabled":true,"for":"5m","severity":"critical","threshold":0.5},"nextcloudUpdateWarning":{"enabled":true,"for":"24h","severity":"warning"}},"enabled":false,"labels":{}},"replicas":1,"resources":{"limits":{"ephemeral-storage":"256Mi","memory":"64Mi"},"requests":{"cpu":"10m","ephemeral-storage":"64Mi","memory":"32Mi"}},"runAsUser":65534,"serviceMonitor":{"enabled":false,"interval":"90s","labels":{},"metricRelabelings":[],"namespace":"","relabelings":[],"scrapeTimeout":""},"strategy":{"rollingUpdate":{"maxSurge":1,"maxUnavailable":0},"type":"RollingUpdate"},"tolerations":null,"topologySpread":[]}` | Nextcloud Exporter metrics (https://github.com/xperimental/nextcloud-exporter). Deploys a single-replica Deployment that scrapes Nextcloud's serverinfo OCS API and exposes Prometheus metrics. Cluster-wide data — one replica is correct. |
| metrics.grafanaDashboard | object | `{"enabled":false,"labels":{"grafana_dashboard":"1"},"namespace":""}` | Grafana dashboard ConfigMap for sidecar auto-discovery. |
| metrics.grafanaDashboard.labels | object | `{"grafana_dashboard":"1"}` | Labels applied to the ConfigMap. kube-prometheus-stack sidecar matches on `grafana_dashboard: "1"` by default. Override for VictoriaMetrics or to add `grafana_folder`. |
| metrics.grafanaDashboard.namespace | string | `""` | Override namespace for cross-namespace sidecar discovery. |
| metrics.image.digest | string | `""` | Image digest (sha256:...). When set, wins over `tag`. |
| metrics.infoApps | bool | `false` | Enable app-count metrics. Triggers outbound HTTPS to apps.nextcloud.com on each scrape. |
| metrics.infoUpdate | bool | `false` | Enable server-update-available metric. Triggers outbound HTTPS check. Irrelevant for container-pinned deployments. |
| metrics.nextcloudUrl | string | `""` | Override the Nextcloud URL the exporter queries. Default: auto-derived from the web Service's internal DNS name (http://<release>-nextcloud-web:80). |
| metrics.prometheusRule | object | `{"additionalRules":[],"builtinAlerts":{"nextcloudScrapeErrors":{"enabled":true,"for":"5m","severity":"critical","threshold":0.5},"nextcloudUpdateWarning":{"enabled":true,"for":"24h","severity":"warning"}},"enabled":false,"labels":{}}` | PrometheusRule for alerting. |
| metrics.prometheusRule.additionalRules | list | `[]` | Additional rules appended verbatim. Each item is a complete rule spec. |
| metrics.prometheusRule.builtinAlerts.nextcloudScrapeErrors.threshold | float | `0.5` | Rate threshold (0.0–1.0) of failed scrapes to trigger alert. |
| metrics.prometheusRule.labels | object | `{}` | Additional labels for the PrometheusRule resource. |
| metrics.runAsUser | int | `65534` | UID/GID for the exporter container. Upstream image runs as nobody (65534). |
| metrics.serviceMonitor | object | `{"enabled":false,"interval":"90s","labels":{},"metricRelabelings":[],"namespace":"","relabelings":[],"scrapeTimeout":""}` | ServiceMonitor for Prometheus Operator scrape configuration. |
| metrics.serviceMonitor.interval | string | `"90s"` | Scrape interval. 90s is recommended to reduce Nextcloud API load. |
| metrics.serviceMonitor.labels | object | `{}` | Additional labels (e.g. for Prometheus Operator's serviceMonitorSelector). |
| metrics.serviceMonitor.metricRelabelings | list | `[]` | Metric relabelings applied after scraping. |
| metrics.serviceMonitor.namespace | string | `""` | Override namespace for the ServiceMonitor resource. |
| metrics.serviceMonitor.relabelings | list | `[]` | Relabelings applied before scraping. |
| metrics.serviceMonitor.scrapeTimeout | string | `""` | Scrape timeout. Serverinfo API calls can be slow on large instances. |
| metrics.topologySpread | list | `[]` | Singleton exporter — topology spread and PDB are present for workload shape consistency but intentionally empty. Multiple replicas would produce duplicate scrapes of the cluster-wide serverinfo API. |
| nameOverride | string | `""` | Override the chart name used in labels/selectors. |
| nextcloudConfig | object | `{"extra":{}}` | Additional non-secret Nextcloud system configuration. Values are rendered into a visible ConfigMap; never place credentials, tokens, or other secrets here. Chart-managed config paths are rejected to keep one owner per setting. |
| nextcloudConfig.extra | object | `{}` | Extra JSON-compatible values merged into `$CONFIG` after chart-owned config snippets. Supports booleans, strings, numbers, lists, and nested maps. Raw PHP is not accepted. Maximum serialized JSON size: 65536 bytes. |
| notifyPush | object | `{"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"monitoring":{"serviceMonitor":{"enabled":false,"interval":"30s","labels":{}}},"podAnnotations":{},"podDisruptionBudget":{"maxUnavailable":1},"podLabels":{},"probes":{},"replicas":2,"resources":{"limits":{"ephemeral-storage":"256Mi","memory":"256Mi"},"requests":{"cpu":"50m","ephemeral-storage":"64Mi","memory":"64Mi"}},"routing":{"host":"","mode":"hostname"},"strategy":{"rollingUpdate":{"maxSurge":1,"maxUnavailable":0},"type":"RollingUpdate"},"topologySpread":[{"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway"}]}` | notify_push WebSocket daemon. WebSocket fan-out via Redis pub/sub backplane. When replicas is greater than 0, the apps Job auto-enables the Nextcloud notify_push app and configures its base_endpoint from routing below. |
| notifyPush.routing | object | `{"host":"","mode":"hostname"}` | How notify_push is exposed across whichever routing flavor is enabled.   hostname (default): served on its own host (routing.host), plain "/" match,            no rewrite — behaves identically across all flavors.            base_endpoint = https://<host>.   subpath: served at <publicHost>/push; each flavor strips the /push prefix.            base_endpoint = https://<publicHost>/push. With mode: hostname but no host set yet, the chart falls back to subpath so a zero-config render stays valid; a host becomes REQUIRED once a routing flavor is enabled (see _validate.tpl). |
| objectStore | object | `{"secretKeys":{"bucket":{"key":"bucket","secretName":""},"endpoint":{"key":"endpoint","secretName":""},"key":{"key":"key","secretName":""},"region":{"key":"region","secretName":""},"secret":{"key":"secret","secretName":""}},"sseC":{"enabled":false,"secretKeys":{"key":{"key":"sse_c_key","secretName":""}}},"usePathStyle":true}` | External S3-compatible object storage. |
| objectStore.secretKeys | object | `{"bucket":{"key":"bucket","secretName":""},"endpoint":{"key":"endpoint","secretName":""},"key":{"key":"key","secretName":""},"region":{"key":"region","secretName":""},"secret":{"key":"secret","secretName":""}}` | Per-value Secret references. Each value is { secretName, key }. |
| objectStore.sseC | object | `{"enabled":false,"secretKeys":{"key":{"key":"sse_c_key","secretName":""}}}` | Server-side encryption with a customer-supplied key (SSE-C). The key is a single, static, instance-wide value with NO rotation path: once objects are written encrypted, losing or changing the key permanently destroys all S3 data. Back the key up out-of-band and enable only on a fresh/empty bucket — Nextcloud sends the SSE-C key header on every read, so any objects already stored without SSE-C become inaccessible to Nextcloud once it is on. |
| objectStore.sseC.secretKeys | object | `{"key":{"key":"sse_c_key","secretName":""}}` | Secret with key `sse_c_key`: a raw 32-byte key, base64-encoded (`openssl rand -base64 32`). Nextcloud base64-decodes it for AES256. |
| objectStore.usePathStyle | bool | `true` | Required for MinIO and Ceph RGW. |
| php | object | `{"apcu":{"enableCli":true,"enabled":true,"shmSize":"256M"},"customIni":{},"maxExecutionTime":3600,"maxFileUploads":100,"maxInputTime":3600,"maxInputVars":10000,"memoryLimit":"512M","opcache":{"enabled":true,"internedStringsBuffer":64,"jit":{"bufferSize":0,"enabled":false},"maxAcceleratedFiles":40000,"memoryConsumption":512,"saveComments":true,"validateTimestamps":false},"outputBuffering":"0","postMaxSize":"17G","realpathCacheSize":"32M","realpathCacheTtl":600,"tmpSizeLimit":"20Gi","uploadLimit":"16G"}` | PHP runtime tuning applied to every chart-managed PHP workload. Defaults are intentionally roomy for serious deployments: large OPcache budget, APCu local-cache tuning, long upload timeouts, and explicit temporary-storage sizing. Custom snippets are ConfigMap data; do not put secrets here. |
| php.apcu.enableCli | bool | `true` | Enable APCu for CLI jobs so occ/cron can use the same local cache backend as web PHP. |
| php.apcu.enabled | bool | `true` | Render APCu tuning. APCu backs memcache.local; Redis remains the distributed cache, file-locking backend, and PHP session backend. |
| php.apcu.shmSize | string | `"256M"` | APCu shared-memory size. Nextcloud says 32M is usually too low and 128M is a starting point; this chart defaults higher for enterprise use. |
| php.customIni | object | `{}` | Extra PHP .ini files mounted into /usr/local/etc/php/conf.d for every chart-managed PHP workload. Keys are filenames such as zzz-local.ini. |
| php.maxExecutionTime | int | `3600` | Long-running WebDAV/chunked upload timeout in seconds. |
| php.maxFileUploads | int | `100` | Maximum files accepted in one multipart request. |
| php.maxInputTime | int | `3600` | Request body parsing timeout in seconds. |
| php.maxInputVars | int | `10000` | Form/input variable budget for complex apps and admin forms. |
| php.memoryLimit | string | `"512M"` | PHP memory_limit. Nextcloud documents 512M as the minimum practical value; increase only together with FPM worker/pod memory sizing. |
| php.opcache.enabled | bool | `true` | Render OPcache tuning. |
| php.opcache.internedStringsBuffer | int | `64` | Interned string buffer in MB. |
| php.opcache.jit.bufferSize | int | `0` | JIT buffer size. Ignored by PHP unless JIT is enabled. |
| php.opcache.jit.enabled | bool | `false` | Keep JIT off by default for predictable multi-arch Kubernetes behavior. |
| php.opcache.maxAcceleratedFiles | int | `40000` | Max PHP files held in OPcache. NC32 plus apps can exceed 20k files. |
| php.opcache.memoryConsumption | int | `512` | OPcache bytecode memory in MB. |
| php.opcache.saveComments | bool | `true` | Nextcloud requires opcode comments to be preserved. |
| php.opcache.validateTimestamps | bool | `false` | Immutable-runtime optimization. Requires pod rollout/FPM restart after code, app, or config changes. |
| php.outputBuffering | string | `"0"` | Must be disabled for large uploads to avoid memory-related failures. |
| php.postMaxSize | string | `"17G"` | Rendered to post_max_size. Keep larger than uploadLimit so multipart request overhead does not reduce the effective maximum upload size. |
| php.realpathCacheSize | string | `"32M"` | PHP realpath cache size. |
| php.realpathCacheTtl | int | `600` | PHP realpath cache TTL in seconds. |
| php.tmpSizeLimit | string | `"20Gi"` | Size limit for the /tmp emptyDir mounted into chart-managed PHP workloads. The default supports one max-size classic upload per pod plus overhead. Increase this together with web ephemeral-storage resources when you want more concurrent non-chunked max-size uploads per web pod. |
| php.uploadLimit | string | `"16G"` | Rendered to upload_max_filesize. |
| preview | object | `{"activeDeadlineSeconds":600,"affinity":null,"backoffLimit":0,"concurrencyPolicy":"Forbid","containerSecurityContext":null,"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"failedJobsHistoryLimit":3,"nodeSelector":null,"podAnnotations":{},"podLabels":{},"podSecurityContext":null,"priorityClassName":null,"resources":{"limits":{"ephemeral-storage":"20Gi","memory":"2Gi"},"requests":{"cpu":"250m","ephemeral-storage":"2Gi","memory":"512Mi"}},"runtimeClassName":null,"schedule":"*/10 * * * *","successfulJobsHistoryLimit":3,"tolerations":null,"topologySpread":[]}` | Dedicated preview pre-generation CronJob. Used only when previews.generator.mode=dedicatedCronJob. |
| preview.backoffLimit | int | `0` | Number of retries for one preview pre-generation Job before Kubernetes marks it failed. Defaults to zero so a stuck batch does not immediately start duplicate expensive image work. |
| preview.concurrencyPolicy | string | `"Forbid"` | Forbid overlapping pre-generation runs; previewgenerator processes one shared queue and overlapping jobs waste work. |
| preview.schedule | string | `"*/10 * * * *"` | Cron schedule for the dedicated previewgenerator runner. |
| previews | object | `{"enabled":true,"generator":{"jobMaxExecutionTime":300,"jobMaxPreviews":0,"mode":"backgroundJob","sizes":{"coverWidthHeight":null,"fillWidthHeight":null,"height":null,"square":null,"width":null}},"providers":{"custom":[],"mode":"nextcloudDefault"}}` | Nextcloud preview policy and previewgenerator queue ownership. |
| previews.enabled | bool | `true` | Render Nextcloud's enable_previews config key. |
| previews.generator.jobMaxExecutionTime | int | `300` | previewgenerator job_max_execution_time app config. |
| previews.generator.jobMaxPreviews | int | `0` | previewgenerator job_max_previews app config; 0 means app default/unlimited. |
| previews.generator.mode | string | `"backgroundJob"` | Queue owner for previewgenerator. backgroundJob: cron.php runs previewgenerator's app background job. dedicatedCronJob: render a separate CronJob running preview:pre-generate. disabled: do not auto-enable/configure previewgenerator. |
| previews.generator.sizes | object | `{"coverWidthHeight":null,"fillWidthHeight":null,"height":null,"square":null,"width":null}` | previewgenerator size app configs. null leaves the app config unset and uses built-in defaults; [] renders an empty string and skips that preview type; non-empty arrays render as space-separated values. Sizes must be powers of 4 and at least 64; validation rejects invalid sizes. |
| previews.providers.custom | list | `[]` | Provider class list used only when mode=custom. |
| previews.providers.mode | string | `"nextcloudDefault"` | Preview provider policy. nextcloudDefault: leave enabledPreviewProviders unset and use NC defaults. imaginaryOnly: use only OC\Preview\Imaginary and OC\Preview\ImaginaryPDF. custom: render previews.providers.custom exactly. |
| publicHost | string | `""` | Public hostname users reach Nextcloud on. Required. |
| redis | object | `{"secretKeys":{"host":{"key":"host","secretName":""},"password":{"key":"password","secretName":""},"port":{"key":"port","secretName":""}},"tls":{"enabled":false}}` | External Redis Sentinel via TCP VIP proxy. |
| redis.secretKeys | object | `{"host":{"key":"host","secretName":""},"password":{"key":"password","secretName":""},"port":{"key":"port","secretName":""}}` | Per-value Secret references. Each value is { secretName, key }. |
| redis.tls | object | `{"enabled":false}` | Redis TLS settings for Nextcloud Redis clients. |
| routing | object | `{"gateway":{"annotations":{},"enabled":false,"labels":{},"name":"","namespace":"","sectionName":""},"ingress":{"annotations":{},"className":"","enabled":false,"labels":{},"pathType":"Prefix","tls":{"enabled":false,"hosts":[],"secretName":""}},"ingressRoute":{"annotations":{},"apiVersion":"traefik.io/v1alpha1","enabled":false,"entryPoints":["websecure"],"labels":{},"middlewares":[],"tls":{"enabled":true,"secretName":""}}}` | HTTP routing. AT MOST ONE flavor may be enabled (enforced in _validate.tpl); enabling none is valid (e.g. traffic reaches the Services via a Cloudflare Tunnel). All flavors route the same `publicHost` to the same Services and differ only in resource kind, how TLS is referenced, and how the notify_push subpath rewrite is expressed. `publicHost` lives at the top level (it also feeds overwrite.cli.url / trusted_domains), not here. |
| routing.gateway | object | `{"annotations":{},"enabled":false,"labels":{},"name":"","namespace":"","sectionName":""}` | Gateway API (gateway.networking.k8s.io/v1 HTTPRoute), referencing a pre-existing Gateway. The Gateway listener owns the TLS cert (operator / overlay concern), so there is no tls block here. |
| routing.gateway.name | string | `""` | Name of the pre-existing Gateway. Required when enabled. |
| routing.gateway.namespace | string | `""` | Namespace of the pre-existing Gateway. Required when enabled. |
| routing.gateway.sectionName | string | `""` | Optional listener sectionName to attach to. |
| routing.ingress | object | `{"annotations":{},"className":"","enabled":false,"labels":{},"pathType":"Prefix","tls":{"enabled":false,"hosts":[],"secretName":""}}` | Classic Ingress (networking.k8s.io/v1). Controller-agnostic. NOTE: subpath notify_push (notifyPush.routing.mode: subpath) is effectively nginx-only on this flavor — the chart ships NO controller-specific rewrite annotation, so you must supply nginx.ingress.kubernetes.io/rewrite-target (and a capture-group path) via .annotations. hostname mode is the portable default and needs none of this. |
| routing.ingress.annotations | object | `{}` | Extra annotations on both the web and notify_push Ingress objects. No controller-specific defaults are shipped (an nginx annotation is silent noise on Traefik/Cilium). |
| routing.ingress.className | string | `""` | spec.ingressClassName. Empty omits the field (cluster default applies). |
| routing.ingress.pathType | string | `"Prefix"` | pathType for generated rules. Never ImplementationSpecific (it is an exact match on Cilium/Istio, which breaks the root route). |
| routing.ingress.tls.hosts | list | `[]` | Hosts for the tls entry. Empty defaults to each object's own host (publicHost for web, notifyPushHost for notify_push). Set explicitly for a wildcard/SAN cert covering both. |
| routing.ingress.tls.secretName | string | `""` | Name of an EXISTING kubernetes.io/tls Secret. Required when enabled. The chart references it; it never provisions certificates. |
| routing.ingressRoute | object | `{"annotations":{},"apiVersion":"traefik.io/v1alpha1","enabled":false,"entryPoints":["websecure"],"labels":{},"middlewares":[],"tls":{"enabled":true,"secretName":""}}` | Traefik IngressRoute + Middleware. These are CRDs the chart does not own (like metrics.serviceMonitor's ServiceMonitor) — `helm install` fails if Traefik's CRDs are absent. Deliberately thin; use extraManifests for anything beyond web + notify_push routing. |
| routing.ingressRoute.apiVersion | string | `"traefik.io/v1alpha1"` | apiVersion for IngressRoute AND Middleware. Overridable because Traefik v2→v3 moved the group traefik.containo.us → traefik.io. Default targets Traefik v3. |
| routing.ingressRoute.entryPoints | list | `["websecure"]` | Traefik static-config entryPoint names the routes bind to. |
| routing.ingressRoute.middlewares | list | `[]` | Existing Traefik Middleware references attached, in order, to the primary Nextcloud web route. Each entry requires `name`; `namespace` is optional and requires Traefik cross-namespace references to be enabled. The chart references these resources but does not create them. The notify_push route remains separate and only receives its chart-managed StripPrefix middleware when subpath routing is enabled. |
| routing.ingressRoute.tls.secretName | string | `""` | Existing Secret name. Empty = Traefik's own default cert/resolver (still no cert logic in the chart). |
| serverinfo | object | `{"tokenSecret":{"key":"token","secretName":""}}` | Serverinfo API token for monitoring. Configures Nextcloud's serverinfo app with the given NC-Token via lifecycle/post-upgrade Jobs. Decoupled from metrics.enabled — users with external monitoring can set this without enabling the in-chart exporter. |
| serverinfo.tokenSecret | object | `{"key":"token","secretName":""}` | Per-value Secret reference for the serverinfo NC-Token (consumed as env by the metrics exporter and lifecycle/post-upgrade Jobs). { secretName, key }. |
| serviceAccount | object | `{"automountServiceAccountToken":false,"create":true,"name":""}` | ServiceAccount. |
| trustedDomains | list | `[]` | Additional trusted_domains beyond publicHost. |
| trustedProxies | list | `[]` | Trusted reverse proxy CIDRs/addresses. Public default is empty. When the chart renders Ingress, Gateway API, or IngressRoute resources, set this to the proxies that are allowed to provide X-Forwarded-* headers. Surfaces as `trusted_proxies` in config.php. |
| userOidc | object | `{"disableLocalLogin":false,"enrichLoginIdTokenWithUserinfo":false,"providers":[]}` | OIDC SSO via the user_oidc app. |
| userOidc.disableLocalLogin | bool | `false` | When true, sets allow_multiple_user_backends=0 (OIDC sole login backend). Leave false until at least one admin can log in via OIDC. |
| userOidc.enrichLoginIdTokenWithUserinfo | bool | `false` | Enrich login ID-token claims with the OIDC userinfo response. This can supply mapped claims that the identity provider omits from its ID token. |
| userOidc.providers | list | `[]` | Provider list. Identifier must match [a-zA-Z0-9_-]+; the chart interpolates it into an env-var name (OIDC_<UPPER_ID>_SECRET). |
| web | object | `{"affinity":{},"extraContainers":[],"extraEnv":[],"extraInitContainers":[],"extraVolumeMounts":[],"extraVolumes":[],"fpm":{"customConfigs":{},"listenBacklog":1024,"maxChildren":12,"maxRequests":1000,"maxSpareServers":8,"minSpareServers":4,"pm":"dynamic","requestTerminateTimeout":"3700s","startServers":6},"nginx":{"headers":{"enabled":true,"referrerPolicy":"no-referrer","xContentTypeOptions":"nosniff","xFrameOptions":"SAMEORIGIN","xPermittedCrossDomainPolicies":"none","xRobotsTag":"noindex, nofollow"},"image":{"digest":"","pullPolicy":"IfNotPresent","repository":"nginxinc/nginx-unprivileged","tag":"1.31.2-alpine"},"probes":{},"resources":{"limits":{"ephemeral-storage":"512Mi","memory":"512Mi"},"requests":{"cpu":"100m","ephemeral-storage":"128Mi","memory":"64Mi"}}},"nodeSelector":{},"podAnnotations":{},"podDisruptionBudget":{"maxUnavailable":1},"podLabels":{},"probes":{},"replicas":3,"resources":{"limits":{"ephemeral-storage":"24Gi","memory":"10Gi"},"requests":{"cpu":"500m","ephemeral-storage":"20Gi","memory":"4Gi"}},"strategy":{"rollingUpdate":{"maxSurge":"25%","maxUnavailable":"25%"},"type":"RollingUpdate"},"tolerations":null,"topologySpread":[{"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway"}]}` | Web tier (php-fpm + nginx). The chart's primary user-facing workload. |
| web.fpm | object | `{"customConfigs":{},"listenBacklog":1024,"maxChildren":12,"maxRequests":1000,"maxSpareServers":8,"minSpareServers":4,"pm":"dynamic","requestTerminateTimeout":"3700s","startServers":6}` | PHP-FPM pool tuning for the web php-fpm container only. Defaults are sized for the default 10Gi PHP container memory limit: roomy shared caches, bounded worker concurrency, and predictable memory headroom. |
| web.fpm.customConfigs | object | `{}` | Extra PHP-FPM config files mounted into /usr/local/etc/php-fpm.d for the web php-fpm container. Keys are filenames such as zzz-local.conf. |
| web.nginx | object | `{"headers":{"enabled":true,"referrerPolicy":"no-referrer","xContentTypeOptions":"nosniff","xFrameOptions":"SAMEORIGIN","xPermittedCrossDomainPolicies":"none","xRobotsTag":"noindex, nofollow"},"image":{"digest":"","pullPolicy":"IfNotPresent","repository":"nginxinc/nginx-unprivileged","tag":"1.31.2-alpine"},"probes":{},"resources":{"limits":{"ephemeral-storage":"512Mi","memory":"512Mi"},"requests":{"cpu":"100m","ephemeral-storage":"128Mi","memory":"64Mi"}}}` | Nginx reverse-proxy sidecar configuration. |
| web.nginx.headers | object | `{"enabled":true,"referrerPolicy":"no-referrer","xContentTypeOptions":"nosniff","xFrameOptions":"SAMEORIGIN","xPermittedCrossDomainPolicies":"none","xRobotsTag":"noindex, nofollow"}` | Response security headers emitted on the :8080 server block as `add_header ... always`. Secure-by-default: the five baseline headers below are ON with hardened values. Set any value to "" to omit that single header; set `enabled: false` to drop the whole block. HSTS is deliberately absent: TLS terminates upstream at Traefik and this nginx also serves plain HTTP in-cluster (Collabora, notify_push), so emitting HSTS here would be wrong on the HTTP path — set it on the edge proxy instead. |
| web.nginx.headers.enabled | bool | `true` | Emit the baseline response security headers on the nginx :8080 server block. Set false to drop the whole block. |
| web.nginx.headers.referrerPolicy | string | `"no-referrer"` | `Referrer-Policy` header value. Set "" to omit. |
| web.nginx.headers.xContentTypeOptions | string | `"nosniff"` | `X-Content-Type-Options` header value. Set "" to omit. |
| web.nginx.headers.xFrameOptions | string | `"SAMEORIGIN"` | `X-Frame-Options` header value. Set "" to omit. |
| web.nginx.headers.xPermittedCrossDomainPolicies | string | `"none"` | `X-Permitted-Cross-Domain-Policies` header value. Set "" to omit. |
| web.nginx.headers.xRobotsTag | string | `"noindex, nofollow"` | `X-Robots-Tag` header value. Set "" to omit. |
| web.nginx.image.digest | string | `""` | Image digest (sha256:...). When set, wins over `tag`. Mutually exclusive with `tag`. _validate.tpl enforces this. |
| web.nginx.image.tag | string | `"1.31.2-alpine"` | Image tag. Mutually exclusive with `digest`. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
