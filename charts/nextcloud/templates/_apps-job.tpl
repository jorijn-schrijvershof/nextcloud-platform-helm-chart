{{/*
appsJob.commands — app-configuration shell commands. Non-empty output is the
render predicate for job-apps.yaml.

Every chart-managed config:app:set command must use --no-interaction. Restored
databases can contain legacy appconfig type/flag metadata; declarative values
are authoritative and must be able to reconcile that metadata idempotently.
*/}}
{{- define "nextcloud.appsJob.commands" -}}
{{ include "nextcloud.appsJob.commands.appsEnable" . }}
{{ include "nextcloud.appsJob.commands.previewgenerator" . }}
{{ include "nextcloud.appsJob.commands.clamav" . }}
{{ include "nextcloud.appsJob.commands.userOidc" . }}
{{ include "nextcloud.appsJob.commands.notifyPush" . }}
{{ include "nextcloud.appsJob.commands.collabora" . }}
{{ include "nextcloud.appsJob.commands.appsDisable" . }}
{{ include "nextcloud.appsJob.commands.customCommands" . }}
{{- end -}}

{{- define "nextcloud.appsJob.commands.appsEnable" -}}
{{- range .Values.apps.enable }}
echo "Enabling app: {{ . }}"
php /var/www/html/occ app:enable --no-interaction {{ . | quote }}
{{ end -}}
{{- $required := include "nextcloud.requiredApps" . | fromJson -}}
{{- range $app, $_ := $required }}
{{- if not (has $app $.Values.apps.enable) }}
echo "Enabling app: {{ $app }}"
php /var/www/html/occ app:enable --no-interaction {{ $app | quote }}
{{ end -}}
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.previewgenerator" -}}
{{- if ne .Values.previews.generator.mode "disabled" }}
{{- $jobDisabled := eq .Values.previews.generator.mode "dedicatedCronJob" -}}
echo "Configuring previewgenerator"
php /var/www/html/occ config:app:set --no-interaction previewgenerator job_disabled --value="{{ $jobDisabled }}" --type=boolean
php /var/www/html/occ config:app:set --no-interaction previewgenerator job_max_execution_time --value="{{ .Values.previews.generator.jobMaxExecutionTime | int }}" --type=integer
php /var/www/html/occ config:app:set --no-interaction previewgenerator job_max_previews --value="{{ .Values.previews.generator.jobMaxPreviews | int }}" --type=integer
{{ include "nextcloud.appsJob.commands.previewgeneratorSize" (dict "Root" . "Value" .Values.previews.generator.sizes.square "Key" "squareSizes") }}
{{ include "nextcloud.appsJob.commands.previewgeneratorSize" (dict "Root" . "Value" .Values.previews.generator.sizes.fillWidthHeight "Key" "fillWidthHeightSizes") }}
{{ include "nextcloud.appsJob.commands.previewgeneratorSize" (dict "Root" . "Value" .Values.previews.generator.sizes.coverWidthHeight "Key" "coverWidthHeightSizes") }}
{{ include "nextcloud.appsJob.commands.previewgeneratorSize" (dict "Root" . "Value" .Values.previews.generator.sizes.width "Key" "widthSizes") }}
{{ include "nextcloud.appsJob.commands.previewgeneratorSize" (dict "Root" . "Value" .Values.previews.generator.sizes.height "Key" "heightSizes") }}
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.previewgeneratorSize" -}}
{{- if kindIs "slice" .Value }}
{{- $parts := list -}}
{{- range .Value -}}
{{- $parts = append $parts (printf "%d" (. | int)) -}}
{{- end }}
php /var/www/html/occ config:app:set --no-interaction previewgenerator {{ .Key }} --value="{{ join " " $parts }}"
{{- end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.clamav" -}}
{{- if .Values.clamav.enabled }}
echo "Configuring files_antivirus for ClamAV"
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_mode --value="daemon"
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_host --value="{{ include "nextcloud.componentName" (dict "Root" . "Component" "clamav") }}"
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_port --value="3310" --type=integer
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_stream_max_length --value="{{ .Values.clamav.streamMaxLength | int64 }}" --type=integer
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_infected_action --value="delete"
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_block_unreachable --value="{{ ternary "true" "false" .Values.clamav.avBlockUnreachable }}" --type=boolean
php /var/www/html/occ config:app:set --no-interaction files_antivirus av_background_scan --value="false" --type=boolean
echo "files_antivirus configured for ClamAV"
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.userOidc" -}}
{{- if .Values.userOidc.providers }}
{{- range .Values.userOidc.providers }}
{{- $envName := printf "OIDC_%s_SECRET" (.identifier | upper | replace "-" "_") }}
echo "Registering OIDC provider: {{ .identifier }}"
php /var/www/html/occ user_oidc:provider {{ .identifier | quote }} --clientid={{ .clientId | quote }} --clientsecret="${{ $envName }}" --discoveryuri={{ .discoveryUri | quote }}{{- with .scope }} --scope={{ . | quote }}{{- end }}{{- with .mappingDisplayName }} --mapping-display-name={{ . | quote }}{{- end }}{{- with .mappingEmail }} --mapping-email={{ . | quote }}{{- end }}{{- with .mappingQuota }} --mapping-quota={{ . | quote }}{{- end }}{{- if hasKey . "uniqueUid" }} --unique-uid={{ .uniqueUid }}{{- end }}
{{ end -}}
{{ if .Values.userOidc.disableLocalLogin }}
echo "Locking login backend to OIDC only"
php /var/www/html/occ config:app:set --no-interaction user_oidc allow_multiple_user_backends --value=0
{{ else }}
php /var/www/html/occ config:app:set --no-interaction user_oidc allow_multiple_user_backends --value=1
{{ end }}
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.notifyPush" -}}
{{- if include "nextcloud.notifyPush.enabled" . }}
PUSH_URL="{{ include "nextcloud.notifyPushBaseEndpoint" . }}"
echo "Setting notify_push base_endpoint to ${PUSH_URL}"
php /var/www/html/occ config:app:set --no-interaction notify_push base_endpoint --value="${PUSH_URL}"
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.collabora" -}}
{{- if .Values.collabora.url }}
echo "Activating richdocuments config (discovery + capabilities)"
{{- if .Values.collabora.wopiCallbackUrl }}
php /var/www/html/occ richdocuments:activate-config -w {{ .Values.collabora.url | quote }} -c {{ .Values.collabora.wopiCallbackUrl | quote }}
{{ else }}
php /var/www/html/occ richdocuments:activate-config -w {{ .Values.collabora.url | quote }}
{{ end -}}
{{- if .Values.collabora.wopiAllowlist }}
echo "Configuring richdocuments WOPI allowlist"
php /var/www/html/occ config:app:set --no-interaction richdocuments wopi_allowlist --value={{ join "," .Values.collabora.wopiAllowlist | quote }}
{{ else }}
php /var/www/html/occ config:app:delete richdocuments wopi_allowlist >/dev/null 2>&1 || true
{{ end }}
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.appsDisable" -}}
{{- range .Values.apps.disable }}
echo "Disabling app: {{ . }}"
php /var/www/html/occ app:disable {{ . | quote }} || true
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.commands.customCommands" -}}
{{- if .Values.customCommands.commands }}
echo "Running customCommands..."
{{- range .Values.customCommands.commands }}
{{ . }}
{{ end -}}
{{- end }}
{{- end -}}

{{/*
appsJob.env — environment variables consumed by apps Job command fragments.
*/}}
{{- define "nextcloud.appsJob.env" -}}
{{- $root := .Root -}}
{{- $component := .Component -}}
{{ include "nextcloud.appsJob.env.userOidc" $root }}
{{ include "nextcloud.appsJob.env.customCommands" $root }}
{{ include "nextcloud.appsJob.env.extraEnv" (dict "Root" $root "Component" $component) }}
{{- end -}}

{{- define "nextcloud.appsJob.env.userOidc" -}}
{{- range .Values.userOidc.providers }}
- name: OIDC_{{ .identifier | upper | replace "-" "_" }}_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ .clientSecret.secretName | quote }}
      key: {{ .clientSecret.secretKey | quote }}
{{ end -}}
{{- end -}}

{{- define "nextcloud.appsJob.env.customCommands" -}}
{{- with .Values.customCommands.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "nextcloud.appsJob.env.extraEnv" -}}
{{- with include "nextcloud.extraEnv" (dict "Root" .Root "Component" .Component) }}
{{ . }}
{{- end }}
{{- end -}}
