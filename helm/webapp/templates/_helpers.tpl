{{/* Közös címkék minden erőforráshoz */}}
{{- define "webapp.labels" -}}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{/* A Python backend Service belső URL-je (Service DNS név + port) */}}
{{- define "webapp.backendUrl" -}}
http://{{ .Values.python.name }}:{{ .Values.python.service.port }}
{{- end -}}
