# ---------------------------------------------------------------------------
# Rules in plain language. Before an agent's next step, a second model reads
# the conversation and the rules, and can refuse the step. Google calls this
# semantic governance.
#
# It can be wrong, so it comes on top of the other checks and replaces none.
# ---------------------------------------------------------------------------

locals {
  engine_account = "serviceAccount:service-${var.project_number}@gcp-sa-aiplatform.iam.gserviceaccount.com"
  engine_host    = one([for gateway in google_vertex_ai_semantic_governance_policy_engine.this.gateway_configs : trimsuffix(gateway.dns_record, ".")])
}

# Google sets up the engine's private address in our network and needs these
# two roles for it.
resource "google_project_iam_member" "engine" {
  for_each = toset(["roles/compute.networkAdmin", "roles/dns.admin"])

  project = var.project_id
  role    = each.key
  member  = local.engine_account
}

resource "time_sleep" "engine_roles" {
  create_duration = var.role_wait_duration

  depends_on = [google_project_iam_member.engine]
}

resource "google_vertex_ai_semantic_governance_policy_engine" "this" {
  project = var.project_id
  region  = var.region

  gateway_configs {
    name          = var.name_prefix
    network       = var.network.id
    subnetwork    = var.network.subnetwork
    dns_zone_name = var.network.rules_zone
  }

  depends_on = [time_sleep.engine_roles]
}

resource "google_network_services_authz_extension" "rules" {
  project   = var.project_id
  location  = var.region
  name      = "${var.name_prefix}-rules"
  service   = local.engine_host
  authority = local.engine_host
  timeout   = "10s"
  fail_open = false
  metadata  = var.enforce ? {} : { sgpEnforcementMode = "DRY_RUN" }
}

resource "google_network_security_authz_policy" "rules" {
  project        = var.project_id
  location       = var.region
  name           = "${var.name_prefix}-rules"
  description    = "A second model checks the agents' next step against the rules"
  policy_profile = "CONTENT_AUTHZ"
  action         = "CUSTOM"

  target {
    resources = [var.gateway]
  }

  # The model's answer says what the agent wants to do next.
  http_rules {
    to {
      operations {
        paths {
          prefix = "/"
        }
      }
    }
    when = "!request.headers['content-type'].startsWith('application/grpc') && request.path.contains(':generateContent')"
  }

  custom_provider {
    authz_extension {
      resources = [google_network_services_authz_extension.rules.id]
    }
  }
}

# Agents show up in Agent Registry a little after they're deployed.
resource "time_sleep" "registry" {
  create_duration = var.registry_wait_duration

  triggers = var.agent_names
}

data "google_agent_registry_agent" "this" {
  for_each = toset([for rule in var.rules : rule.agent])

  project  = var.project_id
  location = var.region
  filter   = "displayName=\"${time_sleep.registry.triggers[each.key]}\""
}

resource "google_vertex_ai_semantic_governance_policy" "this" {
  for_each = { for rule in var.rules : rule.name => rule }

  project                       = var.project_id
  region                        = var.region
  semantic_governance_policy_id = "${var.name_prefix}-${each.key}"
  display_name                  = each.key
  natural_language_constraint   = each.value.rule
  agent                         = data.google_agent_registry_agent.this[each.value.agent].id

  agent_response_customization {
    denial_message = each.value.message
  }

  depends_on = [google_vertex_ai_semantic_governance_policy_engine.this]
}
