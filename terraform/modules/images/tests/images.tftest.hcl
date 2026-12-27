mock_provider "google" {
  mock_data "google_kms_crypto_key_version" {
    defaults = {
      id         = "//cloudkms.googleapis.com/v1/projects/p/locations/l/keyRings/r/cryptoKeys/image-signer/cryptoKeyVersions/1"
      public_key = [{ pem = "PEM", algorithm = "EC_SIGN_P256_SHA256" }]
    }
  }
}

override_resource {
  target = google_service_account.builder
  values = { member = "serviceAccount:builder@acme-claims.iam.gserviceaccount.com" }
}

variables {
  project_id       = "acme-claims"
  region           = "us-central1"
  name_prefix      = "claims-desk"
  kms_key          = "projects/p/locations/l/keyRings/r/cryptoKeys/data"
  image_signer_key = "projects/p/locations/l/keyRings/r/cryptoKeys/image-signer"
}

run "unsigned_images_are_blocked" {
  command = apply

  assert {
    condition = (
      google_binary_authorization_policy.this.default_admission_rule[0].evaluation_mode == "REQUIRE_ATTESTATION" &&
      google_binary_authorization_policy.this.default_admission_rule[0].enforcement_mode == "ENFORCED_BLOCK_AND_AUDIT_LOG"
    )
    error_message = "Only signed images may start."
  }

  assert {
    condition     = google_artifact_registry_repository.images.docker_config[0].immutable_tags
    error_message = "A tag must never move to another image."
  }

  assert {
    condition     = output.signing_key_version == "projects/p/locations/l/keyRings/r/cryptoKeys/image-signer/cryptoKeyVersions/1"
    error_message = "gcloud only signs with the plain name of the key version."
  }
}

run "builds_can_only_push_images" {
  command = apply

  assert {
    condition = (
      google_project_iam_member.builder_logs.role == "roles/logging.logWriter" &&
      google_artifact_registry_repository_iam_member.builder_pushes.role == "roles/artifactregistry.writer" &&
      google_storage_bucket_iam_member.builder_reads.role == "roles/storage.objectViewer"
    )
    error_message = "Builds run code from packages, so they get nothing beyond source, logs and the registry."
  }
}
