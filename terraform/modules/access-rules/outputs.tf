output "blocked" {
  description = "Identities that the policy refuses everything."
  value = flatten([
    for rule in google_iam_project_access_policy.agents.details[0].rules : rule.principals
    if rule.effect == "DENY" && one(rule.conditions).expression == "destination.is_registered == true"
  ])
}

output "policy" {
  description = "Name of the access policy."
  value       = google_iam_project_access_policy.agents.access_policy_id
}
