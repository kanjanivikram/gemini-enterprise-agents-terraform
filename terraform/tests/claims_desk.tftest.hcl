# The whole claims desk with mocked providers: no Google Cloud account, no cost.

mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "444444444444" }
  }
  mock_data "google_bigquery_default_service_account" {
    defaults = { email = "bq-444444444444@bigquery-encryption.iam.gserviceaccount.com" }
  }
  mock_data "google_storage_project_service_account" {
    defaults = { email_address = "service-444444444444@gs-project-accounts.iam.gserviceaccount.com" }
  }
  mock_data "google_kms_crypto_key_version" {
    defaults = {
      id         = "projects/p/locations/l/keyRings/r/cryptoKeys/image-signer/cryptoKeyVersions/1"
      public_key = [{ pem = "PEM", algorithm = "EC_SIGN_P256_SHA256" }]
    }
  }
  mock_resource "google_service_account" {
    defaults = {
      email  = "sa@acme-claims.iam.gserviceaccount.com"
      member = "serviceAccount:sa@acme-claims.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_project_iam_custom_role" {
    defaults = { id = "projects/acme-claims/roles/custom" }
  }
  mock_resource "google_network_services_agent_gateway" {
    defaults = { id = "projects/acme-claims/locations/us-central1/agentGateways/claims-desk-gateway" }
  }
  mock_resource "google_monitoring_dashboard" {
    defaults = { id = "projects/444444444444/dashboards/abc" }
  }
  mock_resource "google_iam_workforce_pool" {
    defaults = { name = "locations/global/workforcePools/acme-staff" }
  }
}
mock_provider "google-beta" {
  mock_resource "google_vertex_ai_reasoning_engine" {
    defaults = { name = "99", id = "projects/acme-claims/locations/us-central1/reasoningEngines/99" }
  }
  mock_resource "google_project_service_identity" {
    defaults = { member = "serviceAccount:service-1@gcp-sa-example.iam.gserviceaccount.com" }
  }
}
mock_provider "random" {}
mock_provider "time" {}

variables {
  project_id      = "acme-claims"
  organization_id = "42"
  alert_email     = "ops@example.com"
  staff           = ["group:claims@example.com"]
  approvers       = ["group:claims-managers@example.com"]
}

run "round_one_builds_the_base_without_agents" {
  command = apply

  assert {
    condition     = length(module.agents) == 0 && length(module.gateway) == 0 && length(module.payouts) == 0
    error_message = "Agents must not start before the payout service has a signed image."
  }

  assert {
    condition     = output.image_pipeline.registry == "us-central1-docker.pkg.dev/acme-claims/claims-desk-images" && output.agents == {}
    error_message = "The base has to give scripts/build-image.sh what it needs."
  }
}

run "round_two_adds_the_rest" {
  command = apply

  variables {
    payouts_image = "us-central1-docker.pkg.dev/acme-claims/claims-desk-images/payouts@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  }

  assert {
    condition     = keys(output.agents) == ["claims_agent", "coordinator", "payout_agent", "policy_agent"]
    error_message = "Four agents."
  }

  assert {
    condition     = length(output.alerts) == 11 && output.approvals_url == "https://claims-desk-approvals-444444444444.us-central1.run.app"
    error_message = "Round two brings the alerts and the approval page."
  }
}

run "staff_can_use_their_company_account" {
  command = apply

  variables {
    staff_sign_in = {
      pool_id     = "acme-staff"
      issuer      = "https://login.example.com"
      client_id   = "app"
      staff_group = "claims-staff"
    }
  }

  assert {
    condition     = length(module.staff_sign_in) == 1
    error_message = "staff_sign_in must create the pool."
  }
}

run "prompts_stay_in_one_jurisdiction" {
  command = plan

  variables {
    model_location = "global"
  }

  expect_failures = [var.model_location]
}

run "an_agent_can_be_blocked" {
  command = apply

  variables {
    payouts_image        = "us-central1-docker.pkg.dev/acme-claims/claims-desk-images/payouts@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    enforce_access_rules = true
    blocked_agents       = ["payout_agent"]
  }

  assert {
    condition     = jsonencode(output.blocked_agents) == jsonencode([output.agent_identities["payout_agent"]])
    error_message = "The switch has to arrive at the gateway's rules."
  }
}

run "blocking_in_dry_run_is_refused" {
  command = plan

  variables {
    blocked_agents = ["payout_agent"]
  }

  expect_failures = [var.blocked_agents]
}

run "a_typo_does_not_look_like_a_block" {
  command = plan

  variables {
    enforce_access_rules = true
    blocked_agents       = ["payouts_agent"]
  }

  expect_failures = [var.blocked_agents]
}
