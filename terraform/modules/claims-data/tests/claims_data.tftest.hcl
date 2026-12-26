mock_provider "google" {}
mock_provider "random" {}

variables {
  project_id  = "acme-claims"
  region      = "us-central1"
  name_prefix = "claims-desk"
  kms_key     = "projects/acme-claims/locations/us-central1/keyRings/r/cryptoKeys/data"
  sample_data = "../../../data"
}

run "all_data_uses_your_key" {
  command = apply

  variables {
    firestore_own_key = true
  }

  assert {
    condition = alltrue(concat(
      [google_bigquery_dataset.claims.default_encryption_configuration[0].kms_key_name == var.kms_key],
      [for table in google_bigquery_table.this : table.encryption_configuration[0].kms_key_name == var.kms_key],
      [for database in google_firestore_database.this : database.cmek_config[0].kms_key_name == var.kms_key],
      [google_storage_bucket.files.encryption[0].default_kms_key_name == var.kms_key],
    ))
    error_message = "Something would be stored without your key."
  }
}

run "databases_work_before_google_allows_your_key" {
  command = apply

  assert {
    condition     = alltrue([for database in google_firestore_database.this : length(database.cmek_config) == 0])
    error_message = "A new project can't use its own key for Firestore yet, so it must not be the default."
  }
}

run "nobody_gets_the_dataset_by_accident" {
  command = apply

  assert {
    condition     = [for access in google_bigquery_dataset.claims.access : access.special_group] == ["projectOwners"]
    error_message = "By default BigQuery lets every project viewer read everything."
  }

  assert {
    condition     = google_storage_bucket.files.public_access_prevention == "enforced" && google_storage_bucket.files.uniform_bucket_level_access
    error_message = "The bucket must never be public."
  }
}

run "data_survives_a_mistake_unless_you_say_otherwise" {
  command = apply

  assert {
    condition = alltrue(concat(
      [for table in google_bigquery_table.this : table.deletion_protection],
      [for database in google_firestore_database.this : database.delete_protection_state == "DELETE_PROTECTION_ENABLED"],
      [google_storage_bucket.files.force_destroy == false],
    ))
    error_message = "Deletion protection is on by default."
  }
}

run "payouts_and_approvals_live_apart" {
  command = apply

  assert {
    condition     = output.databases == { payouts = "claims-desk-payouts", approvals = "claims-desk-approvals" }
    error_message = "Two databases, so that one account can't write both."
  }
}
