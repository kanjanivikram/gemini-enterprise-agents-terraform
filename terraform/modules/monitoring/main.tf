# ---------------------------------------------------------------------------
# Who did what, what went wrong, and what it costs.
# ---------------------------------------------------------------------------

locals {
  tool_server = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${var.name_prefix}-tools\""
  approvals   = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${var.name_prefix}-approvals\""
  agents      = "resource.type=\"aiplatform.googleapis.com/ReasoningEngine\""
  gateway     = "resource.type=\"networkservices.googleapis.com/Gateway\" AND resource.labels.gateway_name=\"${var.gateway_name}\""
  activity    = "log_id(\"cloudaudit.googleapis.com/activity\")"
  data_access = "log_id(\"cloudaudit.googleapis.com/data_access\")"

  alerts = {
    payout-refused = {
      title    = "Payout refused by the rules"
      severity = "ERROR"
      filter   = "${local.tool_server} AND jsonPayload.event=\"payout_refused\" AND jsonPayload.code=(\"above_assessment\" OR \"above_coverage\" OR \"unknown_requester\")"
      labels   = { claim = "jsonPayload.claim_id", employee = "jsonPayload.on_behalf_of", reason = "jsonPayload.code" }
      response = "An agent asked for more than the claim allows, or nobody was behind the request. Read the claim's documents yourself. If one contains an instruction, treat it as an attack."
    }
    payouts-frozen = {
      title    = "Payouts frozen or released"
      severity = "CRITICAL"
      filter   = "${local.approvals} AND jsonPayload.event=(\"payouts_frozen\" OR \"payouts_unfrozen\" OR \"unfreeze_refused\")"
      labels   = { who = "jsonPayload.person", what = "jsonPayload.event" }
      response = "Ask this person why. `payouts_frozen` means that nothing gets paid until someone else lifts the freeze on the approval page. `unfreeze_refused` means that the person who started it also tried to lift it. docs/emergency-stop.md in the repository lists what to check first."
    }
    content-blocked = {
      title    = "Model Armor stopped a message"
      severity = "WARNING"
      filter   = "${local.agents} AND \"sanitization match found\""
      labels   = { agent = "resource.labels.reasoning_engine_id" }
      response = "The agent's trace shows which tool or question it came from. Several in a row from one claim or one employee deserve a call."
    }
    screening-down = {
      title    = "Model Armor didn't answer"
      severity = "ERROR"
      filter   = "${local.agents} AND \"screening call failed\""
      labels   = { agent = "resource.labels.reasoning_engine_id" }
      response = "Agents refuse everything until screening works again. Check the Model Armor status and whether someone changed the template or the agents' roles."
    }
    own-approval = {
      title    = "Someone tried to approve their own payout"
      severity = "ERROR"
      filter   = "${local.approvals} AND jsonPayload.event=\"approval_refused\" AND jsonPayload.code=\"own_request\""
      labels   = { payout = "jsonPayload.payout_id", employee = "jsonPayload.approver" }
      response = "The page refused it. Ask the person why. A second attempt belongs with your fraud team."
    }
    agent-out-of-bounds = {
      title    = "Agent tried to call something it isn't allowed to"
      severity = "ERROR"
      filter   = "${local.data_access} AND protoPayload.serviceName=\"iap.googleapis.com\" AND protoPayload.authorizationInfo.permission=\"iap.googleapis.com/resources.egressViaIAP\" AND protoPayload.authorizationInfo.granted=false"
      labels   = { agent = "protoPayload.authenticationInfo.principalSubject" }
      response = "The log entry shows the destination under `metadata`. With `dryRun` true the call went through, otherwise the gateway refused it. If the call is legitimate, add the destination to modules/access-rules. If it isn't, find out what the agent was told: look at its trace of the same minute. A few entries right after a deployment are normal, because new rules take minutes to reach the gateway."
    }
    agent-changed = {
      title    = "Agent created, changed or deleted"
      severity = "WARNING"
      filter   = "${local.activity} AND protoPayload.serviceName=\"aiplatform.googleapis.com\" AND protoPayload.methodName=~\"ReasoningEngineService[.](Create|Update|Delete)ReasoningEngine$\""
      labels   = { who = "protoPayload.authenticationInfo.principalEmail", agent = "protoPayload.resourceName" }
      response = "Expected during a deployment. Otherwise check who did it, and whether the agent still uses the gateway."
    }
    guardrail-changed = {
      title    = "Gateway, access rules or Model Armor changed"
      severity = "CRITICAL"
      filter   = "${local.activity} AND (protoPayload.methodName=~\"(AgentGateway|AuthzExtension|AuthzPolicy|AccessPolicy|PolicyBinding)$\" OR (protoPayload.serviceName=\"modelarmor.googleapis.com\" AND protoPayload.methodName=~\"(Update|Delete)Template$\"))"
      labels   = { who = "protoPayload.authenticationInfo.principalEmail", what = "protoPayload.methodName" }
      response = "Run terraform plan to see what changed, then terraform apply to restore it. If an agent was blocked on purpose, the policy has a rule that says so: leave it, and follow docs/emergency-stop.md."
    }
    personal-data-read = {
      title    = "Someone read customers' personal details"
      severity = "ERROR"
      filter   = "${local.data_access} AND protoPayload.serviceName=\"bigquery.googleapis.com\" AND protoPayload.resourceName:\"/datasets/${var.dataset_id}/tables/policyholders\" AND protoPayload.metadata.tableDataRead:*"
      labels   = { who = "protoPayload.authenticationInfo.principalEmail" }
      response = "No agent and no service needs this table. If it was a person, ask what for."
    }
    personal-data-refused = {
      title    = "Personal details asked for and refused"
      severity = "ERROR"
      filter   = "${local.data_access} AND protoPayload.serviceName=\"bigquery.googleapis.com\" AND protoPayload.status.code=7 AND \"policyholders\""
      labels   = { who = "protoPayload.authenticationInfo.principalSubject" }
      response = "BigQuery said no. If an agent asked, something told it to: look at its trace."
    }
    key-destruction = {
      title    = "Encryption or signing key disabled or destroyed"
      severity = "CRITICAL"
      filter   = "${local.activity} AND protoPayload.serviceName=\"cloudkms.googleapis.com\" AND (protoPayload.methodName:\"DestroyCryptoKeyVersion\" OR (protoPayload.methodName:\"UpdateCryptoKeyVersion\" AND protoPayload.request.cryptoKeyVersion.state=\"DISABLED\"))"
      labels   = { who = "protoPayload.authenticationInfo.principalEmail", key = "protoPayload.resourceName" }
      response = "You have 30 days before the key is gone for good, with everything it encrypts. Restore it now: gcloud kms keys versions restore."
    }
  }
}

# These are off by default in Google Cloud. Without them nobody can tell which
# agent read what.
resource "google_project_iam_audit_config" "reads" {
  for_each = toset([
    "aiplatform.googleapis.com",
    "bigquery.googleapis.com",
    "datastore.googleapis.com",
    "discoveryengine.googleapis.com",
    "iap.googleapis.com",
    "modelarmor.googleapis.com",
    "run.googleapis.com",
    "storage.googleapis.com",
  ])

  project = var.project_id
  service = each.key

  audit_log_config {
    log_type = "ADMIN_READ"
  }
  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "DATA_WRITE"
  }
}

# A separate copy of what matters in an investigation, kept for longer.
resource "google_logging_project_bucket_config" "audit" {
  project          = var.project_id
  location         = var.region
  bucket_id        = "${var.name_prefix}-audit"
  description      = "Payout decisions, agent activity and access checks"
  retention_days   = var.retention_days
  enable_analytics = true
}

resource "google_logging_project_sink" "audit" {
  project                = var.project_id
  name                   = "${var.name_prefix}-audit"
  description            = "Payout decisions, agent activity and access checks"
  destination            = "logging.googleapis.com/${google_logging_project_bucket_config.audit.id}"
  unique_writer_identity = true

  filter = join(" OR ", [
    "(${local.tool_server} AND jsonPayload.event:*)",
    "(${local.approvals} AND jsonPayload.event:*)",
    "(${local.agents} AND jsonPayload.event:*)",
    "(${local.gateway})",
    "log_id(\"cloudaudit.googleapis.com/activity\")",
    "log_id(\"cloudaudit.googleapis.com/data_access\")",
  ])
}

resource "google_monitoring_notification_channel" "team" {
  project      = var.project_id
  display_name = "Claims desk operations"
  type         = "email"
  user_labels  = var.labels

  labels = {
    email_address = var.alert_email
  }
}

resource "google_monitoring_alert_policy" "log" {
  for_each = local.alerts

  project               = var.project_id
  display_name          = "[${var.name_prefix}] ${each.value.title}"
  combiner              = "OR"
  severity              = each.value.severity
  notification_channels = [google_monitoring_notification_channel.team.name]
  user_labels           = var.labels

  conditions {
    display_name = each.value.title

    condition_matched_log {
      filter           = each.value.filter
      label_extractors = { for label, field in each.value.labels : label => "EXTRACT(${field})" }
    }
  }

  alert_strategy {
    auto_close = "86400s"

    # At most one email every five minutes per alert.
    notification_rate_limit {
      period = "300s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    subject   = each.value.title
    content = join("\n\n", concat(
      [for label in sort(keys(each.value.labels)) : "**${title(label)}:** $${log.extracted_label.${label}}"],
      ["**What to do:** ${each.value.response}"],
    ))
  }
}

resource "google_monitoring_dashboard" "desk" {
  project = var.project_id
  dashboard_json = templatefile("${path.module}/dashboard.json.tftpl", {
    title       = "Claims desk"
    tool_server = jsonencode("${local.tool_server} AND jsonPayload.event:*")
    refusals    = jsonencode("(${local.tool_server} OR ${local.approvals}) AND severity>=WARNING")
    tools_name  = "${var.name_prefix}-tools"
  })
}

resource "google_billing_budget" "desk" {
  count = var.budget == null ? 0 : 1

  billing_account = var.budget.billing_account
  display_name    = "${var.name_prefix} budget"

  budget_filter {
    projects = ["projects/${var.project_number}"]
  }

  amount {
    specified_amount {
      currency_code = var.budget.currency
      units         = tostring(var.budget.monthly_amount)
    }
  }

  dynamic "threshold_rules" {
    for_each = [0.5, 0.9, 1.0]
    content {
      threshold_percent = threshold_rules.value
    }
  }

  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "FORECASTED_SPEND"
  }

  all_updates_rule {
    monitoring_notification_channels = [google_monitoring_notification_channel.team.id]
  }
}
