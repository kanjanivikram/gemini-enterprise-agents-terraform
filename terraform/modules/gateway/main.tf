# ---------------------------------------------------------------------------
# Agent Gateway: everything the agents send goes through here.
#
#   1. Is the destination in Agent Registry?
#   2. May this agent call it, and this tool? (access policies, checked by IAP)
#   3. Is the content safe? (Model Armor)
#
# Who may call what is in the access-rules module.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Agent Registry: the destinations that exist. Being listed isn't permission.
#
# They're grouped by who needs them, so a rule can open one group for one
# agent. Hosts have to match exactly.
# ---------------------------------------------------------------------------

locals {
  endpoints = {
    essentials = {
      title = "Google APIs every agent needs"
      hosts = [
        "cloudresourcemanager.googleapis.com",
        "cloudtrace.googleapis.com",
        "logging.googleapis.com",
        "monitoring.googleapis.com",
        "telemetry.googleapis.com",
        "modelarmor.${var.region}.rep.googleapis.com",
      ]
    }
    gemini = {
      title = "Gemini models"
      hosts = ["aiplatform.${var.model_location}.rep.googleapis.com"]
    }
    agents = {
      title = "The other agents and chat sessions"
      hosts = ["${var.region}-aiplatform.googleapis.com"]
    }
    records = {
      title = "BigQuery"
      hosts = ["bigquery.googleapis.com"]
    }
    wordings = {
      title = "Search in the policy wordings"
      hosts = ["${var.app_location}-discoveryengine.googleapis.com"]
    }
  }
}

resource "google_agent_registry_service" "endpoint" {
  for_each = local.endpoints

  project      = var.project_id
  location     = var.region
  service_id   = "${var.name_prefix}-${each.key}"
  display_name = each.value.title

  endpoint_spec {
    type = "NO_SPEC"
  }

  dynamic "interfaces" {
    for_each = each.value.hosts
    content {
      url              = "https://${interfaces.value}"
      protocol_binding = "HTTP_JSON"
    }
  }
}

# The gateway knows the tools by name, so a rule can allow one and not the other.
resource "google_agent_registry_service" "payouts" {
  project      = var.project_id
  location     = var.region
  service_id   = "${var.name_prefix}-payouts"
  display_name = "Payout tools"
  description  = "Requests claim payouts and shows their status"

  interfaces {
    url              = "${var.payouts_url}/mcp"
    protocol_binding = "JSONRPC"
  }

  mcp_server_spec {
    type    = "TOOL_SPEC"
    content = file("${path.module}/payout-tools.json")
  }
}

# ---------------------------------------------------------------------------
# The gateway
# ---------------------------------------------------------------------------

resource "google_project_service_identity" "gateway" {
  provider = google-beta

  project = var.project_id
  service = "networkservices.googleapis.com"
}

# Roles from Google's setup guide for a gateway in your own network.
resource "google_project_iam_member" "gateway" {
  for_each = var.private_network ? toset([
    "roles/agentgateway.serviceAgent",
    "roles/compute.networkViewer",
    "roles/dns.peer",
    "roles/dns.reader",
  ]) : toset(["roles/agentgateway.serviceAgent"])

  project = var.project_id
  role    = each.key
  member  = "serviceAccount:service-${var.project_number}@gcp-sa-agentgateway.iam.gserviceaccount.com"

  depends_on = [google_project_service_identity.gateway]
}

# Agent Platform attaches the agents to the gateway. Google gives it access by
# itself, but only after the first agent has already failed.
resource "google_project_iam_custom_role" "use_gateway" {
  project     = var.project_id
  role_id     = "${replace(var.name_prefix, "-", "_")}_use_gateway"
  title       = "Use the agent gateway"
  description = "Attach agents to an Agent Gateway"
  permissions = ["networkservices.agentGateways.get", "networkservices.agentGateways.use"]
}

resource "google_project_iam_member" "platform_uses_gateway" {
  project = var.project_id
  role    = google_project_iam_custom_role.use_gateway.id
  member  = "serviceAccount:service-${var.project_number}@gcp-sa-aiplatform.iam.gserviceaccount.com"
}

# Google asks for at least 150 seconds between the roles and the gateway.
resource "time_sleep" "gateway_roles" {
  create_duration = var.role_wait_duration

  depends_on = [
    google_project_iam_member.gateway,
    google_project_iam_member.platform_uses_gateway,
  ]
}

resource "google_network_services_agent_connectivity_template" "private" {
  count = var.private_network ? 1 : 0

  project                        = var.project_id
  location                       = var.region
  agent_connectivity_template_id = "${var.name_prefix}-private"
  description                    = "Sends all agent traffic into our own network"
  access_path                    = "AGENT_TO_ANYWHERE"
  deployment_model               = "CENTRALIZED"
  labels                         = var.labels

  egress_network_config {
    vpc_egress         = "ALL_TRAFFIC"
    network_attachment = google_compute_network_attachment.gateway[0].id

    dns_peering_config {
      domains        = ["googleapis.com.", "run.app.", google_dns_managed_zone.rules[0].dns_name]
      target_network = google_compute_network.agents[0].id
    }
  }

  depends_on = [
    google_dns_record_set.google_wildcard,
    google_dns_record_set.regional,
    time_sleep.gateway_roles,
  ]
}

resource "google_network_services_agent_gateway" "this" {
  project     = var.project_id
  location    = var.region
  name        = "${var.name_prefix}-gateway"
  description = "Everything the claims desk agents send"
  labels      = var.labels
  registries  = ["//agentregistry.googleapis.com/projects/${var.project_id}/locations/${var.region}"]

  # Can't be added later, so the gateway is replaced when it changes.
  agent_connectivity_template = var.private_network ? "projects/${var.project_number}/locations/${var.region}/agentConnectivityTemplates/${google_network_services_agent_connectivity_template.private[0].agent_connectivity_template_id}" : null

  google_managed {
    governed_access_path = "AGENT_TO_ANYWHERE"
  }

  lifecycle {
    replace_triggered_by = [terraform_data.network_mode]
  }

  depends_on = [
    google_agent_registry_service.endpoint,
    google_agent_registry_service.payouts,
    time_sleep.gateway_roles,
  ]
}

resource "terraform_data" "network_mode" {
  input = var.private_network
}

# ---------------------------------------------------------------------------
# Check 1 and 2: Identity-Aware Proxy looks up the access policies. In dry run
# it only logs what it would have refused.
# ---------------------------------------------------------------------------

resource "google_network_services_authz_extension" "access" {
  project   = var.project_id
  location  = var.region
  name      = "${var.name_prefix}-access"
  service   = "iap.googleapis.com"
  timeout   = "1s"
  fail_open = false

  metadata = {
    iapPolicyVersion   = "V2"
    iamEnforcementMode = var.enforce ? "ENFORCED" : "DRY_RUN"
  }
}

resource "google_network_security_authz_policy" "access" {
  project        = var.project_id
  location       = var.region
  name           = "${var.name_prefix}-access"
  description    = "Which agent may call what"
  policy_profile = "REQUEST_AUTHZ"
  action         = "CUSTOM"

  target {
    resources = [google_network_services_agent_gateway.this.id]
  }

  custom_provider {
    authz_extension {
      resources = [google_network_services_authz_extension.access.id]
    }
  }
}

# ---------------------------------------------------------------------------
# Check 3: Model Armor reads the content of the calls.
# ---------------------------------------------------------------------------

resource "google_project_iam_member" "screening" {
  for_each = toset([
    "roles/modelarmor.calloutUser",
    "roles/modelarmor.user",
    "roles/serviceusage.serviceUsageConsumer",
  ])

  project = var.project_id
  role    = each.key
  member  = "serviceAccount:service-${var.project_number}@gcp-sa-dep.iam.gserviceaccount.com"

  depends_on = [google_project_service_identity.gateway]
}

resource "google_network_services_authz_extension" "screening" {
  project   = var.project_id
  location  = var.region
  name      = "${var.name_prefix}-screening"
  service   = "modelarmor.${var.region}.rep.googleapis.com"
  timeout   = "1s"
  fail_open = false

  metadata = {
    model_armor_settings = jsonencode([{
      request_template_id  = var.templates.prompts
      response_template_id = var.templates.prompts
    }])
  }

  depends_on = [google_project_iam_member.screening]
}

resource "google_network_security_authz_policy" "screening" {
  project        = var.project_id
  location       = var.region
  name           = "${var.name_prefix}-screening"
  description    = "Screens what goes to the payout tools and what comes back"
  policy_profile = "CONTENT_AUTHZ"
  action         = "CUSTOM"

  target {
    resources = [google_network_services_agent_gateway.this.id]
  }

  # Calls to Google APIs carry telemetry and database rows, and the agents
  # screen those themselves. Here it's about the calls that can move money.
  http_rules {
    to {
      operations {
        hosts {
          exact = trimprefix(var.payouts_url, "https://")
        }
      }
    }
  }

  custom_provider {
    authz_extension {
      resources = [google_network_services_authz_extension.screening.id]
    }
  }

  # The gateway only takes one change at a time.
  depends_on = [google_network_security_authz_policy.access]
}
