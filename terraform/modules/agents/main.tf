# ---------------------------------------------------------------------------
# The four agents. Each one is its own Agent Runtime deployment, because that
# is what Google gives an identity to. Roles go to that identity, on the
# narrowest thing that works: one table, one service, one other agent.
# ---------------------------------------------------------------------------

locals {
  specialists = {
    policy_agent = {
      title = "Policy agent"
      about = "What a policy covers. Reads policy records and policy wordings."
      env = {
        DATA_PROJECT   = var.project_id
        CLAIMS_DATASET = var.dataset
        SEARCH_ENGINE  = var.search_engine
      }
    }
    claims_agent = {
      title = "Claims agent"
      about = "What happened. The only agent that reads documents from outside the company."
      env = {
        DATA_PROJECT   = var.project_id
        CLAIMS_DATASET = var.dataset
      }
    }
    payout_agent = {
      title = "Payout agent"
      about = "Requests payouts. Never sees a document."
      env   = { PAYOUTS_URL = var.payouts_url }
    }
  }

  common_env = {
    MODEL           = var.model
    MODEL_LOCATION  = var.model_location
    PROMPT_TEMPLATE = var.templates.prompts
    ANSWER_TEMPLATE = var.templates.answers

    # Traces show which agent used which tool and how long it took. What was
    # said stays out of them unless you ask for it.
    GOOGLE_CLOUD_AGENT_ENGINE_ENABLE_TELEMETRY         = "true"
    OTEL_SEMCONV_STABILITY_OPT_IN                      = "gen_ai_latest_experimental"
    OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT = var.log_contents ? "SPAN_AND_EVENT" : "NO_CONTENT"
    ADK_CAPTURE_MESSAGE_CONTENT_IN_SPANS               = tostring(var.log_contents)

    # The gateway ends the agents' TLS connections to read the calls, so tokens
    # can't be tied to the agent's own certificate.
    GOOGLE_API_PREVENT_AGENT_TOKEN_SHARING_FOR_GCP_SERVICES = "false"
    GOOGLE_API_USE_CLIENT_CERTIFICATE                       = "false"
    GOOGLE_API_USE_MTLS_ENDPOINT                            = "never"
  }

  # Tables each agent may read. Nobody gets policyholders.
  tables = {
    policy_agent = ["policies"]
    claims_agent = ["claims", "claim_documents"]
  }

  # Google names an agent principal://…, and the provider returns the part after it.
  principals = merge(
    { for name, agent in google_vertex_ai_reasoning_engine.specialist : name => "principal://${agent.spec[0].effective_identity}" },
    { coordinator = "principal://${google_vertex_ai_reasoning_engine.coordinator.spec[0].effective_identity}" },
  )
  all_agents = "principalSet://agents.global.org-${var.organization_id}.system.id.goog/attribute.platformContainer/aiplatform/projects/${var.project_number}"
}

# The source code, packed the same way on every computer.
data "archive_file" "source" {
  type             = "tar.gz"
  source_dir       = var.source_dir
  output_path      = "${path.root}/.build/agents.tar.gz"
  output_file_mode = "0644"
  excludes = [
    "**/__pycache__/**",
    ".pytest_cache/**",
    ".ruff_cache/**",
    ".venv/**",
    "pyproject.toml",
    "tests/**",
  ]
}

resource "google_vertex_ai_reasoning_engine" "specialist" {
  provider = google-beta
  for_each = local.specialists

  project         = var.project_id
  region          = var.region
  display_name    = "${var.name_prefix}-${replace(each.key, "_", "-")}"
  description     = each.value.about
  labels          = var.labels
  deletion_policy = "FORCE"

  encryption_spec {
    kms_key_name = var.kms_key
  }

  spec {
    agent_framework = "google-adk"
    identity_type   = "AGENT_IDENTITY"

    source_code_spec {
      inline_source {
        source_archive = filebase64(data.archive_file.source.output_path)
      }
      image_spec {
        build_args = { AGENT = each.key }
      }
    }

    deployment_spec {
      min_instances         = var.min_instances
      max_instances         = var.max_instances
      container_concurrency = 5
      resource_limits       = { cpu = "1", memory = "2Gi" }

      agent_gateway_config {
        agent_to_anywhere_config {
          agent_gateway = var.gateway
        }
      }

      dynamic "env" {
        for_each = merge(local.common_env, each.value.env)
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }

  # An agent that can't be screened or can't log would fail its first request.
  depends_on = [
    google_project_iam_member.all_agents,
    google_project_iam_member.use_gemini,
  ]
}

resource "google_vertex_ai_reasoning_engine" "coordinator" {
  provider = google-beta

  project         = var.project_id
  region          = var.region
  display_name    = "${var.name_prefix}-coordinator"
  description     = "Talks to claims staff and hands work to the other agents."
  labels          = var.labels
  deletion_policy = "FORCE"

  encryption_spec {
    kms_key_name = var.kms_key
  }

  spec {
    agent_framework = "google-adk"
    identity_type   = "AGENT_IDENTITY"
    class_methods   = file("${path.module}/coordinator-methods.json")

    source_code_spec {
      inline_source {
        source_archive = filebase64(data.archive_file.source.output_path)
      }
      image_spec {
        build_args = { AGENT = "coordinator" }
      }
    }

    deployment_spec {
      min_instances         = var.min_instances
      max_instances         = var.max_instances
      container_concurrency = 5
      resource_limits       = { cpu = "1", memory = "2Gi" }

      agent_gateway_config {
        agent_to_anywhere_config {
          agent_gateway = var.gateway
        }
      }

      dynamic "env" {
        for_each = merge(local.common_env, {
          for name, agent in google_vertex_ai_reasoning_engine.specialist : upper(name) => agent.name
        })
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }

  # An agent that can't be screened or can't log would fail its first request.
  depends_on = [
    google_project_iam_member.all_agents,
    google_project_iam_member.use_gemini,
  ]
}

# ---------------------------------------------------------------------------
# What every agent may do: be billed to this project, log, and get screened
# ---------------------------------------------------------------------------

resource "google_project_iam_member" "all_agents" {
  for_each = toset([
    "roles/browser",
    "roles/cloudtrace.agent",
    "roles/logging.logWriter",
    "roles/modelarmor.user",
    "roles/monitoring.metricWriter",
    "roles/serviceusage.serviceUsageConsumer",
    "roles/telemetry.writer",
  ])

  project = var.project_id
  role    = each.key
  member  = local.all_agents
}

# The usual role for this, Vertex AI User, could also change or delete agents.
resource "google_project_iam_custom_role" "use_gemini" {
  project     = var.project_id
  role_id     = "${replace(var.name_prefix, "-", "_")}_use_gemini"
  title       = "Use Gemini models"
  description = "Send prompts to a model, and nothing else in Vertex AI"
  permissions = ["aiplatform.endpoints.predict"]
}

resource "google_project_iam_member" "use_gemini" {
  project = var.project_id
  role    = google_project_iam_custom_role.use_gemini.id
  member  = local.all_agents
}

# ---------------------------------------------------------------------------
# What single agents may do
# ---------------------------------------------------------------------------

resource "google_project_iam_custom_role" "ask_agent" {
  project     = var.project_id
  role_id     = "${replace(var.name_prefix, "-", "_")}_ask_agent"
  title       = "Ask an agent"
  description = "Send a question to one agent"
  permissions = ["aiplatform.reasoningEngines.get", "aiplatform.reasoningEngines.query"]
}

# This is the boundary between agents. The gateway can't be: it matches web
# addresses, and one agent has several.
resource "google_vertex_ai_reasoning_engine_iam_member" "coordinator_asks" {
  provider = google-beta
  for_each = google_vertex_ai_reasoning_engine.specialist

  project          = var.project_id
  region           = var.region
  reasoning_engine = each.value.name
  role             = google_project_iam_custom_role.ask_agent.id
  member           = local.principals["coordinator"]
}

resource "google_bigquery_table_iam_member" "reads" {
  for_each = merge([
    for agent, tables in local.tables : { for table in tables : "${agent}/${table}" => { agent = agent, table = table } }
  ]...)

  project    = var.project_id
  dataset_id = var.dataset_id
  table_id   = each.value.table
  role       = "roles/bigquery.dataViewer"
  member     = local.principals[each.value.agent]
}

resource "google_project_iam_member" "queries" {
  for_each = local.tables

  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = local.principals[each.key]
}

resource "google_project_iam_custom_role" "search_wordings" {
  project     = var.project_id
  role_id     = "${replace(var.name_prefix, "-", "_")}_search_wordings"
  title       = "Search policy wordings"
  description = "Search the index, without seeing or changing its settings"
  permissions = ["discoveryengine.servingConfigs.search"]
}

resource "google_project_iam_member" "search_wordings" {
  project = var.project_id
  role    = google_project_iam_custom_role.search_wordings.id
  member  = local.principals["policy_agent"]
}

resource "google_cloud_run_v2_service_iam_member" "payouts" {
  project  = var.project_id
  location = var.region
  name     = var.payouts_service
  role     = "roles/run.invoker"
  member   = local.principals["payout_agent"]
}

# The Gemini Enterprise app may talk to the coordinator, and to no other agent.
resource "google_vertex_ai_reasoning_engine_iam_member" "app_asks" {
  provider = google-beta

  project          = var.project_id
  region           = var.region
  reasoning_engine = google_vertex_ai_reasoning_engine.coordinator.name
  role             = google_project_iam_custom_role.ask_agent.id
  member           = "serviceAccount:service-${var.project_number}@gcp-sa-discoveryengine.iam.gserviceaccount.com"
}
