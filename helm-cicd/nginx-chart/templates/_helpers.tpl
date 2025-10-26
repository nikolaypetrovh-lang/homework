{{- define "nginx.name" -}}
{{- default .Chart.Name .Values.nameOverride -}}
{{- end -}}

{{- define "nginx.fullname" -}}
{{- $name := include "nginx.name" . -}}
{{- if .Release.Name -}}
{{ printf "%s-%s" $name .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{ $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
