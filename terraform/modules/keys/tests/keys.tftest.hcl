mock_provider "google" {
  mock_data "google_bigquery_default_service_account" {
    defaults = { email = "bq-1@bigquery-encryption.iam.gserviceaccount.com" }
  }
  mock_data "google_storage_project_service_account" {
    defaults = { email_address = "service-1@gs-project-accounts.iam.gserviceaccount.com" }
  }
}
mock_provider "google-beta" {
  mock_resource "google_project_service_identity" {
    defaults = { member = "serviceAccount:service-1@gcp-sa-example.iam.gserviceaccount.com" }
  }
}
mock_provider "random" {}

variables {
  project_id     = "acme-claims"
  project_number = "1"
  region         = "us-central1"
  app_location   = "us"
  name_prefix    = "claims-desk"
}

run "keys_live_in_hardware_and_rotate" {
  command = apply

  assert {
    condition = alltrue([
      for key in concat(values(google_kms_crypto_key.this), [google_kms_crypto_key.image_signer]) :
      key.version_template[0].protection_level == "HSM"
    ])
    error_message = "Keys belong in an HSM."
  }

  assert {
    condition     = alltrue([for key in google_kms_crypto_key.this : key.rotation_period == "7776000s"])
    error_message = "Encryption keys rotate every 90 days."
  }

  assert {
    condition     = keys(google_kms_crypto_key.this) == ["agents", "app", "data"]
    error_message = "One key per kind of data, so each can be cut off on its own."
  }

  assert {
    condition     = google_kms_key_ring.app.location == "us"
    error_message = "The app's key must be in the app's multi-region."
  }
}
