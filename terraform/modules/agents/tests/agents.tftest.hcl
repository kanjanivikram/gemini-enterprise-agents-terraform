mock_provider "google" {
  mock_resource "google_project_iam_custom_role" {
    defaults = { id = "projects/acme-claims/roles/custom" }
  }
}
mock_provider "google-beta" {
  mock_resource "google_vertex_ai_reasoning_engine" {
    defaults = { name = "99", id = "projects/acme-claims/locations/us-central1/reasoningEngines/99" }
  }
  override_resource {
    target = google_vertex_ai_reasoning_engine.specialist["policy_agent"]
    values = { name = "11", id = "projects/acme-claims/locations/us-central1/reasoningEngines/11" }
  }
  override_resource {
    target = google_vertex_ai_reasoning_engine.specialist["claims_agent"]
    values = { name = "12", id = "projects/acme-claims/locations/us-central1/reasoningEngines/12" }
  }
  override_resource {
    target = google_vertex_ai_reasoning_engine.specialist["payout_agent"]
    values = { name = "13", id = "projects/acme-claims/locations/us-central1/reasoningEngines/13" }
  }
}

variables {
  project_id      = "acme-claims"
  project_number  = "1"
  organization_id = "42"
  region          = "us-central1"
  name_prefix     = "claims-desk"
  source_dir      = "tests"
  model           = "gemini-3.8-flash"
  model_location  = "us"
  kms_key         = "projects/acme-claims/locations/us-central1/keyRings/r/cryptoKeys/agents"
  gateway         = "projects/acme-claims/locations/us-central1/agentGateways/claims-desk-gateway"
  templates       = { prompts = "projects/p/locations/l/templates/prompts", answers = "projects/p/locations/l/templates/answers" }
  dataset         = "acme-claims.claims_desk"
  dataset_id      = "claims_desk"
  wordings_index  = "projects/acme-claims/locations/us/collections/default_collection/dataStores/wordings"
  payouts_service = "claims-desk-tools"
  payouts_url     = "https://claims-desk-tools-1.us-central1.run.app"
}

run "every_agent_has_its_own_identity_and_uses_the_gateway" {
  command = apply

  assert {
    condition     = keys(google_vertex_ai_reasoning_engine.specialist) == ["claims_agent", "payout_agent", "policy_agent"]
    error_message = "There are three specialists next to the coordinator."
  }

  assert {
    condition = alltrue([
      for agent in concat(values(google_vertex_ai_reasoning_engine.specialist), [google_vertex_ai_reasoning_engine.coordinator]) :
      agent.spec[0].identity_type == "AGENT_IDENTITY"
    ])
    error_message = "Without an agent identity, all agents share one Google account and its rights."
  }

  assert {
    condition = alltrue([
      for agent in concat(values(google_vertex_ai_reasoning_engine.specialist), [google_vertex_ai_reasoning_engine.coordinator]) :
      agent.spec[0].deployment_spec[0].agent_gateway_config[0].agent_to_anywhere_config[0].agent_gateway == var.gateway
    ])
    error_message = "An agent without the gateway can call anything."
  }

  assert {
    condition = alltrue([
      for agent in concat(values(google_vertex_ai_reasoning_engine.specialist), [google_vertex_ai_reasoning_engine.coordinator]) :
      agent.encryption_spec[0].kms_key_name == var.kms_key
    ])
    error_message = "Agents and chats must be encrypted with your key."
  }
}

run "every_agent_is_screened_and_keeps_contents_out_of_the_logs" {
  command = apply

  assert {
    condition = alltrue([
      for agent in concat(values(google_vertex_ai_reasoning_engine.specialist), [google_vertex_ai_reasoning_engine.coordinator]) :
      lookup({ for env in agent.spec[0].deployment_spec[0].env : env.name => env.value }, "PROMPT_TEMPLATE", "missing") == var.templates.prompts &&
      lookup({ for env in agent.spec[0].deployment_spec[0].env : env.name => env.value }, "ANSWER_TEMPLATE", "missing") == var.templates.answers
    ])
    error_message = "Every agent needs both Model Armor templates."
  }

  assert {
    condition = alltrue([
      for agent in concat(values(google_vertex_ai_reasoning_engine.specialist), [google_vertex_ai_reasoning_engine.coordinator]) :
      lookup({ for env in agent.spec[0].deployment_spec[0].env : env.name => env.value }, "OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT", "missing") == "NO_CONTENT" &&
      lookup({ for env in agent.spec[0].deployment_spec[0].env : env.name => env.value }, "ADK_CAPTURE_MESSAGE_CONTENT_IN_SPANS", "missing") == "false"
    ])
    error_message = "Prompts and answers hold personal data and stay out of traces by default."
  }
}

run "agents_read_only_their_own_tables" {
  command = apply

  assert {
    condition     = keys(google_bigquery_table_iam_member.reads) == ["claims_agent/claim_documents", "claims_agent/claims", "policy_agent/policies"]
    error_message = "Claims agent: claims and documents. Policy agent: policies. Nobody: policyholders."
  }

  assert {
    condition     = alltrue([for grant in google_bigquery_table_iam_member.reads : grant.role == "roles/bigquery.dataViewer"])
    error_message = "Agents only read."
  }
}

run "only_the_payout_agent_reaches_payouts_and_only_the_coordinator_asks_agents" {
  command = apply

  assert {
    condition     = google_cloud_run_v2_service_iam_member.payouts.member == output.principals["payout_agent"]
    error_message = "Only the payout agent may call the payout tools."
  }

  assert {
    condition = alltrue([
      for grant in google_vertex_ai_reasoning_engine_iam_member.coordinator_asks : grant.member == output.principals["coordinator"]
    ]) && length(google_vertex_ai_reasoning_engine_iam_member.coordinator_asks) == 3
    error_message = "Only the coordinator may ask the three specialists."
  }

  assert {
    condition     = google_project_iam_custom_role.ask_agent.permissions == toset(["aiplatform.reasoningEngines.get", "aiplatform.reasoningEngines.query"])
    error_message = "Asking an agent must not include changing it."
  }

  assert {
    condition = length(setintersection(
      [for grant in google_project_iam_member.all_agents : grant.role],
      ["roles/aiplatform.user", "roles/editor", "roles/owner", "roles/bigquery.dataViewer", "roles/run.invoker"],
    )) == 0
    error_message = "What all agents share must not open data, tools or other agents."
  }
}

run "agents_are_known_by_their_full_name" {
  command = apply

  assert {
    condition     = alltrue([for engine in output.engines : startswith(engine, "projects/acme-claims/locations/us-central1/reasoningEngines/")])
    error_message = "The coordinator, the app and the scripts can't find an agent by its number alone."
  }
}
