output "policy" {
  description = "Name of the access policy."
  value       = google_iam_project_access_policy.agents.access_policy_id
}
