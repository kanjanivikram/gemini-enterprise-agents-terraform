# ---------------------------------------------------------------------------
# A private registry, and a policy that only lets signed images start.
# scripts/build-image.sh builds, waits for the vulnerability scan, then signs.
# ---------------------------------------------------------------------------

resource "google_artifact_registry_repository" "images" {
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name_prefix}-images"
  description   = "Images that passed the scan and got signed"
  format        = "DOCKER"
  kms_key_name  = var.kms_key
  labels        = var.labels

  # A tag can never move to another image.
  docker_config {
    immutable_tags = true
  }
}

# Builds run as an account that can read the source, write logs and push
# images. The default account for builds has no access in new projects, and far
# too much in old ones.
resource "google_service_account" "builder" {
  project      = var.project_id
  account_id   = "${substr(var.name_prefix, 0, 18)}-builder"
  display_name = "Image builds"
}

resource "google_storage_bucket" "source" {
  #checkov:skip=CKV_GCP_62:Reads and writes are in the audit logs, which the monitoring module turns on
  #checkov:skip=CKV_GCP_78:Copies of code that's in Git. They're deleted after a week

  project                     = var.project_id
  location                    = var.region
  name                        = "${var.project_id}-${var.name_prefix}-builds"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  labels                      = var.labels

  encryption {
    default_kms_key_name = var.kms_key
  }

  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "Delete"
    }
  }
}

resource "google_storage_bucket_iam_member" "builder_reads" {
  bucket = google_storage_bucket.source.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.builder.member
}

resource "google_artifact_registry_repository_iam_member" "builder_pushes" {
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.builder.member
}

resource "google_project_iam_member" "builder_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = google_service_account.builder.member
}

resource "google_container_analysis_note" "scanned" {
  project = var.project_id
  name    = "${var.name_prefix}-scanned"

  attestation_authority {
    hint {
      human_readable_name = "Images that were built, scanned and signed"
    }
  }
}

data "google_kms_crypto_key_version" "signer" {
  crypto_key = var.image_signer_key
}

resource "google_binary_authorization_attestor" "scanned" {
  project = var.project_id
  name    = "${var.name_prefix}-scanned"

  attestation_authority_note {
    note_reference = google_container_analysis_note.scanned.name

    public_keys {
      id = data.google_kms_crypto_key_version.signer.id

      pkix_public_key {
        public_key_pem      = data.google_kms_crypto_key_version.signer.public_key[0].pem
        signature_algorithm = data.google_kms_crypto_key_version.signer.public_key[0].algorithm
      }
    }
  }
}

resource "google_binary_authorization_policy" "this" {
  project                       = var.project_id
  global_policy_evaluation_mode = "ENABLE"

  default_admission_rule {
    evaluation_mode         = "REQUIRE_ATTESTATION"
    enforcement_mode        = "ENFORCED_BLOCK_AND_AUDIT_LOG"
    require_attestations_by = [google_binary_authorization_attestor.scanned.name]
  }
}
