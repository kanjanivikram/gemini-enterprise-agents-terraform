#!/usr/bin/env bash
# Adds the coordinator to the Gemini Enterprise app, or updates it. Also turns
# on Model Armor for the assistant that Google puts into every app, and turns
# off its web search. Terraform can't do either yet.
#
#   scripts/register-agent.sh terraform/environments/sandbox           # add or update
#   scripts/register-agent.sh terraform/environments/sandbox --remove  # before terraform destroy
set -euo pipefail

environment="${1:?Which environment? For example terraform/environments/sandbox}"
settings="$(terraform -chdir="$environment" output -json claims_desk)"
app="$(jq -er .app <<< "$settings")"
engine="$(jq -r '.agents.coordinator // empty' <<< "$settings")"
project="$(cut -d/ -f2 <<< "$app")"
location="$(cut -d/ -f4 <<< "$app")"

host="https://$location-discoveryengine.googleapis.com/v1alpha"
[[ "$location" == global ]] && host="https://discoveryengine.googleapis.com/v1alpha"
assistant="$app/assistants/default_assistant"
agents="$assistant/agents"
title="Claims desk"

api() {
  local answer
  if ! answer="$(curl --fail-with-body --silent --show-error \
    -H "Authorization: Bearer $(gcloud auth print-access-token)" \
    -H "X-Goog-User-Project: $project" -H "Content-Type: application/json" "$@")"; then
    echo "$answer" >&2
    return 1
  fi
  echo "$answer"
}

existing="$(api "$host/$agents?pageSize=100" |
  jq -r --arg title "$title" '[.agents[]? | select(.displayName == $title) | .name][0] // empty')"

if [[ "${2:-}" == --remove ]]; then
  if [[ -n "$existing" ]]; then
    api -X DELETE "$host/$existing" > /dev/null
    echo "Removed the agent from the app"
  fi
  exit 0
fi

# Google's assistant comes first, so that nobody can use it unscreened. This
# doesn't reach the claims desk agents, which do their own screening.
screening="$(jq -e .app_screening <<< "$settings")"
api -X PATCH "$host/$assistant?updateMask=customerPolicy.modelArmorConfig,webGroundingType" -d "$(jq '{
  webGroundingType: "WEB_GROUNDING_TYPE_DISABLED",
  customerPolicy: {modelArmorConfig: {
    userPromptTemplate: .prompts,
    responseTemplate: .answers,
    failureMode: "FAIL_CLOSED"
  }}
}' <<< "$screening")" |
  jq -e '.customerPolicy.modelArmorConfig.failureMode == "FAIL_CLOSED"
    and (.webGroundingType // "WEB_GROUNDING_TYPE_DISABLED") == "WEB_GROUNDING_TYPE_DISABLED"' > /dev/null ||
  { echo "Google's assistant isn't screened. Check it in the console before staff use the app." >&2; exit 1; }
echo "Google's own assistant is screened and stays off the web"

[[ -n "$engine" ]] || { echo "The agents aren't deployed yet." >&2; exit 1; }
body="$(jq -n --arg title "$title" --arg engine "$engine" '{
  displayName: $title,
  description: "Answers questions about claims and policies, and requests payouts.",
  adkAgentDefinition: {provisionedReasoningEngine: {reasoningEngine: $engine}}
}')"

if [[ -n "$existing" ]]; then
  api -X PATCH "$host/$existing" -d "$body" > /dev/null
  echo "Updated the agent in the app"
else
  api -X POST "$host/$agents" -d "$body" > /dev/null
  echo "Added the agent to the app"
fi
