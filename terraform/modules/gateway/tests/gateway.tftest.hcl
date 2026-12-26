mock_provider "google" {
  mock_resource "google_project_iam_custom_role" {
    defaults = { id = "projects/acme-claims/roles/claims_desk_use_gateway" }
  }
  mock_resource "google_network_services_agent_gateway" {
    defaults = { id = "projects/acme-claims/locations/us-central1/agentGateways/claims-desk-gateway" }
  }
}
mock_provider "google-beta" {
  mock_resource "google_project_service_identity" {
    defaults = { member = "serviceAccount:service-1@gcp-sa-example.iam.gserviceaccount.com" }
  }
}
mock_provider "time" {}

variables {
  project_id     = "acme-claims"
  project_number = "1"
  region         = "us-central1"
  app_location   = "us"
  model_location = "us"
  name_prefix    = "claims-desk"
  payouts_url    = "https://claims-desk-tools-1.us-central1.run.app"
  templates      = { prompts = "projects/p/locations/l/templates/prompts", answers = "projects/p/locations/l/templates/answers" }
}

run "starts_in_dry_run_and_never_fails_open" {
  command = apply

  assert {
    condition     = google_network_services_authz_extension.access.metadata["iamEnforcementMode"] == "DRY_RUN"
    error_message = "Rules are logged first and enforced once the logs look right."
  }

  assert {
    condition     = google_network_services_authz_extension.access.fail_open == false && google_network_services_authz_extension.screening.fail_open == false
    error_message = "If a check can't answer, the call must fail."
  }

  assert {
    condition     = google_network_services_agent_gateway.this.google_managed[0].governed_access_path == "AGENT_TO_ANYWHERE"
    error_message = "The gateway has to carry what the agents send."
  }

  assert {
    condition = alltrue([
      for policy in [google_network_security_authz_policy.access, google_network_security_authz_policy.screening] :
      contains(policy.target[0].resources, google_network_services_agent_gateway.this.id)
    ])
    error_message = "Both checks must be attached to the gateway."
  }
}

run "enforces_on_request" {
  command = apply

  variables {
    enforce = true
  }

  assert {
    condition     = google_network_services_authz_extension.access.metadata["iamEnforcementMode"] == "ENFORCED"
    error_message = "enforce = true must block, not log."
  }
}

run "the_network_has_no_way_to_the_internet" {
  command = apply

  assert {
    condition     = google_compute_network.agents[0].delete_default_routes_on_create && google_compute_route.google_apis[0].dest_range == "199.36.153.4/30"
    error_message = "The only route goes to the restricted Google APIs range."
  }

  assert {
    condition     = google_network_services_agent_connectivity_template.private[0].egress_network_config[0].vpc_egress == "ALL_TRAFFIC"
    error_message = "All agent traffic has to go through your network, not just private addresses."
  }

  assert {
    condition     = keys(google_network_connectivity_regional_endpoint.this) == ["gemini", "model-armor"]
    error_message = "Gemini and Model Armor aren't in the restricted range and need their own private address."
  }
}

run "works_without_a_private_network" {
  command = apply

  variables {
    private_network = false
  }

  assert {
    condition     = length(google_compute_network.agents) == 0 && google_network_services_agent_gateway.this.agent_connectivity_template == null
    error_message = "Without a private network there is nothing to attach."
  }
}

run "only_known_destinations_are_registered" {
  command = apply

  assert {
    condition = alltrue([
      for service in google_agent_registry_service.endpoint : alltrue([
        for interface in service.interfaces : endswith(interface.url, ".googleapis.com")
      ])
    ])
    error_message = "Agents only need Google APIs and the payout tools."
  }

  assert {
    condition     = [for tool in jsondecode(google_agent_registry_service.payouts.mcp_server_spec[0].content).tools : tool.name] == ["request_payout", "get_payout_status"]
    error_message = "The gateway must know the payout tools by name."
  }
}
