output "agent_identities" {
  description = "Each agent's identity, as an IAM principal."
  value       = try(module.agents[0].principals, {})
}

output "agents" {
  description = "Resource names of the agents."
  value       = try(module.agents[0].engines, {})
}

output "alerts" {
  description = "Names of the alerts."
  value       = try(module.monitoring[0].alerts, [])
}

output "app" {
  description = "Full name of the Gemini Enterprise app. scripts/register-agent.sh needs it."
  value       = module.app.app
}

output "app_screening" {
  description = "Model Armor templates for Google's own assistant in the app. scripts/register-agent.sh needs them."
  value       = module.screening[var.app_location].templates
}

output "approvals_url" {
  description = "Where people approve payouts."
  value       = try(module.payouts[0].approvals_url, null)
}

output "blocked_agents" {
  description = "Identities that the emergency stop refuses everything."
  value       = try(module.access_rules[0].blocked, [])
}

output "dashboard" {
  description = "Address of the dashboard."
  value       = try(module.monitoring[0].dashboard, null)
}

output "image_pipeline" {
  description = "What scripts/build-image.sh needs."
  value = {
    registry            = module.images.registry
    attestor            = module.images.attestor
    signing_key_version = module.images.signing_key_version
    builder             = module.images.builder
    source_bucket       = module.images.source_bucket
  }
}

output "search_index" {
  description = "What scripts/import-wordings.sh needs."
  value = {
    data_store = module.app.data_store
    files      = module.app.wordings_uri
  }
}
