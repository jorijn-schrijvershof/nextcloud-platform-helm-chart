{{/*
validate — sanity-checks that fail fast on `helm install/upgrade/template`
with a clear message. Only required fields and mutually-exclusive
combinations live here. Type/format checks live in values.schema.json.

This is the ONLY template that calls `fail`. Do not scatter fail calls
across workload templates.
*/}}
{{- define "nextcloud.validate" -}}

{{- $jobs := default dict .Values.jobs -}}
{{- if hasKey $jobs "install" -}}
{{- fail "nextcloud: jobs.install has been replaced by jobs.lifecycle; move lifecycle Job workload settings to jobs.lifecycle.*" -}}
{{- end -}}
{{- $upgrade := default dict (index $jobs "upgrade") -}}
{{- range $key := list "activeDeadlineSeconds" "resources" "podSecurityContext" "containerSecurityContext" "priorityClassName" "runtimeClassName" "nodeSelector" "tolerations" "affinity" "topologySpread" "podAnnotations" "podLabels" "extraEnv" "extraVolumes" "extraVolumeMounts" "extraInitContainers" "extraContainers" -}}
{{- if hasKey $upgrade $key -}}
{{- fail (printf "nextcloud: jobs.upgrade.%s has been replaced by jobs.lifecycle.%s; keep only jobs.upgrade.cronDrainTimeoutSeconds and jobs.upgrade.rbac" $key $key) -}}
{{- end -}}
{{- end -}}

{{- if not .Values.publicHost -}}
{{- fail "nextcloud: .Values.publicHost is required (e.g. cloud.example.com)" -}}
{{- end -}}

{{- /* Per-value {secretName,key} required checks. All these blocks are mounted
       as files via the nc-secrets projected volume, so each leaf must resolve. */ -}}
{{- $checks := dict
    "adminUser"   (list "username" "password")
    "instance"    (list "instanceid" "passwordsalt" "secret")
    "database"    (list "host" "port" "name" "user" "password")
    "redis"       (list "host" "port" "password")
    "objectStore" (list "endpoint" "bucket" "region" "key" "secret") -}}
{{- range $block, $keys := $checks -}}
{{- $cfg := (index $.Values $block).secretKeys -}}
{{- range $k := $keys -}}
{{- $ref := index $cfg $k -}}
{{- if not $ref.secretName -}}
{{- fail (printf "nextcloud: %s.secretKeys.%s.secretName is required" $block $k) -}}
{{- end -}}
{{- if not $ref.key -}}
{{- fail (printf "nextcloud: %s.secretKeys.%s.key is required" $block $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* SSE-C is opt-in: enabling it on a non-empty bucket permanently loses access to pre-existing unencrypted objects, so only require the key when explicitly enabled. */ -}}
{{- if .Values.objectStore.sseC.enabled -}}
{{- $s := .Values.objectStore.sseC.secretKeys.key -}}
{{- if or (not $s.secretName) (not $s.key) -}}
{{- fail "nextcloud: objectStore.sseC.enabled is true but objectStore.sseC.secretKeys.key is incomplete (needs secretName and key)." -}}
{{- end -}}
{{- end -}}

{{- /* notify_push override must include host (else it silently uses the pooled host). */ -}}
{{- if .Values.database.notifyPushSecretKeys -}}
{{- if not (hasKey .Values.database.notifyPushSecretKeys "host") -}}
{{- fail "nextcloud: database.notifyPushSecretKeys is set but host is missing; notify_push needs an explicit (unpooled) host or it silently uses the pooled host." -}}
{{- end -}}
{{- end -}}

{{- /* Mail (SMTP) is opt-in. Only conditional-required and cross-field rules
       live here; enum/format checks (smtpmode, secure) are in values.schema.json.
       The auth-completeness rule: SMTP AUTH needs BOTH username and password,
       else NC sends '' for the missing one and the relay rejects with 535. */ -}}
{{- if .Values.mail.enabled -}}
{{- if not .Values.mail.host -}}
{{- fail "nextcloud: mail.host is required when mail.enabled is true" -}}
{{- end -}}
{{- if not .Values.mail.domain -}}
{{- fail "nextcloud: mail.domain is required when mail.enabled is true" -}}
{{- end -}}
{{- if not .Values.mail.fromAddress -}}
{{- fail "nextcloud: mail.fromAddress is required when mail.enabled is true (NC composes the From header as <fromAddress>@<domain>)" -}}
{{- end -}}
{{- if contains "@" .Values.mail.fromAddress -}}
{{- fail "nextcloud: mail.fromAddress is the local part only (no '@'); put the domain in mail.domain" -}}
{{- end -}}
{{- $haveName := .Values.mail.secretKeys.name.secretName -}}
{{- $havePass := .Values.mail.secretKeys.password.secretName -}}
{{- if and (or $haveName $havePass) (not (and $haveName $havePass)) -}}
{{- fail "nextcloud: mail SMTP AUTH needs both a username and a password; set mail.secretKeys.name AND mail.secretKeys.password (a missing username is sent as '' and the relay rejects with 535)" -}}
{{- end -}}
{{- end -}}

{{- /* Routing: at most one flavor enabled (mutually exclusive). Zero is valid
       (traffic may reach the Services by other means, e.g. Cloudflare Tunnel). */ -}}
{{- $routingEnabled := list -}}
{{- if .Values.routing.gateway.enabled -}}{{- $routingEnabled = append $routingEnabled "routing.gateway" -}}{{- end -}}
{{- if .Values.routing.ingress.enabled -}}{{- $routingEnabled = append $routingEnabled "routing.ingress" -}}{{- end -}}
{{- if .Values.routing.ingressRoute.enabled -}}{{- $routingEnabled = append $routingEnabled "routing.ingressRoute" -}}{{- end -}}
{{- if gt (len $routingEnabled) 1 -}}
{{- fail (printf "nextcloud: routing flavors are mutually exclusive, but these are enabled: %s" (join ", " $routingEnabled)) -}}
{{- end -}}
{{- if and (gt (len $routingEnabled) 0) (empty .Values.trustedProxies) -}}
{{- fail "nextcloud: trustedProxies must be set when chart-managed routing is enabled; provide the CIDRs/addresses of proxies allowed to set X-Forwarded-* headers." -}}
{{- end -}}

{{- /* Gateway: target Gateway required when enabled. */ -}}
{{- if .Values.routing.gateway.enabled -}}
{{- if not .Values.routing.gateway.name -}}{{- fail "nextcloud: routing.gateway.name is required when routing.gateway.enabled is true" -}}{{- end -}}
{{- if not .Values.routing.gateway.namespace -}}{{- fail "nextcloud: routing.gateway.namespace is required when routing.gateway.enabled is true" -}}{{- end -}}
{{- end -}}

{{- /* Ingress TLS references an existing Secret (the chart provisions none). */ -}}
{{- if and .Values.routing.ingress.enabled .Values.routing.ingress.tls.enabled -}}
{{- if not .Values.routing.ingress.tls.secretName -}}{{- fail "nextcloud: routing.ingress.tls.secretName is required when routing.ingress.tls.enabled is true (the chart references an existing Secret; it does not provision certs)" -}}{{- end -}}
{{- end -}}

{{- /* IngressRoute apiVersion must be a known Traefik group (typo guard — a
       wrong group renders a manifest no controller watches). */ -}}
{{- if .Values.routing.ingressRoute.enabled -}}
{{- $av := .Values.routing.ingressRoute.apiVersion -}}
{{- if not (or (hasPrefix "traefik.io/" $av) (hasPrefix "traefik.containo.us/" $av)) -}}
{{- fail (printf "nextcloud: routing.ingressRoute.apiVersion %q must be under traefik.io/ (v3) or traefik.containo.us/ (v2)" $av) -}}
{{- end -}}
{{- end -}}

{{- /* notify_push hostname mode needs a host once a flavor actually routes;
       zero-flavor render must still succeed with the hostname default. */ -}}
{{- if and (gt (len $routingEnabled) 0) (eq .Values.notifyPush.routing.mode "hostname") (not .Values.notifyPush.routing.host) -}}
{{- fail "nextcloud: notifyPush.routing.host is required when notifyPush.routing.mode is \"hostname\" and a routing flavor is enabled (or set notifyPush.routing.mode: subpath)" -}}
{{- end -}}

{{- $previewGeneratorMode := include "nextcloud.previews.generatorMode" . -}}
{{- if and (not .Values.previews.enabled) (ne $previewGeneratorMode "disabled") -}}
{{- fail "nextcloud: previews.enabled=false requires previews.generator.mode=disabled" -}}
{{- end -}}
{{- if and (eq .Values.previews.providers.mode "imaginaryOnly") (not .Values.imaginary.enabled) -}}
{{- fail "nextcloud: previews.providers.mode=imaginaryOnly requires imaginary.enabled=true" -}}
{{- end -}}
{{- if and (eq .Values.previews.providers.mode "custom") (eq (len .Values.previews.providers.custom) 0) -}}
{{- fail "nextcloud: previews.providers.mode=custom requires at least one previews.providers.custom entry" -}}
{{- end -}}
{{- range $key, $sizes := .Values.previews.generator.sizes -}}
{{- if kindIs "slice" $sizes -}}
{{- range $size := $sizes -}}
{{- $sizeInt := $size | int -}}
{{- $reduced := $sizeInt -}}
{{- $validPreviewSize := ge $sizeInt 64 -}}
{{- if $validPreviewSize -}}
{{- range until 32 -}}
{{- if and $validPreviewSize (gt $reduced 1) -}}
{{- if eq (mod $reduced 4) 0 -}}
{{- $reduced = div $reduced 4 -}}
{{- else -}}
{{- $validPreviewSize = false -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and $validPreviewSize (ne $reduced 1) -}}
{{- $validPreviewSize = false -}}
{{- end -}}
{{- if not $validPreviewSize -}}
{{- fail (printf "nextcloud: previews.generator.sizes.%s contains %d; sizes must be powers of 4 and at least 64" $key $sizeInt) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* Image tag/digest: exactly one must be set. */ -}}
{{- if and (not .Values.image.tag) (not .Values.image.digest) -}}
{{- fail "nextcloud: set image.tag OR image.digest (no implicit latest)" -}}
{{- end -}}
{{- if and .Values.image.tag .Values.image.digest -}}
{{- fail "nextcloud: image.tag and image.digest are mutually exclusive; set one, not both" -}}
{{- end -}}

{{- /* Nginx sidecar image tag/digest: same mutual-exclusion rule. Tag has a
       default in values.yaml, so both-empty means "use the default tag". */ -}}
{{- if and .Values.web.nginx.image.tag .Values.web.nginx.image.digest -}}
{{- fail "nextcloud: web.nginx.image.tag and web.nginx.image.digest are mutually exclusive; set one, not both" -}}
{{- end -}}
{{- if and (not .Values.web.nginx.image.tag) (not .Values.web.nginx.image.digest) -}}
{{- fail "nextcloud: set web.nginx.image.tag OR web.nginx.image.digest (no implicit latest)" -}}
{{- end -}}

{{- /* Imaginary image tag/digest mutual exclusion. */ -}}
{{- if .Values.imaginary.enabled -}}
{{- if and .Values.imaginary.image.tag .Values.imaginary.image.digest -}}
{{- fail "nextcloud: imaginary.image.tag and imaginary.image.digest are mutually exclusive; set one, not both" -}}
{{- end -}}
{{- if and (not .Values.imaginary.image.tag) (not .Values.imaginary.image.digest) -}}
{{- fail "nextcloud: set imaginary.image.tag OR imaginary.image.digest when imaginary is enabled (no implicit latest)" -}}
{{- end -}}
{{- end -}}

{{- /* OIDC providers: identifier must match the env-var-safe charset. */ -}}
{{- range $i, $p := .Values.userOidc.providers -}}
{{- if not (regexMatch "^[a-zA-Z0-9_-]+$" $p.identifier) -}}
{{- fail (printf "nextcloud: userOidc.providers[%d].identifier %q must match [a-zA-Z0-9_-]+ (it's interpolated into a K8s env-var name)" $i $p.identifier) -}}
{{- end -}}
{{- end -}}
{{- $requiredApps := include "nextcloud.requiredApps" . | fromJson -}}
{{- range $app, $owner := $requiredApps -}}
{{- if has $app $.Values.apps.disable -}}
{{- fail (printf "nextcloud: %s requires %s, but %s is listed in apps.disable" $owner $app $app) -}}
{{- end -}}
{{- end -}}

{{- /* nextcloudConfig.extra is a non-secret escape hatch, never a second
       owner for chart-managed system config. Keep this list aligned with
       configmap-config.yaml and configmap-rendered-config.yaml. */ -}}
{{- $extraConfig := .Values.nextcloudConfig.extra -}}
{{- if gt (len (include "nextcloud.extraConfigJson" .)) 65536 -}}
{{- fail "nextcloud: nextcloudConfig.extra must serialize to at most 65536 bytes of JSON" -}}
{{- end -}}
{{- $managedConfig := dict
      "appstoreenabled" "the chart runtime contract"
      "apps_paths" "the chart runtime contract"
      "check_data_directory_permissions" "the chart runtime contract"
      "collabora_public_url" "collabora.url"
      "config_is_read_only" "the chart runtime contract"
      "datadirectory" "the chart runtime contract"
      "dbhost" "database.secretKeys"
      "dbname" "database.secretKeys"
      "dbpassword" "database.secretKeys"
      "dbpersistent" "the database contract"
      "dbtableprefix" "the database contract"
      "dbtype" "the database contract"
      "dbuser" "database.secretKeys"
      "default_certificates_bundle_path" "the image trust contract"
      "default_phone_region" "defaultPhoneRegion"
      "enable_previews" "previews.enabled"
      "enabledPreviewProviders" "previews.providers"
      "filelocking.enabled" "redis"
      "forwarded_for_headers" "the reverse-proxy contract"
      "installed" "the lifecycle contract"
      "instanceid" "instance.secretKeys"
      "log_type" "logging"
      "log_type_audit" "logging.adminAudit"
      "logfile_audit" "logging.adminAudit"
      "loglevel" "logging"
      "mail_domain" "mail"
      "mail_from_address" "mail"
      "mail_smtpauth" "mail"
      "mail_smtphost" "mail"
      "mail_smtpmode" "mail"
      "mail_smtpname" "mail.secretKeys"
      "mail_smtppassword" "mail.secretKeys"
      "mail_smtpport" "mail"
      "mail_smtpsecure" "mail"
      "mail_smtpstreamoptions" "mail.streamOptions"
      "mail_smtptimeout" "mail.timeout"
      "maintenance" "the lifecycle contract"
      "maintenance_window_start" "maintenanceWindowStart"
      "memcache.distributed" "redis"
      "memcache.local" "the cache contract"
      "memcache.locking" "redis"
      "objectstore" "objectStore"
      "overwrite.cli.url" "publicHost"
      "passwordsalt" "instance.secretKeys"
      "preview_imaginary_url" "previews.providers"
      "redis" "redis"
      "secret" "instance.secretKeys"
      "trusted_domains" "trustedDomains"
      "trusted_proxies" "trustedProxies"
      "updatechecker" "the chart runtime contract"
      "version" "the lifecycle contract"
-}}
{{- range $key, $owner := $managedConfig -}}
{{- if hasKey $extraConfig $key -}}
{{- fail (printf "nextcloud: nextcloudConfig.extra.%s is already owned by %s and cannot be set through nextcloudConfig.extra" $key $owner) -}}
{{- end -}}
{{- end -}}
{{- if hasKey $extraConfig "user_oidc" -}}
{{- $oidcExtra := get $extraConfig "user_oidc" -}}
{{- if not (kindIs "map" $oidcExtra) -}}
{{- fail "nextcloud: nextcloudConfig.extra.user_oidc must be a map so it can coexist with chart-managed user_oidc settings" -}}
{{- else if hasKey $oidcExtra "enrich_login_id_token_with_userinfo" -}}
{{- fail "nextcloud: nextcloudConfig.extra.user_oidc.enrich_login_id_token_with_userinfo is already owned by userOidc.enrichLoginIdTokenWithUserinfo and cannot be set through nextcloudConfig.extra" -}}
{{- end -}}
{{- end -}}
{{- if hasKey $extraConfig "log.condition" -}}
{{- $logConditionExtra := get $extraConfig "log.condition" -}}
{{- if not (kindIs "map" $logConditionExtra) -}}
{{- fail "nextcloud: nextcloudConfig.extra.log.condition must be a map so it can coexist with chart-managed logging conditions" -}}
{{- else if hasKey $logConditionExtra "apps" -}}
{{- fail "nextcloud: nextcloudConfig.extra.log.condition.apps is already owned by logging.adminAudit and cannot be set through nextcloudConfig.extra" -}}
{{- end -}}
{{- end -}}

{{- /* ClamAV image tag/digest mutual exclusion. */ -}}
{{- if .Values.clamav.enabled -}}
{{- if and .Values.clamav.image.tag .Values.clamav.image.digest -}}
{{- fail "nextcloud: clamav.image.tag and clamav.image.digest are mutually exclusive; set one, not both" -}}
{{- end -}}
{{- if and (not .Values.clamav.image.tag) (not .Values.clamav.image.digest) -}}
{{- fail "nextcloud: set clamav.image.tag OR clamav.image.digest when clamav is enabled (no implicit latest)" -}}
{{- end -}}
{{- end -}}

{{- /* Metrics validation is handled by named validators called from their
       respective templates (validateMetrics, validateServiceMonitor,
       validateGrafanaDashboard) to ensure helm-unittest failedTemplate
       assertions attribute errors to the correct template. */ -}}

{{- end -}}

{{/*
nextcloud.validateMetrics — called from deployment-metrics.yaml so that
helm-unittest failedTemplate assertions work in isolation (the main
nextcloud.validate runs from deployment-web.yaml which fires first in
multi-template renders, masking the expected error attribution).
*/}}
{{- define "nextcloud.validateMetrics" -}}
{{- if .Values.metrics.enabled -}}
{{- if not .Values.serverinfo.tokenSecret.secretName -}}
{{- fail "nextcloud: metrics.enabled requires serverinfo.tokenSecret.secretName (Secret with NC-Token for serverinfo API)" -}}
{{- end -}}
{{- if and .Values.metrics.image.tag .Values.metrics.image.digest -}}
{{- fail "nextcloud: metrics.image.tag and metrics.image.digest are mutually exclusive; set one, not both" -}}
{{- end -}}
{{- if and (not .Values.metrics.image.tag) (not .Values.metrics.image.digest) -}}
{{- fail "nextcloud: set metrics.image.tag OR metrics.image.digest (no implicit latest)" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
nextcloud.validateServiceMonitor — called only from servicemonitor-metrics.yaml so
that helm-unittest failedTemplate assertions on that template work in isolation
without interfering with assertions on other templates in the same suite.
*/}}
{{- define "nextcloud.validateServiceMonitor" -}}
{{- if and .Values.metrics.serviceMonitor.enabled (not .Values.metrics.enabled) -}}
{{- fail "nextcloud: metrics.serviceMonitor.enabled requires metrics.enabled (cannot scrape a Service that does not exist)" -}}
{{- end -}}
{{- end -}}

{{/*
nextcloud.validateGrafanaDashboard — called only from configmap-grafana-dashboard.yaml
so that helm-unittest failedTemplate assertions on that template work in isolation.
*/}}
{{- define "nextcloud.validateGrafanaDashboard" -}}
{{- if and .Values.metrics.grafanaDashboard.enabled (not .Values.metrics.enabled) -}}
{{- fail "nextcloud: metrics.grafanaDashboard.enabled requires metrics.enabled" -}}
{{- end -}}
{{- end -}}
