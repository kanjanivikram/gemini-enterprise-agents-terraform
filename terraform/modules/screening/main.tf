# ---------------------------------------------------------------------------
# Model Armor templates. One for what goes into a model (prompts, documents,
# tool results) and one for what comes out.
#
# The agents call them in their own code, because the setting in the Gemini
# Enterprise app doesn't cover custom agents. The gateway calls them again.
# ---------------------------------------------------------------------------

locals {
  templates = {
    prompts = {
      injection = true
      message   = "A security check stopped this message."
    }
    answers = {
      injection = false
      message   = "A security check stopped this answer."
    }
  }
}

resource "google_model_armor_template" "this" {
  for_each = local.templates

  project     = var.project_id
  location    = var.location
  template_id = "${var.name_prefix}-${each.key}"
  labels      = var.labels

  filter_config {
    dynamic "pi_and_jailbreak_filter_settings" {
      for_each = each.value.injection ? [1] : []
      content {
        filter_enforcement = "ENABLED"
        confidence_level   = var.injection_confidence
      }
    }

    # Card numbers, national IDs and credentials.
    sdp_settings {
      basic_config {
        filter_enforcement = "ENABLED"
      }
    }

    malicious_uri_filter_settings {
      filter_enforcement = "ENABLED"
    }

    rai_settings {
      dynamic "rai_filters" {
        for_each = toset(["DANGEROUS", "HARASSMENT", "HATE_SPEECH", "SEXUALLY_EXPLICIT"])
        content {
          filter_type      = rai_filters.value
          confidence_level = "HIGH"
        }
      }
    }
  }

  template_metadata {
    enforcement_type                         = "INSPECT_AND_BLOCK"
    log_template_operations                  = true
    log_sanitize_operations                  = var.log_contents
    ignore_partial_invocation_failures       = false
    custom_prompt_safety_error_code          = 403
    custom_prompt_safety_error_message       = each.value.message
    custom_llm_response_safety_error_code    = 403
    custom_llm_response_safety_error_message = each.value.message
  }
}
