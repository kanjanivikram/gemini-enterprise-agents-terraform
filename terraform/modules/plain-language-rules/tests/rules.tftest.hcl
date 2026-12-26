mock_provider "google" {
  mock_resource "google_vertex_ai_semantic_governance_policy_engine" {
    defaults = {
      gateway_configs = [{ name = "claims-desk", dns_record = "us-central1.rules.claims-desk.internal." }]
    }
  }
}
mock_provider "time" {}

variables {
  project_id     = "acme-claims"
  project_number = "1"
  region         = "us-central1"
  name_prefix    = "claims-desk"
  gateway        = "projects/p/locations/l/agentGateways/g"
  network        = { id = "projects/p/global/networks/n", subnetwork = "projects/p/regions/r/subnetworks/s", rules_zone = "rules" }
  agent_names    = { payout_agent = "claims-desk-payout-agent" }
  rules = [{
    name    = "asked-for"
    agent   = "payout_agent"
    rule    = "Only request a payout that the employee asked for."
    message = "Nobody asked for this payout."
  }]
}

run "starts_in_dry_run_and_never_fails_open" {
  command = plan

  assert {
    condition     = google_network_services_authz_extension.rules.metadata["sgpEnforcementMode"] == "DRY_RUN" && google_network_services_authz_extension.rules.fail_open == false
    error_message = "Rules are logged first. If the engine can't answer, the call fails."
  }
}

run "unknown_agents_are_refused" {
  command = plan

  variables {
    rules = [{ name = "x", agent = "intern", rule = "y", message = "z" }]
  }

  expect_failures = [var.rules]
}
