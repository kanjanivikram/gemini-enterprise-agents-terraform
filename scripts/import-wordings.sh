#!/usr/bin/env bash
# Loads the policy wordings into the search index and waits until that's done.
# Run it again after changing a wording. Terraform can't do this yet: the
# resource for it hasn't been released.
#
#   scripts/import-wordings.sh terraform/environments/sandbox
set -euo pipefail

environment="${1:?Which environment? For example terraform/environments/sandbox}"
settings="$(terraform -chdir="$environment" output -json claims_desk)"
index="$(jq -er .search_index.data_store <<< "$settings")"
files="$(jq -er .search_index.files <<< "$settings")"
project="$(cut -d/ -f2 <<< "$index")"
location="$(cut -d/ -f4 <<< "$index")"
host="https://$location-discoveryengine.googleapis.com/v1"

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

# FULL also removes wordings that are no longer in the bucket.
body="$(jq -n --arg files "$files" '{
  gcsSource: {inputUris: [$files], dataSchema: "content"},
  reconciliationMode: "FULL"
}')"
operation="$(api "$host/$index/branches/default_branch/documents:import" -d "$body" | jq -er .name)"

for _ in $(seq 60); do
  result="$(api "$host/$operation")"
  if jq -e .done <<< "$result" > /dev/null; then
    if jq -e '.error or ((.metadata.failureCount // "0") != "0")' <<< "$result" > /dev/null; then
      jq . <<< "$result" >&2
      exit 1
    fi
    echo "Imported $(jq -r '.metadata.successCount // 0' <<< "$result") wordings"
    exit 0
  fi
  sleep 10
done
echo "Still importing after 10 minutes: $operation" >&2
exit 1
