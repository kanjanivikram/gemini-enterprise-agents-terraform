# ---------------------------------------------------------------------------
# The payout service. Two Cloud Run services from one signed image:
#
#   tools      What the payout agent calls. Checks the rules, stores requests.
#   approvals  Where people decide, behind Identity-Aware Proxy.
#
# Each runs as its own account. The tool server can read approvals but not
# write them, so it can't approve its own requests.
# ---------------------------------------------------------------------------

locals {
  tools_host         = "${var.name_prefix}-tools-${var.project_number}.${var.region}.run.app"
  approvals_name     = "${var.name_prefix}-approvals"
  approvals_audience = "/projects/${var.project_number}/locations/${var.region}/services/${local.approvals_name}"

  shared_settings = {
    GOOGLE_CLOUD_PROJECT   = var.project_id
    PAYOUTS_DATABASE       = var.databases["payouts"]
    APPROVALS_DATABASE     = var.databases["approvals"]
    AUTO_APPROVE_LIMIT_USD = tostring(var.auto_approve_limit_usd)
  }

  # Which account may do what in which database.
  database_access = {
    tools-writes-payouts      = { account = "tools", role = "roles/datastore.user", database = "payouts" }
    tools-reads-approvals     = { account = "tools", role = "roles/datastore.viewer", database = "approvals" }
    approvals-reads-payouts   = { account = "approvals", role = "roles/datastore.viewer", database = "payouts" }
    approvals-write-approvals = { account = "approvals", role = "roles/datastore.user", database = "approvals" }
  }
}

resource "google_service_account" "this" {
  for_each = {
    tools     = "Payout tool server"
    approvals = "Payout approval page"
  }

  project      = var.project_id
  account_id   = "${substr(var.name_prefix, 0, 18)}-${each.key}"
  display_name = each.value
}

resource "google_project_iam_member" "database" {
  for_each = local.database_access

  project = var.project_id
  role    = each.value.role
  member  = google_service_account.this[each.value.account].member

  condition {
    title      = "only-${each.value.database}"
    expression = "resource.name == \"projects/${var.project_id}/databases/${var.databases[each.value.database]}\""
  }
}

resource "google_bigquery_table_iam_member" "tools" {
  for_each = toset(["claims", "policies"])

  project    = var.project_id
  dataset_id = var.dataset_id
  table_id   = each.key
  role       = "roles/bigquery.dataViewer"
  member     = google_service_account.this["tools"].member
}

resource "google_project_iam_member" "tools_queries" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = google_service_account.this["tools"].member
}

resource "google_cloud_run_v2_service" "tools" {
  project             = var.project_id
  location            = var.region
  name                = "${var.name_prefix}-tools"
  description         = "Payout tools for the payout agent"
  deletion_protection = var.deletion_protection
  labels              = var.labels

  # Reachable from the project's own network only, which is where Agent Gateway
  # sends the agents' calls from. Either way, only the payout agent gets in.
  ingress = var.private_network ? "INGRESS_TRAFFIC_INTERNAL_ONLY" : "INGRESS_TRAFFIC_ALL"

  binary_authorization {
    use_default = true
  }

  template {
    service_account                  = google_service_account.this["tools"].email
    encryption_key                   = var.kms_key
    max_instance_request_concurrency = 40
    timeout                          = "30s"
    labels                           = var.labels

    scaling {
      min_instance_count = 0
      max_instance_count = 5
    }

    containers {
      image = var.image

      resources {
        limits            = { cpu = "1", memory = "512Mi" }
        startup_cpu_boost = true
      }

      startup_probe {
        http_get {
          path = "/healthz"
        }
      }

      dynamic "env" {
        for_each = merge(local.shared_settings, {
          APP            = "tools"
          ALLOWED_HOSTS  = local.tools_host
          CLAIMS_DATASET = "${var.project_id}.${var.dataset_id}"
          DAILY_CAP_USD  = tostring(var.daily_cap_usd)
        })
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }

  depends_on = [google_project_iam_member.database]
}

resource "google_cloud_run_v2_service" "approvals" {
  provider = google-beta

  project             = var.project_id
  location            = var.region
  name                = local.approvals_name
  description         = "Where people approve payouts"
  deletion_protection = var.deletion_protection
  labels              = var.labels
  ingress             = "INGRESS_TRAFFIC_ALL"
  iap_enabled         = true

  binary_authorization {
    use_default = true
  }

  template {
    service_account                  = google_service_account.this["approvals"].email
    encryption_key                   = var.kms_key
    max_instance_request_concurrency = 40
    timeout                          = "30s"
    labels                           = var.labels

    scaling {
      min_instance_count = 0
      max_instance_count = 2
    }

    containers {
      image = var.image

      resources {
        limits            = { cpu = "1", memory = "512Mi" }
        startup_cpu_boost = true
      }

      startup_probe {
        http_get {
          path = "/healthz"
        }
      }

      dynamic "env" {
        for_each = merge(local.shared_settings, {
          APP          = "approvals"
          IAP_AUDIENCE = local.approvals_audience
        })
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }

  depends_on = [google_project_iam_member.database]
}

# Identity-Aware Proxy signs people in, then calls the page with its own account.
resource "google_project_service_identity" "iap" {
  provider = google-beta

  project = var.project_id
  service = "iap.googleapis.com"
}

resource "google_cloud_run_v2_service_iam_member" "iap" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.approvals.name
  role     = "roles/run.invoker"
  member   = google_project_service_identity.iap.member
}

resource "google_iap_web_cloud_run_service_iam_member" "approvers" {
  for_each = toset(var.approvers)

  project                = var.project_id
  location               = var.region
  cloud_run_service_name = google_cloud_run_v2_service.approvals.name
  role                   = "roles/iap.httpsResourceAccessor"
  member                 = each.key
}
