mock_provider "google" {}
mock_provider "time" {}

variables {
  project_id  = "acme-claims"
  name_prefix = "claims-desk"
  destinations = {
    essentials = ["projects/p/locations/l/endpoints/essentials", "projects/1/locations/l/endpoints/essentials"]
    gemini     = ["projects/p/locations/l/endpoints/gemini", "projects/1/locations/l/endpoints/gemini"]
    agents     = ["projects/p/locations/l/endpoints/agents", "projects/1/locations/l/endpoints/agents"]
    records    = ["projects/p/locations/l/endpoints/records", "projects/1/locations/l/endpoints/records"]
    wordings   = ["projects/p/locations/l/endpoints/wordings", "projects/1/locations/l/endpoints/wordings"]
    payouts    = ["projects/p/locations/l/mcpServers/payouts", "projects/1/locations/l/mcpServers/payouts"]
  }
  principals = {
    coordinator  = "principal://c"
    policy_agent = "principal://po"
    claims_agent = "principal://cl"
    payout_agent = "principal://pa"
  }
}

run "each_destination_is_open_to_the_agents_that_need_it" {
  command = apply

  assert {
    condition = jsonencode({
      for rule in google_iam_project_access_policy.agents.details[0].rules :
      regex("endpoints/([a-z]+)'", one(rule.conditions).expression)[0] => sort(rule.principals)
      if strcontains(one(rule.conditions).expression, "/endpoints/")
      }) == jsonencode({
      essentials = ["principal://c", "principal://cl", "principal://pa", "principal://po"]
      gemini     = ["principal://c", "principal://cl", "principal://pa", "principal://po"]
      agents     = ["principal://c"]
      records    = ["principal://cl", "principal://po"]
      wordings   = ["principal://po"]
    })
    error_message = "An agent can reach more, or less, than its job needs."
  }

  assert {
    condition = alltrue([
      for rule in google_iam_project_access_policy.agents.details[0].rules :
      startswith(one(rule.conditions).expression, "destination.is_registered == true && ")
    ])
    error_message = "Every rule is about a registered destination. Unregistered ones stay closed."
  }
}

run "payout_tools_are_for_the_payout_agent" {
  command = apply

  assert {
    condition = alltrue([
      for rule in google_iam_project_access_policy.agents.details[0].rules :
      jsonencode(rule.principals) == jsonencode(["principal://pa"])
      if rule.effect == "ALLOW" && strcontains(one(rule.conditions).expression, "mcp_server")
    ])
    error_message = "Only the payout agent may use the payout tools."
  }

  assert {
    condition = anytrue([
      for rule in google_iam_project_access_policy.agents.details[0].rules :
      strcontains(one(rule.conditions).expression, "tool.name in ['get_payout_status', 'request_payout']")
    ])
    error_message = "Tools are allowed by name, so a new tool on the server starts closed."
  }

  assert {
    condition = jsonencode([
      for rule in google_iam_project_access_policy.agents.details[0].rules : rule.principals if rule.effect == "DENY"
    ]) == jsonencode([["principal://cl"]])
    error_message = "The agent that reads outside documents must be refused, whatever other rules say."
  }
}

run "nobody_is_blocked_by_default" {
  command = apply

  assert {
    condition     = length(output.blocked) == 0
    error_message = "The emergency stop has to be off until someone needs it."
  }
}

run "a_blocked_agent_reaches_nothing" {
  command = apply

  variables {
    blocked_agents = ["policy_agent", "payout_agent"]
  }

  assert {
    condition     = jsonencode(output.blocked) == jsonencode(["principal://pa", "principal://po"])
    error_message = "A blocked agent must be refused at every destination, and the other agents must keep working."
  }

  # Whoever reads the policy during an incident has to see that it's no accident.
  assert {
    condition = contains(
      google_iam_project_access_policy.agents.details[0].rules[*].description,
      "Blocked on purpose: payout_agent, policy_agent",
    )
    error_message = "The rule has to say who is blocked."
  }
}
