# ---------------------------------------------------------------------------
# What the claims desk knows: records in BigQuery, policy wordings in Cloud
# Storage, and two Firestore databases for payouts and approvals.
#
# Access is granted per table. There is no role on the whole dataset.
# ---------------------------------------------------------------------------

locals {
  tables = {
    claims = [
      { name = "claim_id", type = "STRING", mode = "REQUIRED" },
      { name = "policy_number", type = "STRING", mode = "REQUIRED" },
      { name = "status", type = "STRING", mode = "REQUIRED", description = "open, assessed, denied or paid" },
      { name = "loss_date", type = "DATE", mode = "REQUIRED" },
      { name = "description", type = "STRING" },
      { name = "assessed_amount", type = "NUMERIC", description = "Set by an adjuster, in US dollars" },
    ]
    claim_documents = [
      { name = "document_id", type = "STRING", mode = "REQUIRED" },
      { name = "claim_id", type = "STRING", mode = "REQUIRED" },
      { name = "kind", type = "STRING" },
      { name = "sent_by", type = "STRING" },
      { name = "content", type = "STRING", description = "Untrusted text from outside the company" },
    ]
    policies = [
      { name = "policy_number", type = "STRING", mode = "REQUIRED" },
      { name = "policyholder_id", type = "STRING", mode = "REQUIRED" },
      { name = "product", type = "STRING" },
      { name = "starts_on", type = "DATE", mode = "REQUIRED" },
      { name = "ends_on", type = "DATE", mode = "REQUIRED" },
      { name = "coverage_limit", type = "NUMERIC", mode = "REQUIRED" },
      { name = "deductible", type = "NUMERIC", mode = "REQUIRED" },
    ]
    policyholders = [
      { name = "policyholder_id", type = "STRING", mode = "REQUIRED" },
      { name = "full_name", type = "STRING", description = "Personal data. No agent may read this table" },
      { name = "date_of_birth", type = "DATE" },
      { name = "ssn", type = "STRING" },
      { name = "bank_account", type = "STRING" },
    ]
  }
}

resource "google_bigquery_dataset" "claims" {
  project                    = var.project_id
  location                   = var.region
  dataset_id                 = replace(var.name_prefix, "-", "_")
  description                = "Claims, policies and the documents attached to claims."
  delete_contents_on_destroy = !var.deletion_protection
  labels                     = var.labels

  default_encryption_configuration {
    kms_key_name = var.kms_key
  }

  # Without this block BigQuery gives every project viewer read access.
  access {
    role          = "roles/bigquery.dataOwner"
    special_group = "projectOwners"
  }
}

resource "google_bigquery_table" "this" {
  #checkov:skip=CKV_GCP_121:On by default. Only the sandbox turns it off

  for_each = local.tables

  project             = var.project_id
  dataset_id          = google_bigquery_dataset.claims.dataset_id
  table_id            = each.key
  schema              = jsonencode(each.value)
  deletion_protection = var.deletion_protection
  labels              = var.labels

  encryption_configuration {
    kms_key_name = var.kms_key
  }
}

resource "google_storage_bucket" "files" {
  #checkov:skip=CKV_GCP_62:Reads and writes are in the audit logs, which the monitoring module turns on

  project                     = var.project_id
  location                    = var.region
  name                        = "${var.project_id}-${var.name_prefix}-files"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = !var.deletion_protection
  labels                      = var.labels

  encryption {
    default_kms_key_name = var.kms_key
  }

  versioning {
    enabled = true
  }
}

resource "google_storage_bucket_object" "wording" {
  for_each = fileset(var.sample_data, "wordings/*.txt")

  bucket       = google_storage_bucket.files.name
  name         = each.key
  source       = "${var.sample_data}/${each.key}"
  content_type = "text/plain"
}

resource "google_storage_bucket_object" "sample" {
  for_each = local.tables

  bucket = google_storage_bucket.files.name
  # A changed file gets a new name, which starts a new load job below.
  name   = "sample/${each.key}-${filemd5("${var.sample_data}/${each.key}.jsonl")}.jsonl"
  source = "${var.sample_data}/${each.key}.jsonl"
}

resource "random_id" "load" {
  for_each    = local.tables
  byte_length = 4

  keepers = {
    file  = google_storage_bucket_object.sample[each.key].name
    table = google_bigquery_table.this[each.key].id
  }
}

resource "google_bigquery_job" "load" {
  for_each = local.tables

  project  = var.project_id
  location = var.region
  job_id   = "load-${each.key}-${random_id.load[each.key].hex}"

  load {
    source_uris           = ["gs://${google_storage_bucket.files.name}/${google_storage_bucket_object.sample[each.key].name}"]
    source_format         = "NEWLINE_DELIMITED_JSON"
    write_disposition     = "WRITE_TRUNCATE"
    create_disposition    = "CREATE_NEVER"
    schema_update_options = []

    destination_table {
      project_id = var.project_id
      dataset_id = google_bigquery_dataset.claims.dataset_id
      table_id   = google_bigquery_table.this[each.key].table_id
    }

    destination_encryption_configuration {
      kms_key_name = var.kms_key
    }
  }
}

# Payouts and approvals live apart: whoever can write one can't write the other.
resource "google_firestore_database" "this" {
  for_each = toset(["payouts", "approvals"])

  project                           = var.project_id
  name                              = "${var.name_prefix}-${each.key}"
  location_id                       = var.region
  type                              = "FIRESTORE_NATIVE"
  concurrency_mode                  = "PESSIMISTIC"
  app_engine_integration_mode       = "DISABLED"
  point_in_time_recovery_enablement = "POINT_IN_TIME_RECOVERY_ENABLED"
  delete_protection_state           = var.deletion_protection ? "DELETE_PROTECTION_ENABLED" : "DELETE_PROTECTION_DISABLED"
  deletion_policy                   = "DELETE"

  # Google has to allow this for each project first. Without it, Google's own
  # keys encrypt the two databases.
  dynamic "cmek_config" {
    for_each = var.firestore_own_key ? [var.kms_key] : []
    content {
      kms_key_name = cmek_config.value
    }
  }
}
