# ---------------------------------------------------------------------------
# Which agent may call what, down to single tools. Anything without a rule is
# refused once the gateway enforces them.
# ---------------------------------------------------------------------------

locals {
  # Destination group => agents that need it.
  may_reach = {
    essentials = ["coordinator", "policy_agent", "claims_agent", "payout_agent"]
    gemini     = ["coordinator", "policy_agent", "claims_agent", "payout_agent"]
    agents     = ["coordinator"]
    records    = ["policy_agent", "claims_agent"]
    wordings   = ["policy_agent"]
  }

  payout_tools = ["get_payout_status", "request_payout"]

  # As a list in the language of the conditions: ['a', 'b']
  names = { for key, names in var.destinations : key => "[${join(", ", [for name in names : "'${name}'"])}]" }
}

resource "google_iam_project_access_policy" "agents" {
  project          = var.project_id
  location         = "global"
  access_policy_id = "${var.name_prefix}-agents"
  display_name     = "What the claims desk agents may call"

  details {
    dynamic "rules" {
      for_each = local.may_reach
      content {
        effect      = "ALLOW"
        description = "Reach ${rules.key}: ${join(", ", rules.value)}"
        principals  = [for agent in rules.value : var.principals[agent]]

        operation {
          permissions = ["iap.googleapis.com/resources.egressViaIAP"]
        }

        conditions {
          service    = "iap.googleapis.com"
          expression = "destination.is_registered == true && destination.agent_registry.endpoint.name in ${local.names[rules.key]}"
        }
      }
    }

    # An MCP client greets the server and lists its tools before it calls one.
    rules {
      effect      = "ALLOW"
      description = "Payout agent: connect to the payout tools and list them"
      principals  = [var.principals["payout_agent"]]

      operation {
        permissions = ["iap.googleapis.com/resources.egressViaIAP"]
      }

      conditions {
        service    = "iap.googleapis.com"
        expression = "destination.is_registered == true && destination.agent_registry.mcp_server.name in ${local.names["payouts"]} && destination.agent_registry.mcp_server.method != 'tools/call'"
      }
    }

    rules {
      effect      = "ALLOW"
      description = "Payout agent: use these two payout tools"
      principals  = [var.principals["payout_agent"]]

      operation {
        permissions = ["iap.googleapis.com/resources.egressViaIAP"]
      }

      conditions {
        service    = "iap.googleapis.com"
        expression = "destination.is_registered == true && destination.agent_registry.mcp_server.name in ${local.names["payouts"]} && destination.agent_registry.mcp_server.tool.name in [${join(", ", [for tool in local.payout_tools : "'${tool}'"])}]"
      }
    }

    # Refusals win over permissions, so nobody can open this by adding a rule.
    rules {
      effect      = "DENY"
      description = "The agent that reads outside documents never touches payouts"
      principals  = [var.principals["claims_agent"]]

      operation {
        permissions = ["iap.googleapis.com/resources.egressViaIAP"]
      }

      conditions {
        service    = "iap.googleapis.com"
        expression = "destination.is_registered == true && destination.agent_registry.mcp_server.name in ${local.names["payouts"]}"
      }
    }

    # The emergency stop. Unregistered destinations are closed for everyone, so this covers all.
    dynamic "rules" {
      for_each = length(var.blocked_agents) == 0 ? [] : [sort(var.blocked_agents)]
      content {
        effect      = "DENY"
        description = "Blocked on purpose: ${join(", ", rules.value)}"
        principals  = [for agent in rules.value : var.principals[agent]]

        operation {
          permissions = ["iap.googleapis.com/resources.egressViaIAP"]
        }

        conditions {
          service    = "iap.googleapis.com"
          expression = "destination.is_registered == true"
        }
      }
    }
  }
}

# New policies take a moment before they can be bound.
resource "time_sleep" "policy" {
  create_duration = var.policy_wait_duration

  depends_on = [google_iam_project_access_policy.agents]
}

resource "google_iam_projects_policy_binding" "agents" {
  project           = var.project_id
  location          = "global"
  policy_binding_id = "${var.name_prefix}-agents"
  display_name      = "Claims desk agents"
  policy_kind       = "ACCESS"
  policy            = "projects/${var.project_id}/locations/global/accessPolicies/${google_iam_project_access_policy.agents.access_policy_id}"

  target {
    resource = "//cloudresourcemanager.googleapis.com/projects/${var.project_id}"
  }

  depends_on = [time_sleep.policy]
}
