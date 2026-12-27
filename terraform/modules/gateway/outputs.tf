output "destinations" {
  description = "Registry names of the destinations that the access rules refer to. Each has two: the registry uses the project's number, the access rules look for its ID."
  value = {
    for key, name in merge(
      { for key, service in google_agent_registry_service.endpoint : key => service.registry_resource },
      { payouts = google_agent_registry_service.payouts.registry_resource },
    ) : key => distinct([replace(name, "projects/${var.project_number}/", "projects/${var.project_id}/"), name])
  }
}

output "gateway" {
  description = "The gateway that agents have to send everything through."
  value       = google_network_services_agent_gateway.this.id

  # Agents that start before the checks are in place would run unchecked.
  depends_on = [
    google_network_security_authz_policy.access,
    google_network_security_authz_policy.screening,
  ]
}

output "gateway_name" {
  description = "Short name of the gateway, as it appears in the logs."
  value       = google_network_services_agent_gateway.this.name
}

output "network" {
  description = "The agents' network, its subnetwork and the rule engine's DNS zone. Null without private_network."
  value = var.private_network ? {
    id         = google_compute_network.agents[0].id
    subnetwork = google_compute_subnetwork.agents[0].id
    rules_zone = google_dns_managed_zone.rules[0].name
  } : null
}
