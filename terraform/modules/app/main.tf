# ---------------------------------------------------------------------------
# The Gemini Enterprise app that claims staff open, and the search index with
# the policy wordings.
#
# Terraform can't do two things here yet: add an agent, and change the
# assistant that Google puts into every app. scripts/register-agent.sh does both.
# ---------------------------------------------------------------------------

resource "google_discovery_engine_cmek_config" "this" {
  project        = var.project_id
  location       = var.app_location
  cmek_config_id = "default_cmek_config"
  kms_key        = var.kms_key
  set_default    = true
}

# Google holds on to the key for a while after the index is deleted, and until
# then refuses to remove the setting above.
resource "time_sleep" "key_release" {
  destroy_duration = var.key_release_duration

  depends_on = [google_discovery_engine_cmek_config.this]
}

# Who staff are: Google accounts, or your own identity provider. Google
# accounts need an organization with Cloud Identity or Workspace.
resource "google_discovery_engine_acl_config" "this" {
  count = var.cloud_identity || var.workforce_pool != null ? 1 : 0

  project  = var.project_id
  location = var.app_location

  idp_config {
    idp_type = var.workforce_pool == null ? "GSUITE" : "THIRD_PARTY"

    dynamic "external_idp_config" {
      for_each = var.workforce_pool[*]
      content {
        workforce_pool_name = external_idp_config.value
      }
    }
  }
}

resource "google_discovery_engine_data_store" "wordings" {
  project                     = var.project_id
  location                    = var.app_location
  data_store_id               = "${var.name_prefix}-wordings"
  display_name                = "Policy wordings"
  industry_vertical           = "GENERIC"
  content_config              = "CONTENT_REQUIRED"
  solution_types              = ["SOLUTION_TYPE_SEARCH"]
  create_advanced_site_search = false
  kms_key_name                = var.kms_key

  # Long documents are split, so an answer can point to the right section.
  document_processing_config {
    default_parsing_config {
      digital_parsing_config {}
    }
    chunking_config {
      layout_based_chunking_config {
        chunk_size                = 300
        include_ancestor_headings = true
      }
    }
  }

  depends_on = [time_sleep.key_release]
}

# In the app's multi-region: with your own key, the index only reads from there.
resource "google_storage_bucket" "wordings" {
  #checkov:skip=CKV_GCP_62:Reads and writes are in the audit logs, which the monitoring module turns on

  project                     = var.project_id
  location                    = upper(var.app_location)
  name                        = "${var.project_id}-${var.name_prefix}-wordings"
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
  for_each = fileset(var.wordings, "*.txt")

  bucket       = google_storage_bucket.wordings.name
  name         = each.key
  source       = "${var.wordings}/${each.key}"
  content_type = "text/plain"
}

resource "google_storage_bucket_iam_member" "index_reads" {
  bucket = google_storage_bucket.wordings.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:service-${var.project_number}@gcp-sa-discoveryengine.iam.gserviceaccount.com"
}

resource "google_discovery_engine_search_engine" "app" {
  project           = var.project_id
  location          = var.app_location
  collection_id     = "default_collection"
  engine_id         = "${var.name_prefix}-app"
  display_name      = var.display_name
  industry_vertical = "GENERIC"
  app_type          = "APP_TYPE_INTRANET"
  data_store_ids    = [google_discovery_engine_data_store.wordings.data_store_id]
  kms_key_name      = var.kms_key

  search_engine_config {
    search_tier                = "SEARCH_TIER_ENTERPRISE"
    search_add_ons             = ["SEARCH_ADD_ON_LLM"]
    required_subscription_tier = "SUBSCRIPTION_TIER_SEARCH_AND_ASSISTANT"
  }

  # Staff can use the agents they're given. They can't build, install or share
  # their own, because those wouldn't go through the gateway and its checks.
  features = {
    "agent-gallery"                       = "FEATURE_STATE_ON"
    "agent-marketplace"                   = "FEATURE_STATE_OFF"
    "canvas-app-builder"                  = "FEATURE_STATE_OFF"
    "disable-agent-sharing"               = "FEATURE_STATE_ON"
    "enable-end-user-sharing-with-groups" = "FEATURE_STATE_OFF"
    "mcp-apps"                            = "FEATURE_STATE_OFF"
    "no-code-agent-builder"               = "FEATURE_STATE_OFF"
    "plugins"                             = "FEATURE_STATE_OFF"
    "remote-vm"                           = "FEATURE_STATE_OFF"
    "skill-upload"                        = "FEATURE_STATE_OFF"
    "workflow-agents"                     = "FEATURE_STATE_OFF"
  }
}

resource "google_discovery_engine_search_engine_iam_member" "staff" {
  for_each = var.staff

  project       = var.project_id
  location      = var.app_location
  collection_id = "default_collection"
  engine_id     = google_discovery_engine_search_engine.app.engine_id
  role          = "roles/discoveryengine.agentspaceUser"
  member        = each.value
}
