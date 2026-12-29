#!/usr/bin/env bash
# Do the tests notice when a control gets weaker? This breaks one control at a
# time, runs that module's tests, and fails if they still pass.
# Run "terraform init -backend=false" in terraform/ and each module first.
# shellcheck disable=SC2016  # $1 in the edits belongs to perl, not to the shell
set -euo pipefail
cd "$(dirname "$0")/.."

backup="$(mktemp)"
target=""
restore() { if [[ -n "$target" ]]; then cp "$backup" "$target"; target=""; fi; }
trap restore EXIT

missed=0
sabotage() {
  local what="$1" dir="$2" edit="$3" output

  target="$dir/${4:-main.tf}"
  cp "$target" "$backup"
  perl -0pi -e "$edit" "$target"
  if cmp -s "$target" "$backup"; then
    echo "BROKEN  $what: the edit no longer matches the code"
    missed=1
  else
    output="$(terraform -chdir="$dir" test -no-color 2>&1 || true)"
    if grep -qE "Test assertion failed|Missing expected failure" <<< "$output"; then
      echo "CAUGHT  $what"
    else
      echo "MISSED  $what"
      tail -n 20 <<< "$output"
      missed=1
    fi
  fi
  restore
}

m=terraform/modules
sabotage "agents share one Google account"             $m/agents        's/identity_type   = "AGENT_IDENTITY"/identity_type   = "SERVICE_ACCOUNT"/'
sabotage "agents skip Model Armor"                     $m/agents        's/    PROMPT_TEMPLATE = .*\n//'
sabotage "prompts end up in the traces"                $m/agents        's/var\.log_contents \? "SPAN_AND_EVENT" : "NO_CONTENT"/"SPAN_AND_EVENT"/'
sabotage "claims agent reads personal details"         $m/agents        's/\["claims", "claim_documents"\]/["claims", "claim_documents", "policyholders"]/'
sabotage "every agent reaches the payout tools"        $m/agents        's/(role     = "roles\/run\.invoker"\n\s+member   = )local\.principals\["payout_agent"\]/$1local.all_agents/'
sabotage "agents can change each other"                $m/agents        's/"aiplatform\.reasoningEngines\.query"\]/"aiplatform.reasoningEngines.query", "aiplatform.reasoningEngines.update"]/'
sabotage "claims agent asks other agents"              $m/access-rules  's/agents     = \["coordinator"\]/agents     = ["coordinator", "claims_agent"]/'
sabotage "claims agent isn't refused at payouts"       $m/access-rules  's/effect      = "DENY"/effect      = "ALLOW"/'
sabotage "unregistered destinations are open"          $m/access-rules  's/destination\.is_registered == true && (destination\.agent_registry\.endpoint)/$1/'
sabotage "a blocked agent gets through"                 $m/access-rules  's/"DENY"(\n\s+description = "Blocked)/"ALLOW"$1/'
sabotage "the block never reaches the gateway"         terraform        's/  blocked_agents = var\.blocked_agents\n//'
sabotage "a block in dry run looks like a block"       terraform        's/length\(var\.blocked_agents\) == 0 \|\| var\.enforce_access_rules/length(var.blocked_agents) == 0 || true/' variables.tf
sabotage "the gateway lets calls through when it fails" $m/gateway      's/fail_open = false/fail_open = true/'
sabotage "enforcing only logs"                         $m/gateway       's/var\.enforce \? "ENFORCED" : //'
sabotage "agents can reach the internet"               $m/gateway       's/delete_default_routes_on_create = true/delete_default_routes_on_create = false/' network.tf
sabotage "the rule engine lets steps through"          $m/plain-language-rules 's/fail_open = false/fail_open = true/'
sabotage "the tool server writes approvals"            $m/payouts       's/account = "tools", role = "roles\/datastore\.viewer"/account = "tools", role = "roles\/datastore.user"/'
sabotage "the tool server is on the internet"          $m/payouts       's/var\.private_network \? "INGRESS_TRAFFIC_INTERNAL_ONLY" : //'
sabotage "anyone reaches the approval page"            $m/payouts       's/iap_enabled         = true/iap_enabled         = false/'
sabotage "robots approve payouts"                      $m/payouts       's/\^\(user\|group/^(serviceAccount|user|group/' variables.tf
sabotage "unsigned images start"                       $m/images        's/"REQUIRE_ATTESTATION"/"ALWAYS_ALLOW"/'
sabotage "builds may change the whole project"          $m/images        's/"roles\/logging\.logWriter"/"roles\/editor"/'
sabotage "prompt injection isn't checked"              $m/screening     's/injection = true/injection = false/'
sabotage "Model Armor only watches"                    $m/screening     's/"INSPECT_AND_BLOCK"/"INSPECT_ONLY"/'
sabotage "keys sit in software"                        $m/keys          's/protection_level = var\.protection_level/protection_level = "SOFTWARE"/'
sabotage "every project viewer reads the claims"       $m/claims-data   's/special_group = "projectOwners"/special_group = "projectReaders"/'
sabotage "tables are stored without your key"          $m/claims-data   's/  encryption_configuration \{\n    kms_key_name = var\.kms_key/  encryption_configuration {\n    kms_key_name = "none"/'
sabotage "staff build agents around the gateway"       $m/app           's/("no-code-agent-builder"\s+= )"FEATURE_STATE_OFF"/$1"FEATURE_STATE_ON"/'
sabotage "any account in the company gets in"          $m/staff-sign-in 's/  attribute_condition = .*\n//'
sabotage "nobody hears about refused payouts"          $m/monitoring    's/    payout-refused = \{.*?\n    \}\n//s'
sabotage "nobody hears about a freeze"                 $m/monitoring    's/    payouts-frozen = \{.*?\n    \}\n//s'
sabotage "nobody can tell which agent read what"       $m/monitoring    's/    "iap\.googleapis\.com",\n//'
sabotage "refused calls leave no trace"                $m/monitoring    's/    log_type = "ADMIN_READ"/    log_type = "DATA_READ"/'

if [[ $missed -ne 0 ]]; then
  echo "At least one weakened control went unnoticed."
  exit 1
fi
echo "Every weakened control was caught."
