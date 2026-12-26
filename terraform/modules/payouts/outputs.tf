output "approvals_url" {
  description = "Where people approve payouts."
  value       = "https://${local.approvals_name}-${var.project_number}.${var.region}.run.app"
}

output "service_accounts" {
  description = "The accounts the two services run as."
  value       = { for key, account in google_service_account.this : key => account.email }
}

output "tools_service" {
  description = "Name of the tool server on Cloud Run."
  value       = google_cloud_run_v2_service.tools.name
}

output "tools_url" {
  description = "Address of the tool server. Only reachable from the project's network."
  value       = "https://${local.tools_host}"
}
