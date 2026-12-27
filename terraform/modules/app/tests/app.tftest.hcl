mock_provider "google" {}
mock_provider "time" {}

variables {
  project_id     = "acme-claims"
  project_number = "1"
  app_location   = "us"
  name_prefix    = "claims-desk"
  kms_key        = "projects/p/locations/us/keyRings/r/cryptoKeys/app"
  wordings       = "../../../data/wordings"
  staff          = { claims = "group:claims@example.com" }
}

run "staff_cannot_build_agents_around_the_gateway" {
  command = apply

  assert {
    condition = (
      google_discovery_engine_search_engine.app.features["no-code-agent-builder"] == "FEATURE_STATE_OFF" &&
      google_discovery_engine_search_engine.app.features["disable-agent-sharing"] == "FEATURE_STATE_ON"
    )
    error_message = "Agents that staff build themselves skip the gateway, the rules and the audit trail."
  }
}

run "app_and_index_use_your_key" {
  command = apply

  assert {
    condition = (
      google_discovery_engine_search_engine.app.kms_key_name == var.kms_key &&
      google_discovery_engine_data_store.wordings.kms_key_name == var.kms_key &&
      google_storage_bucket.wordings.encryption[0].default_kms_key_name == var.kms_key
    )
    error_message = "Chats and the index must be encrypted with your key."
  }
}

run "wordings_sit_next_to_the_index" {
  command = apply

  assert {
    condition     = google_storage_bucket.wordings.location == "US" && length(google_storage_bucket_object.wording) > 0
    error_message = "With your own key, Google only imports from a bucket in the app's multi-region."
  }
}

run "sign_in_follows_the_identity_provider" {
  command = apply

  variables {
    workforce_pool = "locations/global/workforcePools/acme-staff"
  }

  assert {
    condition     = google_discovery_engine_acl_config.this[0].idp_config[0].idp_type == "THIRD_PARTY"
    error_message = "With a workforce pool, staff don't use Google accounts."
  }
}

run "works_without_cloud_identity" {
  command = apply

  variables {
    cloud_identity = false
  }

  assert {
    condition     = length(google_discovery_engine_acl_config.this) == 0
    error_message = "Google refuses this setting in an organization without Cloud Identity."
  }
}

run "global_is_refused" {
  command = plan

  variables {
    app_location = "global"
  }

  expect_failures = [var.app_location]
}
