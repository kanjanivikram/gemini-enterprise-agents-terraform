output "alerts" {
  description = "Names of the alerts."
  value       = sort([for alert in google_monitoring_alert_policy.log : alert.display_name])
}

output "audit_bucket" {
  description = "Log bucket with the audit copy."
  value       = google_logging_project_bucket_config.audit.id
}

output "dashboard" {
  description = "Address of the dashboard."
  value       = "https://console.cloud.google.com/monitoring/dashboards/builder/${element(split("/", google_monitoring_dashboard.desk.id), 3)}?project=${var.project_id}"
}
