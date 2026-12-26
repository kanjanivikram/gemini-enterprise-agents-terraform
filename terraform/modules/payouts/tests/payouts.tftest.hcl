mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      email  = "sa@acme-claims.iam.gserviceaccount.com"
      member = "serviceAccount:sa@acme-claims.iam.gserviceaccount.com"
    }
  }
}
mock_provider "google-beta" {
  mock_resource "google_project_service_identity" {
    defaults = { member = "serviceAccount:service-1@gcp-sa-example.iam.gserviceaccount.com" }
  }
}

variables {
  project_id             = "acme-claims"
  project_number         = "1"
  region                 = "us-central1"
  name_prefix            = "claims-desk"
  image                  = "us-central1-docker.pkg.dev/acme-claims/images/payouts@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  kms_key                = "projects/acme-claims/locations/us-central1/keyRings/r/cryptoKeys/data"
  dataset_id             = "claims_desk"
  databases              = { payouts = "claims-desk-payouts", approvals = "claims-desk-approvals" }
  approvers              = ["group:claims-managers@example.com"]
  auto_approve_limit_usd = 1000
  daily_cap_usd          = 10000
}

run "the_tool_server_cannot_approve" {
  command = apply

  assert {
    condition = {
      for key, grant in google_project_iam_member.database : key => "${grant.role} ${grant.condition[0].expression}"
      } == {
      tools-writes-payouts      = "roles/datastore.user resource.name == \"projects/acme-claims/databases/claims-desk-payouts\""
      tools-reads-approvals     = "roles/datastore.viewer resource.name == \"projects/acme-claims/databases/claims-desk-approvals\""
      approvals-reads-payouts   = "roles/datastore.viewer resource.name == \"projects/acme-claims/databases/claims-desk-payouts\""
      approvals-write-approvals = "roles/datastore.user resource.name == \"projects/acme-claims/databases/claims-desk-approvals\""
    }
    error_message = "Each service writes to its own database and only reads the other one."
  }

  assert {
    condition     = keys(google_bigquery_table_iam_member.tools) == ["claims", "policies"]
    error_message = "The tool server doesn't need documents or personal details."
  }
}

run "only_signed_images_start_and_the_tools_stay_off_the_internet" {
  command = apply

  assert {
    condition = alltrue([
      for service in [google_cloud_run_v2_service.tools, google_cloud_run_v2_service.approvals] :
      service.binary_authorization[0].use_default && service.template[0].encryption_key == var.kms_key
    ])
    error_message = "Both services need the signature check and your key."
  }

  assert {
    condition     = google_cloud_run_v2_service.tools.ingress == "INGRESS_TRAFFIC_INTERNAL_ONLY"
    error_message = "The tool server must not be reachable from the internet."
  }

  assert {
    condition     = google_cloud_run_v2_service.approvals.iap_enabled
    error_message = "The approval page has to sit behind Identity-Aware Proxy."
  }
}

run "the_page_trusts_only_its_own_proxy" {
  command = apply

  assert {
    condition = {
      for env in google_cloud_run_v2_service.approvals.template[0].containers[0].env : env.name => env.value
    }["IAP_AUDIENCE"] == "/projects/1/locations/us-central1/services/claims-desk-approvals"
    error_message = "A token made for another service must not work here."
  }
}

run "a_service_account_cannot_be_an_approver" {
  command = plan

  variables {
    approvers = ["serviceAccount:robot@acme-claims.iam.gserviceaccount.com"]
  }

  expect_failures = [var.approvers]
}

run "a_tag_is_not_enough" {
  command = plan

  variables {
    image = "us-central1-docker.pkg.dev/acme-claims/images/payouts:latest"
  }

  expect_failures = [var.image]
}
