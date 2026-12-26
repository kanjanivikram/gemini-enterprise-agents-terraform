#!/usr/bin/env bash
# Adds the coordinator to the Gemini Enterprise app, or updates it. Terraform
# has no resource for this yet.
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
agents="$app/assistants/default_assistant/agents"
title="Claims desk"

api() {
  curl --fail-with-body --silent --show-error \
    -H "Authorization: Bearer $(gcloud auth print-access-token)" \
    -H "X-Goog-User-Project: $project" -H "Content-Type: application/json" "$@"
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

[[ -n "$engine" ]] || { echo "The agents aren't deployed yet." >&2; exit 1; }
body="$(jq -n --arg title "$title" --arg engine "$engine" '{
  displayName: $title,
  description: "Answers questions about claims and policies, and requests payouts.",
  adkAgentDefinition: {provisionedReasoningEngine: {reasoningEngine: $engine}},
}')"

if [[ -n "$existing" ]]; then
  api -X PATCH "$host/$existing" -d "$body" > /dev/null
  echo "Updated the agent in the app"
else
  api -X POST "$host/$agents" -d "$body" > /dev/null
  echo "Added the agent to the app"
fi
