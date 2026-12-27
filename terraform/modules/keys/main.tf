# ---------------------------------------------------------------------------
# Your own encryption keys. One per kind of data, so you can cut off one
# without the others. Each service may only use the key it needs.
# ---------------------------------------------------------------------------

# Key rings can't be deleted, so a second deployment needs another name.
resource "random_id" "suffix" {
  byte_length = 3
}

resource "google_kms_key_ring" "region" {
  project  = var.project_id
  location = var.region
  name     = "${var.name_prefix}-${random_id.suffix.hex}"
}

# Gemini Enterprise stores its data in a multi-region and needs a key there.
resource "google_kms_key_ring" "app" {
  project  = var.project_id
  location = var.app_location
  name     = "${var.name_prefix}-app-${random_id.suffix.hex}"
}

locals {
  # Google runs each service with an account of its own. These need the key.
  keys = {
    data = {
      ring = google_kms_key_ring.region.id
      users = {
        bigquery  = "serviceAccount:${data.google_bigquery_default_service_account.this.email}"
        storage   = "serviceAccount:${data.google_storage_project_service_account.this.email_address}"
        firestore = google_project_service_identity.this["firestore.googleapis.com"].member
        registry  = google_project_service_identity.this["artifactregistry.googleapis.com"].member
        run       = google_project_service_identity.this["run.googleapis.com"].member
      }
    }
    agents = {
      ring = google_kms_key_ring.region.id
      users = {
        platform = google_project_service_identity.this["aiplatform.googleapis.com"].member
        runtime  = "serviceAccount:service-${var.project_number}@gcp-sa-aiplatform-re.iam.gserviceaccount.com"
      }
    }
    app = {
      ring = google_kms_key_ring.app.id
      users = {
        app     = google_project_service_identity.this["discoveryengine.googleapis.com"].member
        storage = "serviceAccount:${data.google_storage_project_service_account.this.email_address}"
      }
    }
  }

  grants = merge([
    for key, settings in local.keys : {
      for user, member in settings.users : "${key}/${user}" => { key = key, member = member }
    }
  ]...)
}

data "google_bigquery_default_service_account" "this" {
  project = var.project_id
}

data "google_storage_project_service_account" "this" {
  project = var.project_id
}

resource "google_project_service_identity" "this" {
  provider = google-beta
  for_each = toset([
    "aiplatform.googleapis.com",
    "artifactregistry.googleapis.com",
    "discoveryengine.googleapis.com",
    "firestore.googleapis.com",
    "run.googleapis.com",
  ])

  project = var.project_id
  service = each.key
}

resource "google_kms_crypto_key" "this" {
  #checkov:skip=CKV_GCP_82:Destroying a key takes 30 days and can be undone until then. An alert reports it

  for_each = local.keys

  name            = each.key
  key_ring        = each.value.ring
  rotation_period = var.rotation_period
  labels          = var.labels

  version_template {
    algorithm        = "GOOGLE_SYMMETRIC_ENCRYPTION"
    protection_level = var.protection_level
  }
}

resource "google_kms_crypto_key_iam_member" "this" {
  for_each = local.grants

  crypto_key_id = google_kms_crypto_key.this[each.value.key].id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = each.value.member
}

# Signs container images. The private half never leaves the HSM.
resource "google_kms_crypto_key" "image_signer" {
  #checkov:skip=CKV_GCP_82:Destroying a key takes 30 days and can be undone until then. An alert reports it

  name     = "image-signer"
  key_ring = google_kms_key_ring.region.id
  purpose  = "ASYMMETRIC_SIGN"
  labels   = var.labels

  version_template {
    algorithm        = "EC_SIGN_P256_SHA256"
    protection_level = var.protection_level
  }
}
