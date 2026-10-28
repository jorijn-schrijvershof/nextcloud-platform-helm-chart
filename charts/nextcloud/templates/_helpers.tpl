{{/*
Chart name.
*/}}
{{- define "nextcloud.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Fully qualified app name.
*/}}
{{- define "nextcloud.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Common labels.
*/}}
{{- define "nextcloud.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/name: {{ include "nextcloud.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: nextcloud
{{- end -}}

{{/*
Selector labels, with per-component override.
Usage: {{ include "nextcloud.selectorLabels" (dict "Root" $ "Component" "web") }}
*/}}
{{- define "nextcloud.selectorLabels" -}}
app.kubernetes.io/name: {{ include "nextcloud.name" .Root }}
app.kubernetes.io/instance: {{ .Root.Release.Name }}
app.kubernetes.io/component: {{ .Component }}
{{- end -}}

{{/*
Component fullname: "<release>-nextcloud-<component>".
Usage: {{ include "nextcloud.componentName" (dict "Root" $ "Component" "web") }}
*/}}
{{- define "nextcloud.componentName" -}}
{{- printf "%s-%s" (include "nextcloud.fullname" .Root) .Component | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Lifecycle Job name. Argo mode uses a fixed name so hook-delete-policy can
replace an old lifecycle Job; Helm mode keeps revision-suffixed names so failed
hook pods remain inspectable without colliding with the next release revision.
*/}}
{{- define "nextcloud.lifecycleJobName" -}}
{{- if .Values.gitops.argocd.enabled -}}
{{- $suffix := "-lifecycle" -}}
{{- $base := include "nextcloud.fullname" . | trunc (int (sub 63 (len $suffix))) | trimSuffix "-" -}}
{{- printf "%s%s" $base $suffix -}}
{{- else -}}
{{- $suffix := printf "-lifecycle-%v" .Release.Revision -}}
{{- $base := include "nextcloud.fullname" . | trunc (int (sub 63 (len $suffix))) | trimSuffix "-" -}}
{{- printf "%s%s" $base $suffix -}}
{{- end -}}
{{- end -}}

{{/*
Lifecycle Job hook annotations.
*/}}
{{- define "nextcloud.lifecycleHookAnnotations" -}}
{{- if .Values.gitops.argocd.enabled -}}
argocd.argoproj.io/hook: Sync
argocd.argoproj.io/sync-wave: "-10"
argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
{{- else -}}
helm.sh/hook: post-install,pre-upgrade
helm.sh/hook-weight: "-10"
helm.sh/hook-delete-policy: before-hook-creation
{{- end -}}
{{- end -}}

{{- define "nextcloud.previews.generatorMode" -}}
{{- default "backgroundJob" .Values.previews.generator.mode -}}
{{- end -}}

{{- define "nextcloud.previews.dedicatedCronJobEnabled" -}}
{{- if eq (include "nextcloud.previews.generatorMode" .) "dedicatedCronJob" -}}true{{- end -}}
{{- end -}}

{{- define "nextcloud.previews.imaginaryUrl" -}}
{{- printf "http://%s:9000" (include "nextcloud.componentName" (dict "Root" . "Component" "imaginary")) -}}
{{- end -}}

{{/*
phpString — render a single-quoted PHP string literal for data values.
PHP single-quoted strings only treat \\ and \' specially, so escape both.
*/}}
{{- define "nextcloud.phpString" -}}
'{{ . | toString | replace "\\" "\\\\" | replace "'" "\\'" }}'
{{- end -}}

{{/*
extraConfigJson — compose the final JSON object for zz-extra.config.php.
Nextcloud unsets $CONFIG before including each config file and merges files at
the top level afterwards. When extra supplies one of the two maps with a
chart-owned nested subpath, carry that subpath into this last-loaded file so
the public values can coexist without relying on an in-file PHP merge.
*/}}
{{- define "nextcloud.extraConfigJson" -}}
{{- $extra := mustDeepCopy .Values.nextcloudConfig.extra -}}
{{- if and .Values.userOidc.enrichLoginIdTokenWithUserinfo (hasKey $extra "user_oidc") -}}
{{- $userOidc := get $extra "user_oidc" -}}
{{- $_ := set $userOidc "enrich_login_id_token_with_userinfo" true -}}
{{- end -}}
{{- if and .Values.logging.adminAudit.enabled (hasKey $extra "log.condition") -}}
{{- $logCondition := get $extra "log.condition" -}}
{{- $_ := set $logCondition "apps" (list "admin_audit") -}}
{{- end -}}
{{- mustToJson $extra -}}
{{- end -}}

{{/*
extraConfigPhp — render the complete, inert-data-only PHP snippet for
nextcloudConfig.extra. JSON objects become PHP maps and JSON arrays remain
lists exactly as supplied.
*/}}
{{- define "nextcloud.extraConfigPhp" -}}
<?php
// Non-secret, JSON-compatible values only. Base64 keeps all YAML-derived
// data out of PHP syntax, so this escape hatch cannot inject raw PHP.
$ncExtraJson = base64_decode('{{ include "nextcloud.extraConfigJson" . | b64enc }}', true);
if ($ncExtraJson === false) {
  throw new \UnexpectedValueException('Invalid base64 in chart-owned Nextcloud extra config');
}
$ncExtraConfig = json_decode($ncExtraJson, false, 512, JSON_THROW_ON_ERROR);
if (!($ncExtraConfig instanceof \stdClass)) {
  throw new \UnexpectedValueException('Chart-owned Nextcloud extra config must decode to an object');
}

$ncNormalizeConfigValue = static function (mixed $value) use (&$ncNormalizeConfigValue): mixed {
  if ($value instanceof \stdClass) {
    $normalized = [];
    foreach (get_object_vars($value) as $key => $nestedValue) {
      $normalized[$key] = $ncNormalizeConfigValue($nestedValue);
    }
    return $normalized;
  }
  if (is_array($value)) {
    return array_map($ncNormalizeConfigValue, $value);
  }
  return $value;
};

$CONFIG = $ncNormalizeConfigValue($ncExtraConfig);
{{- end -}}

{{/*
image — full image reference. Honours image.digest (sha256:...) when set
(image.tag is ignored), otherwise renders repo:tag. The mutual exclusion
is enforced in _validate.tpl; this helper assumes valid input.
*/}}
{{- define "nextcloud.image" -}}
{{- if .Values.image.digest -}}
{{- printf "%s@%s" .Values.image.repository .Values.image.digest -}}
{{- else -}}
{{- $tag := default .Chart.AppVersion .Values.image.tag -}}
{{- printf "%s:%s" .Values.image.repository $tag -}}
{{- end -}}
{{- end -}}

{{/*
nginxImage — full nginx sidecar image reference. Same digest-over-tag
precedence as the main image helper.
*/}}
{{- define "nextcloud.nginxImage" -}}
{{- if .Values.web.nginx.image.digest -}}
{{- printf "%s@%s" .Values.web.nginx.image.repository .Values.web.nginx.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.web.nginx.image.repository .Values.web.nginx.image.tag -}}
{{- end -}}
{{- end -}}

{{/*
Imaginary image reference.
*/}}
{{- define "nextcloud.imaginaryImage" -}}
{{- if .Values.imaginary.image.digest -}}
{{- printf "%s@%s" .Values.imaginary.image.repository .Values.imaginary.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.imaginary.image.repository .Values.imaginary.image.tag -}}
{{- end -}}
{{- end -}}

{{/*
Metrics exporter image reference. Same digest-over-tag precedence.
*/}}
{{- define "nextcloud.metricsImage" -}}
{{- if .Values.metrics.image.digest -}}
{{- printf "%s@%s" .Values.metrics.image.repository .Values.metrics.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.metrics.image.repository .Values.metrics.image.tag -}}
{{- end -}}
{{- end -}}

{{/*
ClamAV image reference. Honours digest (sha256:...) over tag.
*/}}
{{- define "nextcloud.clamavImage" -}}
{{- if .Values.clamav.image.digest -}}
{{- printf "%s@%s" .Values.clamav.image.repository .Values.clamav.image.digest -}}
{{- else -}}
{{- printf "%s:%s" .Values.clamav.image.repository .Values.clamav.image.tag -}}
{{- end -}}
{{- end -}}

{{/*
ServiceAccount name.
*/}}
{{- define "nextcloud.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "nextcloud.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/*
Init container that renders *.config.php from the config-tpl ConfigMap.
Secrets are read at PHP runtime via file_get_contents from the nc-secrets
projected volume; render.sh only substitutes $NC_VERSION into config.php.tpl.
Usage in a Pod spec:
  initContainers:
{{- include "nextcloud.renderConfigInitContainer" . | nindent 8 }}
*/}}
{{- define "nextcloud.renderConfigInitContainer" -}}
- name: render-config
  image: {{ include "nextcloud.image" . }}
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  command: ["sh", "/config-tpl/render.sh"]
  volumeMounts:
    - { name: config-tpl, mountPath: /config-tpl }
    - { name: config-rendered, mountPath: /config-rendered }
    - { name: php-conf-d-rendered, mountPath: /php-conf-d-rendered }
    - { name: scratch-data, mountPath: /scratch-data }
    {{- include "nextcloud.secretVolumeMount" . | nindent 4 }}
  securityContext:
    runAsUser: {{ .Values.global.podSecurityContext.runAsUser }}
    runAsGroup: {{ .Values.global.podSecurityContext.runAsUser }}
    allowPrivilegeEscalation: false
    capabilities: { drop: [ALL] }
{{- end -}}

{{/*
Container-level security context applied to every main application container.
Usage in a Pod container spec:
  containers:
    - name: ...
      securityContext:
{{- include "nextcloud.containerSecurityContext" . | nindent 8 }}
*/}}
{{- define "nextcloud.containerSecurityContext" -}}
{{- toYaml .Values.global.containerSecurityContext -}}
{{- end -}}

{{/*
Volume mounts for /var/www/html/config — combines static and rendered config.
Mounts the static config (one ConfigMap) and the rendered config (emptyDir).
Both get merged at /var/www/html/config/ by mounting them at subPaths.
*/}}
{{- define "nextcloud.configVolumeMounts" -}}
- name: config-static
  mountPath: /var/www/html/config/reverseproxy.config.php
  subPath: reverseproxy.config.php
  readOnly: true
- name: config-static
  mountPath: /var/www/html/config/apps.config.php
  subPath: apps.config.php
  readOnly: true
- name: config-static
  mountPath: /var/www/html/config/logging.config.php
  subPath: logging.config.php
  readOnly: true
- name: config-static
  mountPath: /var/www/html/config/backgroundjobs.config.php
  subPath: backgroundjobs.config.php
  readOnly: true
- name: config-static
  mountPath: /var/www/html/config/localization.config.php
  subPath: localization.config.php
  readOnly: true
{{- if .Values.nextcloudConfig.extra }}
- name: config-static
  mountPath: /var/www/html/config/zz-extra.config.php
  subPath: zz-extra.config.php
  readOnly: true
{{- end }}
- name: config-rendered
  mountPath: /var/www/html/config/config.php
  subPath: config.php
  readOnly: true
- name: config-rendered
  mountPath: /var/www/html/config/database.config.php
  subPath: database.config.php
  readOnly: true
- name: config-rendered
  mountPath: /var/www/html/config/cache.config.php
  subPath: cache.config.php
  readOnly: true
- name: config-rendered
  mountPath: /var/www/html/config/s3.config.php
  subPath: s3.config.php
  readOnly: true
- name: config-rendered
  mountPath: /var/www/html/config/instance.config.php
  subPath: instance.config.php
  readOnly: true
- name: config-rendered
  mountPath: /var/www/html/config/mail.config.php
  subPath: mail.config.php
  readOnly: true
{{- include "nextcloud.phpIniVolumeMounts" . | nindent 0 }}
{{- include "nextcloud.secretVolumeMount" . | nindent 0 }}
{{- end -}}

{{/*
phpIniVolumeMounts — PHP ini files mounted into the PHP scan directory for
every chart-managed PHP workload.
*/}}
{{- define "nextcloud.phpIniVolumeMounts" -}}
- name: php-ini
  mountPath: /usr/local/etc/php/conf.d/redis-session.ini
  subPath: redis-session.ini
  readOnly: true
- name: php-ini
  mountPath: /usr/local/etc/php/conf.d/zz-nextcloud-runtime.ini
  subPath: zz-nextcloud-runtime.ini
  readOnly: true
{{- if .Values.php.apcu.enabled }}
- name: php-ini
  mountPath: /usr/local/etc/php/conf.d/zz-nextcloud-apcu.ini
  subPath: zz-nextcloud-apcu.ini
  readOnly: true
{{- end }}
{{- if .Values.php.opcache.enabled }}
- name: php-ini
  mountPath: /usr/local/etc/php/conf.d/zz-nextcloud-opcache.ini
  subPath: zz-nextcloud-opcache.ini
  readOnly: true
{{- end }}
{{- range $name, $_ := .Values.php.customIni }}
- name: php-ini
  mountPath: /usr/local/etc/php/conf.d/{{ $name }}
  subPath: {{ $name }}
  readOnly: true
{{- end }}
- name: php-conf-d-rendered
  mountPath: /usr/local/etc/php/conf.d/zz-redis-session-path.ini
  subPath: zz-redis-session-path.ini
  readOnly: true
{{- end -}}

{{/*
fpmVolumeMounts — PHP-FPM pool config files for the web php-fpm container.
These do not apply to CLI-only PHP workloads.
*/}}
{{- define "nextcloud.fpmVolumeMounts" -}}
- name: php-ini
  mountPath: /usr/local/etc/php-fpm.d/www.conf
  subPath: www.conf
  readOnly: true
{{- range $name, $_ := .Values.web.fpm.customConfigs }}
- name: php-ini
  mountPath: /usr/local/etc/php-fpm.d/{{ $name }}
  subPath: {{ $name }}
  readOnly: true
{{- end }}
{{- end -}}

{{/*
Pod-level volumes for the config rendering and projection.
*/}}
{{- define "nextcloud.configVolumes" -}}
- name: config-tpl
  configMap:
    name: {{ include "nextcloud.fullname" . }}-rendered-config
    defaultMode: 0755
- name: config-rendered
  emptyDir:
    sizeLimit: 1Mi
- name: config-static
  configMap:
    name: {{ include "nextcloud.fullname" . }}-config
- name: php-ini
  configMap:
    name: {{ include "nextcloud.fullname" . }}-php-ini
- name: php-conf-d-rendered
  emptyDir:
    sizeLimit: 64Ki
- name: scratch-tmp
  emptyDir:
    sizeLimit: {{ .Values.php.tmpSizeLimit }}
- name: scratch-data
  emptyDir:
    sizeLimit: 1Gi
{{- include "nextcloud.secretVolume" . | nindent 0 }}
{{- end -}}

{{/*
systemCaBundlePath — system trust store path inside the Nextcloud image.
*/}}
{{- define "nextcloud.systemCaBundlePath" -}}/etc/ssl/certs/ca-certificates.crt{{- end -}}

{{/*
Volume mounts for the scratch dirs used by web/cron/preview/jobs.
*/}}
{{- define "nextcloud.scratchVolumeMounts" -}}
- name: scratch-tmp
  mountPath: /tmp
- name: scratch-data
  mountPath: /var/www/html/data
{{- end -}}

{{/*
mergeWorkload — returns the merged workload-spec dict (global defaults
deep-merged into the per-workload subtree). Per-workload keys win on
collision. Used by every workload template; the dict it returns is the
single source of truth for that workload's pod-spec values.

Usage: {{ $w := include "nextcloud.mergeWorkload" (dict "Root" . "Component" "web") | fromYaml }}

Why a string-then-fromYaml round-trip instead of returning a dict directly:
sprig's merge/deepCopy mutate their first argument in place, which would
contaminate .Values across multiple includes. The yaml round-trip clones
the structure on every call.
*/}}
{{- define "nextcloud.mergeWorkload" -}}
{{- $root := .Root -}}
{{- $component := .Component -}}
{{- /* Component arrives as kebab: web, notify-push, imaginary, preview,
       cron, install, upgrade, apps, post-upgrade. Convert to the chart's
       camelCase values keys (notifyPush, postUpgrade, etc.). Sprig's
       snakecase doesn't normalise hyphens, so we do that explicitly. */ -}}
{{- $workloadKey := $component | replace "-" "_" | camelcase | untitle -}}
{{- $workload := dict -}}
{{- $isJob := or (eq $workloadKey "lifecycle") (eq $workloadKey "install") (eq $workloadKey "upgrade") (eq $workloadKey "apps") (eq $workloadKey "postUpgrade") -}}
{{- /* Job workload keys live under jobs.*; apps must not resolve to the
       top-level Nextcloud app enable/disable block. */ -}}
{{- if and $isJob (hasKey $root.Values "jobs") -}}
{{- $jobs := index $root.Values "jobs" -}}
{{- if hasKey $jobs $workloadKey -}}
{{- $workload = index $jobs $workloadKey -}}
{{- end -}}
{{- else if hasKey $root.Values $workloadKey -}}
{{- $workload = index $root.Values $workloadKey -}}
{{- end -}}
{{- $workload = deepCopy $workload -}}
{{- /* Null values in values.yaml document the public shape while inheriting
       global defaults. Explicit empty strings/lists/maps remain overrides. */ -}}
{{- range $key := list "podSecurityContext" "containerSecurityContext" "priorityClassName" "runtimeClassName" "nodeSelector" "tolerations" "affinity" -}}
{{- if and (hasKey $workload $key) (kindIs "invalid" (index $workload $key)) -}}
{{- $_ := unset $workload $key -}}
{{- end -}}
{{- end -}}
{{- $global := default dict $root.Values.global -}}
{{- /* mustMergeOverwrite(dst, src): src keys overwrite dst. We want
       workload values to override global defaults, so workload is src. */ -}}
{{- $merged := $workload | mustMergeOverwrite (deepCopy $global) -}}
{{- $merged | toYaml -}}
{{- end -}}

{{/*
commonLabels — chart's base labels (from `labels`) plus
`global.commonLabels` from values. Use this on every top-level resource's
metadata.labels.

Usage: {{- include "nextcloud.commonLabels" . | nindent 4 }}
*/}}
{{- define "nextcloud.commonLabels" -}}
{{ include "nextcloud.labels" . }}
{{- with .Values.global }}
{{- with .commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
commonAnnotations — `global.commonAnnotations` only (the chart adds no
"base" annotations of its own).

Usage:
  metadata:
    {{- with include "nextcloud.commonAnnotations" . }}
    annotations:
      {{- . | nindent 6 }}
    {{- end }}
*/}}
{{- define "nextcloud.commonAnnotations" -}}
{{- with .Values.global }}
{{- with .commonAnnotations }}
{{ toYaml . }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
podSpec — emits the shared `spec.template.spec` chunk: serviceAccountName,
automountServiceAccountToken, imagePullSecrets, priorityClassName, runtimeClassName, securityContext,
nodeSelector, tolerations, affinity, topologySpreadConstraints.

Caller passes (Root, Component); the helper resolves the workload subtree
via mergeWorkload and emits everything except containers/initContainers
and volumes (the caller owns those).

The topologySpread block: when an entry's labelSelector is missing, the
helper injects one matching the component's selectorLabels. This keeps
values.yaml clean — defaults supply just maxSkew/topologyKey/
whenUnsatisfiable.

Usage in a Pod spec body:
  spec:
    {{- include "nextcloud.podSpec" (dict "Root" $ "Component" "web") | nindent 6 }}
    initContainers: ...
    containers: ...
*/}}
{{- define "nextcloud.podSpec" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
serviceAccountName: {{ include "nextcloud.serviceAccountName" .Root }}
automountServiceAccountToken: false
{{- with $w.priorityClassName }}
priorityClassName: {{ . }}
{{- end }}
{{- with $w.runtimeClassName }}
runtimeClassName: {{ . }}
{{- end }}
{{- with $w.imagePullSecrets }}
imagePullSecrets:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- with $w.podSecurityContext }}
securityContext:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- with $w.nodeSelector }}
nodeSelector:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- with $w.tolerations }}
tolerations:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- with $w.affinity }}
affinity:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- with $w.topologySpread }}
topologySpreadConstraints:
{{- $component := $.Component -}}
{{- range $i, $rule := . }}
- {{- if not $rule.labelSelector }}
  labelSelector:
    matchLabels:
      {{- include "nextcloud.selectorLabels" (dict "Root" $.Root "Component" $component) | nindent 8 }}
  {{- end }}
  {{- toYaml $rule | nindent 2 }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
containerCommon — emits the chunk every main container shares:
securityContext (from workload's containerSecurityContext).

Does NOT emit name/image/command/args/ports/probes/resources/env/
volumeMounts — those are caller-specific. The caller pulls extraEnv /
extraVolumeMounts separately via the helpers below.
*/}}
{{- define "nextcloud.containerCommon" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
{{- with $w.containerSecurityContext }}
securityContext:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
extraEnv — emits a workload's extraEnv list. Caller decides where to nindent.
*/}}
{{- define "nextcloud.extraEnv" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
{{- with $w.extraEnv }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
extraVolumeMounts — emits a workload's extraVolumeMounts list.
*/}}
{{- define "nextcloud.extraVolumeMounts" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
{{- with $w.extraVolumeMounts }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
extraVolumes — emits a workload's extraVolumes list (for the pod volumes
block, NOT the container's volumeMounts).
*/}}
{{- define "nextcloud.extraVolumes" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
{{- with $w.extraVolumes }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
extraInitContainers — emits a workload's extraInitContainers list.
*/}}
{{- define "nextcloud.extraInitContainers" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
{{- with $w.extraInitContainers }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
extraContainers — emits a workload's extraContainers list (sidecars).
*/}}
{{- define "nextcloud.extraContainers" -}}
{{- $w := include "nextcloud.mergeWorkload" . | fromYaml -}}
{{- with $w.extraContainers }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
renderProbes — low-level probe renderer. Merges `Defaults` with
`Overrides` and emits liveness/readiness/startup probe blocks.

Used by `nextcloud.probes` (workload-level) and directly by the nginx
sidecar (which stores overrides at web.nginx.probes, not web.probes).

Usage:
  {{- include "nextcloud.renderProbes" (dict
        "Defaults"  (dict "liveness" (...) "readiness" (...) "startup" (...))
        "Overrides" $someDict) | nindent 10 }}
*/}}
{{- define "nextcloud.renderProbes" -}}
{{- $overrides := default dict .Overrides -}}
{{- $defaults := .Defaults -}}
{{- $liveness  := mergeOverwrite (deepCopy $defaults.liveness)  (default dict $overrides.liveness)  -}}
{{- $readiness := mergeOverwrite (deepCopy $defaults.readiness) (default dict $overrides.readiness) -}}
{{- $startup   := mergeOverwrite (deepCopy (default dict $defaults.startup)) (default dict $overrides.startup) -}}
livenessProbe:
{{- toYaml $liveness | nindent 2 }}
readinessProbe:
{{- toYaml $readiness | nindent 2 }}
{{- if $startup }}
startupProbe:
{{- toYaml $startup | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
probes — emits liveness/readiness/startup probes for a workload. Reads
the workload's `probes` subtree, which is deep-merged with the chart's
per-component defaults (passed as `Defaults` in the caller's dict).

Caller responsibility: pass the appropriate probe defaults (each workload
has its own port/path/scheme/socket which the helper cannot infer).

Usage:
  {{- include "nextcloud.probes" (dict "Root" $ "Component" "web"
        "Defaults" (dict
          "liveness"  (dict "tcpSocket" (dict "port" "fpm") "initialDelaySeconds" 60 "periodSeconds" 30 "failureThreshold" 5)
          "readiness" (dict "tcpSocket" (dict "port" "fpm") "initialDelaySeconds" 10 "periodSeconds" 5  "failureThreshold" 3)
          "startup"   (dict "tcpSocket" (dict "port" "fpm") "periodSeconds" 5 "failureThreshold" 60))) | nindent 10 }}
*/}}
{{- define "nextcloud.probes" -}}
{{- $w := include "nextcloud.mergeWorkload" (dict "Root" .Root "Component" .Component) | fromYaml -}}
{{- include "nextcloud.renderProbes" (dict "Defaults" .Defaults "Overrides" $w.probes) -}}
{{- end -}}

{{/*
waitForDbInitContainer — the shared pg_isready loop for lifecycle and
maintenance Jobs. Uses the main Nextcloud image, reads DB connection details from per-value
`database.secretKeys.*` objects (each carries its own secretName + key —
lifecycle work talks to the primary, not the notify-push override).
pg_isready is a separate binary that needs env vars, so connection details
are injected via secretKeyRef rather than mounted files.
*/}}
{{- define "nextcloud.waitForDbInitContainer" -}}
- name: wait-for-db
  image: {{ include "nextcloud.image" . }}
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  env:
    - name: PGHOST
      valueFrom: { secretKeyRef: { name: {{ .Values.database.secretKeys.host.secretName }}, key: {{ .Values.database.secretKeys.host.key }} } }
    - name: PGPORT
      valueFrom: { secretKeyRef: { name: {{ .Values.database.secretKeys.port.secretName }}, key: {{ .Values.database.secretKeys.port.key }} } }
    - name: PGUSER
      valueFrom: { secretKeyRef: { name: {{ .Values.database.secretKeys.user.secretName }}, key: {{ .Values.database.secretKeys.user.key }} } }
    - name: PGPASSWORD
      valueFrom: { secretKeyRef: { name: {{ .Values.database.secretKeys.password.secretName }}, key: {{ .Values.database.secretKeys.password.key }} } }
  command: ["sh","-c","until pg_isready -h $PGHOST -p $PGPORT -U $PGUSER; do echo waiting for db; sleep 2; done"]
  securityContext:
    allowPrivilegeEscalation: false
    capabilities: { drop: [ALL] }
    readOnlyRootFilesystem: true
    runAsNonRoot: true
    runAsUser: {{ .Values.global.podSecurityContext.runAsUser }}
    runAsGroup: {{ .Values.global.podSecurityContext.runAsGroup }}
{{- end -}}

{{/*
prepWritableConfigInitContainer — copies rendered + static config files
into a writable emptyDir, reconciles nextcloudConfig.extra from the current
Helm render, strips `config_is_read_only`, and (when `MarkInstalledFalse` is
true) flips `installed => false` so `maintenance:install` runs. Used by the
lifecycle Job and post-upgrade maintenance Job.

Usage:
  {{- include "nextcloud.prepWritableConfigInitContainer" (dict "Root" $ "MarkInstalledFalse" false) | nindent 8 }}
*/}}
{{- define "nextcloud.prepWritableConfigInitContainer" -}}
- name: prep-writable-config
  image: {{ include "nextcloud.image" .Root }}
  imagePullPolicy: {{ .Root.Values.image.pullPolicy }}
  command: ["sh","-c"]
  args:
    - |
      set -eu
      # The glob deliberately matches bare `config.php` too — a leading
      # dot in the pattern would skip it.
      cp /config-rendered/*config.php /config-writable/
      cp /config-static/*config.php   /config-writable/
      # A Helm pre-upgrade hook runs before the release ConfigMap is updated.
      # Replace any copied old file with the current revision's rendered
      # content; removing it unconditionally also handles extra becoming empty.
      rm -f /config-writable/zz-extra.config.php
      {{- with .Root.Values.nextcloudConfig.extra }}
      php -r '$payload = base64_decode($argv[2], true); if ($payload === false || file_put_contents($argv[1], $payload) === false) { fwrite(STDERR, "Unable to write current Nextcloud extra config\n"); exit(1); }' -- \
        /config-writable/zz-extra.config.php \
        '{{ include "nextcloud.extraConfigPhp" $.Root | b64enc }}'
      {{- end }}
      {{- if .MarkInstalledFalse }}
      sed -i "s/'installed'\s*=>\s*true/'installed' => false/" /config-writable/config.php
      {{- end }}
      sed -i "/config_is_read_only/d" /config-writable/config.php
      ls -la /config-writable/
  volumeMounts:
    - { name: config-rendered, mountPath: /config-rendered }
    - { name: config-static,   mountPath: /config-static }
    - { name: config-writable, mountPath: /config-writable }
  securityContext:
    allowPrivilegeEscalation: false
    capabilities: { drop: [ALL] }
    readOnlyRootFilesystem: true
{{- end -}}

{{/*
secretRecords — flat list of every file-mounted credential as
{block, logical, secretName, key}. Drives the nc-secrets projected volume.
Read top-level .Values blocks explicitly (these are not per-workload, so the
mergeWorkload/global rule does not apply). Returns JSON; callers fromJsonArray.
*/}}
{{- define "nextcloud.secretRecords" -}}
{{- $recs := list -}}
{{- range $k := list "host" "port" "name" "user" "password" -}}
{{- $r := index $.Values.database.secretKeys $k -}}
{{- $recs = append $recs (dict "block" "db" "logical" $k "secretName" $r.secretName "key" $r.key) -}}
{{- end -}}
{{- range $k := list "host" "port" "password" -}}
{{- $r := index $.Values.redis.secretKeys $k -}}
{{- $recs = append $recs (dict "block" "redis" "logical" $k "secretName" $r.secretName "key" $r.key) -}}
{{- end -}}
{{- range $k := list "endpoint" "bucket" "region" "key" "secret" -}}
{{- $r := index $.Values.objectStore.secretKeys $k -}}
{{- $recs = append $recs (dict "block" "s3" "logical" $k "secretName" $r.secretName "key" $r.key) -}}
{{- end -}}
{{- range $k := list "username" "password" -}}
{{- $r := index $.Values.adminUser.secretKeys $k -}}
{{- $recs = append $recs (dict "block" "admin" "logical" $k "secretName" $r.secretName "key" $r.key) -}}
{{- end -}}
{{- range $k := list "instanceid" "passwordsalt" "secret" -}}
{{- $r := index $.Values.instance.secretKeys $k -}}
{{- $recs = append $recs (dict "block" "instance" "logical" $k "secretName" $r.secretName "key" $r.key) -}}
{{- end -}}
{{- if $.Values.objectStore.sseC.enabled -}}
{{- $r := $.Values.objectStore.sseC.secretKeys.key -}}
{{- $recs = append $recs (dict "block" "sseC" "logical" "key" "secretName" $r.secretName "key" $r.key) -}}
{{- end -}}
{{- if $.Values.mail.enabled -}}
{{- /* Presence-driven: append only the credentials that are actually set, so an
       unauthenticated relay (neither key) mounts no mail secret. _validate.tpl
       enforces that SMTP AUTH needs BOTH name and password, so a one-sided
       config fails fast rather than mounting a half-empty credential. */ -}}
{{- $n := $.Values.mail.secretKeys.name -}}
{{- if $n.secretName -}}
{{- $recs = append $recs (dict "block" "mail" "logical" "name" "secretName" $n.secretName "key" $n.key) -}}
{{- end -}}
{{- $p := $.Values.mail.secretKeys.password -}}
{{- if $p.secretName -}}
{{- $recs = append $recs (dict "block" "mail" "logical" "password" "secretName" $p.secretName "key" $p.key) -}}
{{- end -}}
{{- end -}}
{{- $recs | toJson -}}
{{- end -}}

{{/*
secretProjectedVolume — the single projected secret volume, grouped by
secretName.
*/}}
{{- define "nextcloud.secretProjectedVolume" -}}
{{- $recs := include "nextcloud.secretRecords" . | fromJsonArray -}}
{{- $byName := dict -}}
{{- range $recs -}}
{{- $items := index $byName .secretName | default list -}}
{{- $items = append $items (dict "key" .key "path" (printf "%s/%s" .block .logical)) -}}
{{- $byName = set $byName .secretName $items -}}
{{- end -}}
- name: nc-secrets
  projected:
    defaultMode: 0440
    sources:
    {{- range $name := keys $byName | sortAlpha }}
      - secret:
          name: {{ $name | quote }}
          items:
          {{- range index $byName $name }}
            - key: {{ .key | quote }}
              path: {{ .path | quote }}
          {{- end }}
    {{- end }}
{{- end -}}

{{/*
secretVolume — secret projection shared by configVolumes and manual Jobs that
enumerate volumes directly.
*/}}
{{- define "nextcloud.secretVolume" -}}
{{- include "nextcloud.secretProjectedVolume" . }}
{{- end -}}

{{/*
secretVolumeMount — read-only mount of the nc-secrets volume for PHP workloads
that use the shared secret mount.
*/}}
{{- define "nextcloud.secretVolumeMount" -}}
- name: nc-secrets
  mountPath: /nc-secrets
  readOnly: true
{{- end -}}

{{/*
notifyPushDbEnv — NC_DB_* (coalesced per key with database.notifyPushSecretKeys,
whole-leaf) and NC_REDIS_* secretKeyRef env for notify_push. notify_push is a
Rust binary that cannot read the file-based config.php, so it stays on env; the
host override exists because sqlx prepared statements collide under PgBouncer
transaction pooling and need the unpooled primary.
*/}}
{{- define "nextcloud.notifyPushDbEnv" -}}
{{- $base := .Values.database.secretKeys -}}
{{- $over := .Values.database.notifyPushSecretKeys | default dict -}}
{{- range $k := list "host" "port" "name" "user" "password" }}
{{- $r := coalesce (index $over $k) (index $base $k) }}
- name: NC_DB_{{ $k | upper }}
  valueFrom: { secretKeyRef: { name: {{ $r.secretName }}, key: {{ $r.key }} } }
{{- end }}
{{- range $k := list "host" "port" "password" }}
{{- $r := index $.Values.redis.secretKeys $k }}
- name: NC_REDIS_{{ $k | upper }}
  valueFrom: { secretKeyRef: { name: {{ $r.secretName }}, key: {{ $r.key }} } }
{{- end }}
{{- end -}}

{{/*
notifyPush.enabled — true when the chart-managed notify_push daemon should be
active. The app Job uses this as the native trigger for enabling/configuring
the Nextcloud notify_push app.
*/}}
{{- define "nextcloud.notifyPush.enabled" -}}
{{- if gt (int .Values.notifyPush.replicas) 0 -}}true{{- end -}}
{{- end -}}

{{/*
requiredApps — chart-managed apps derived from enabled first-class features.
Returns a JSON object of app id -> owning value path. The apps Job uses it to
enable each app once; _validate.tpl uses the same registry to reject conflicts
with apps.disable.
*/}}
{{- define "nextcloud.requiredApps" -}}
{{- $required := dict -}}
{{- if ne (include "nextcloud.previews.generatorMode" .) "disabled" -}}
{{- $_ := set $required "previewgenerator" "previews.generator.mode" -}}
{{- end -}}
{{- if .Values.clamav.enabled -}}
{{- $_ := set $required "files_antivirus" "clamav.enabled" -}}
{{- end -}}
{{- if .Values.userOidc.providers -}}
{{- $_ := set $required "user_oidc" "userOidc.providers" -}}
{{- else if .Values.userOidc.enrichLoginIdTokenWithUserinfo -}}
{{- $_ := set $required "user_oidc" "userOidc.enrichLoginIdTokenWithUserinfo" -}}
{{- end -}}
{{- if include "nextcloud.notifyPush.enabled" . -}}
{{- $_ := set $required "notify_push" "notifyPush.replicas" -}}
{{- end -}}
{{- if .Values.collabora.url -}}
{{- $_ := set $required "richdocuments" "collabora.url" -}}
{{- end -}}
{{- if .Values.logging.adminAudit.enabled -}}
{{- $_ := set $required "admin_audit" "logging.adminAudit.enabled" -}}
{{- end -}}
{{- toJson $required -}}
{{- end -}}

{{/*
notifyPushHost — the bare hostname notify_push is reached on.
  dedicated-hostname mode WITH a host → that host
  otherwise (subpath, or hostname before a host is set) → publicHost
*/}}
{{- define "nextcloud.notifyPushHost" -}}
{{- if and (eq .Values.notifyPush.routing.mode "hostname") .Values.notifyPush.routing.host -}}
{{- .Values.notifyPush.routing.host -}}
{{- else -}}
{{- .Values.publicHost -}}
{{- end -}}
{{- end -}}

{{/*
notifyPushPathPrefix — the path the routers match for notify_push.
  dedicated hostname → /      (no prefix strip)
  subpath / no host  → /push  (each flavor strips it)
*/}}
{{- define "nextcloud.notifyPushPathPrefix" -}}
{{- if and (eq .Values.notifyPush.routing.mode "hostname") .Values.notifyPush.routing.host -}}/{{- else -}}/push{{- end -}}
{{- end -}}

{{/*
notifyPushBaseEndpoint — the https URL Nextcloud advertises to clients via
`occ config:app:set notify_push base_endpoint`. ALWAYS https: notify_push only
whitelists wss:// in its CSP (CSPListener.php) when the stored scheme is https.
  dedicated hostname → https://<host>
  subpath / no host  → https://<publicHost>/push
*/}}
{{- define "nextcloud.notifyPushBaseEndpoint" -}}
{{- if and (eq .Values.notifyPush.routing.mode "hostname") .Values.notifyPush.routing.host -}}
{{- printf "https://%s" .Values.notifyPush.routing.host -}}
{{- else -}}
{{- printf "https://%s/push" .Values.publicHost -}}
{{- end -}}
{{- end -}}

{{/*
componentPort — the Service port for a routable component. Mirrors the fixed
ports in service-web.yaml (80) and service-notify-push.yaml (7867); they are not
value-driven, so this is the single source of truth for routing backends. A
numeric port is valid for all three flavors (Gateway API requires a number).
Usage: {{ include "nextcloud.componentPort" (dict "Component" "web") }}
*/}}
{{- define "nextcloud.componentPort" -}}
{{- if eq .Component "notify-push" -}}7867{{- else -}}80{{- end -}}
{{- end -}}
