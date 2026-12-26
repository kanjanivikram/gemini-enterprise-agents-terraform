# ---------------------------------------------------------------------------
# The Gemini Enterprise app that claims staff open, and the search index with
# the policy wordings.
#
# Terraform can't add an agent to the app yet, so scripts/register-agent.sh
# does that.
# ---------------------------------------------------------------------------

resource "google_discovery_engine_cmek_config" "this" {
  project        = var.project_id
  location       = var.app_location
  cmek_config_id = "default_cmek_config"
  kms_key        = var.kms_key
  set_default    = true
}

# Who staff are: Google accounts, or your own identity provider.
resource "google_discovery_engine_acl_config" "this" {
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

  depends_on = [google_discovery_engine_cmek_config.this]
}

resource "google_storage_bucket_iam_member" "index_reads" {
  bucket = var.files_bucket
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:service-${var.project_number}@gcp-sa-discoveryengine.iam.gserviceaccount.com"
}

resource "google_discovery_engine_document_import" "wordings" {
  project             = var.project_id
  location            = var.app_location
  data_store_id       = google_discovery_engine_data_store.wordings.data_store_id
  branch_id           = "default_branch"
  import_id           = "wordings"
  reconciliation_mode = "FULL"
  deletion_policy     = "FORCE"

  gcs_source {
    input_uris  = [var.wordings_uri]
    data_schema = "content"
  }

  depends_on = [google_storage_bucket_iam_member.index_reads]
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

  # Staff can use the agents they're given. They can't build or share their
  # own, because those wouldn't go through the gateway and its checks.
  features = {
    "agent-gallery"                        = "FEATURE_STATE_ON"
    "agent-sharing-without-admin-approval" = "FEATURE_STATE_OFF"
    "disable-agent-sharing"                = "FEATURE_STATE_ON"
    "enable-end-user-sharing-with-groups"  = "FEATURE_STATE_OFF"
    "no-code-agent-builder"                = "FEATURE_STATE_OFF"
    "workflow-agents"                      = "FEATURE_STATE_OFF"
  }
}

# Google's own assistant in the app. This screening doesn't reach the claims
# desk agents, which do their own.
resource "google_discovery_engine_assistant" "default" {
  project            = var.project_id
  location           = var.app_location
  collection_id      = "default_collection"
  engine_id          = google_discovery_engine_search_engine.app.engine_id
  assistant_id       = "default_assistant"
  display_name       = "Assistant"
  web_grounding_type = "WEB_GROUNDING_TYPE_DISABLED"

  customer_policy {
    model_armor_config {
      user_prompt_template = var.app_templates.prompts
      response_template    = var.app_templates.answers
      failure_mode         = "FAIL_CLOSED"
    }
  }
}

resource "google_discovery_engine_search_engine_iam_member" "staff" {
  for_each = toset(var.staff)

  project       = var.project_id
  location      = var.app_location
  collection_id = "default_collection"
  engine_id     = google_discovery_engine_search_engine.app.engine_id
  role          = "roles/discoveryengine.agentspaceUser"
  member        = each.key
}
