mock_provider "google" {
  mock_data "google_kms_crypto_key_version" {
    defaults = {
      id         = "projects/p/locations/l/keyRings/r/cryptoKeys/image-signer/cryptoKeyVersions/1"
      public_key = [{ pem = "PEM", algorithm = "EC_SIGN_P256_SHA256" }]
    }
  }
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
}
