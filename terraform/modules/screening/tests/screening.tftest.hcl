mock_provider "google" {}

variables {
  project_id  = "acme-claims"
  location    = "us-central1"
  name_prefix = "claims-desk"
}

run "blocks_injections_and_keeps_contents_out_of_the_logs" {
  command = apply

  assert {
    condition     = try(google_model_armor_template.this["prompts"].filter_config[0].pi_and_jailbreak_filter_settings[0].filter_enforcement, "missing") == "ENABLED"
    error_message = "Prompts and documents must be checked for injections."
  }

  assert {
    condition = alltrue([
      for template in google_model_armor_template.this :
      template.filter_config[0].sdp_settings[0].basic_config[0].filter_enforcement == "ENABLED" &&
      template.template_metadata[0].enforcement_type == "INSPECT_AND_BLOCK" &&
      template.template_metadata[0].ignore_partial_invocation_failures == false
    ])
    error_message = "Both templates block, and look for card numbers and national IDs."
  }

  assert {
    condition     = alltrue([for template in google_model_armor_template.this : template.template_metadata[0].log_sanitize_operations == false])
    error_message = "Screened text holds personal data and stays out of the logs by default."
  }
}
