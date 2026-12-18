{{- define "webapp.labels" -}}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{- define "webapp.backendUrl" -}}
http://{{ .Values.python.name }}:{{ .Values.python.service.port }}
{{- end -}}
