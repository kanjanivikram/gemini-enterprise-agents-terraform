mock_provider "google" {
  mock_resource "google_monitoring_dashboard" {
    defaults = { id = "projects/1/dashboards/abc" }
  }
}

variables {
  project_id     = "acme-claims"
  project_number = "1"
  region         = "us-central1"
  name_prefix    = "claims-desk"
  alert_email    = "ops@example.com"
  dataset_id     = "claims_desk"
  gateway_name   = "claims-desk-gateway"
}

run "someone_hears_about_every_attack" {
  command = apply

  assert {
    condition = keys(google_monitoring_alert_policy.log) == [
      "agent-changed", "agent-out-of-bounds", "content-blocked", "guardrail-changed", "key-destruction",
      "own-approval", "payout-refused", "payouts-frozen", "personal-data-read", "personal-data-refused",
      "screening-down",
    ]
    error_message = "An alert is missing."
  }

  assert {
    condition     = alltrue([for alert in google_monitoring_alert_policy.log : alert.notification_channels == tolist([google_monitoring_notification_channel.team.name])])
    error_message = "An alert that reaches nobody is worth nothing."
  }

  assert {
    condition     = strcontains(google_monitoring_alert_policy.log["payout-refused"].conditions[0].condition_matched_log[0].filter, "above_assessment")
    error_message = "The $50,000 attack must raise the alarm."
  }

  assert {
    condition = alltrue([
      for event in ["payouts_frozen", "payouts_unfrozen", "unfreeze_refused"] :
      strcontains(google_monitoring_alert_policy.log["payouts-frozen"].conditions[0].condition_matched_log[0].filter, "\"${event}\"")
    ])
    error_message = "Someone must hear about a freeze, and about its end."
  }
}

run "reads_are_logged" {
  command = apply

  assert {
    condition = length(setsubtract(
      ["aiplatform.googleapis.com", "bigquery.googleapis.com", "iap.googleapis.com", "run.googleapis.com"],
      keys(google_project_iam_audit_config.reads),
    )) == 0
    error_message = "Without data access logs, nobody can tell which agent read what."
  }

  # The gateway's checks count as ADMIN_READ. Without it, refused calls leave no trace of the agent.
  assert {
    condition     = contains(google_project_iam_audit_config.reads["iap.googleapis.com"].audit_log_config[*].log_type, "ADMIN_READ")
    error_message = "The alert on refused calls reads these entries."
  }

  assert {
    condition     = google_logging_project_bucket_config.audit.retention_days == 400
    error_message = "The audit copy is kept for more than a year."
  }
}

run "short_retention_is_refused" {
  command = plan

  variables {
    retention_days = 30
  }

  expect_failures = [var.retention_days]
}
