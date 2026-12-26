#!/usr/bin/env bash
# Builds the payout service, waits for the vulnerability scan, and signs the
# image if the scan is clean. Cloud Run refuses images without the signature.
#
#   scripts/build-image.sh terraform/environments/sandbox
set -euo pipefail

environment="${1:?Which environment? For example terraform/environments/sandbox}"
root="$(cd "$(dirname "$0")/.." && pwd)"
environment="$(cd "$environment" && pwd)"

settings="$(terraform -chdir="$environment" output -json claims_desk)"
read_setting() { jq -er "$1" <<< "$settings"; }
registry="$(read_setting .image_pipeline.registry)"
attestor="$(read_setting .image_pipeline.attestor)"
key="$(read_setting .image_pipeline.signing_key_version)"
project="$(cut -d/ -f2 <<< "$attestor")"
region="${registry%%-docker.pkg.dev*}"

# The same source always gets the same tag, and a tag can't move.
source_id="$(cd "$root/services/payouts" && git ls-files -s . | sha256sum | cut -c1-12)"
if [[ -n "$(git -C "$root" status --porcelain -- services/payouts)" ]]; then
  echo "Commit your changes in services/payouts first, so the image can be traced to a commit." >&2
  exit 1
fi
image="$registry/payouts:$source_id"

if ! gcloud artifacts docker images describe "$image" --project="$project" > /dev/null 2>&1; then
  echo "Building $image"
  gcloud builds submit "$root/services/payouts" --config="$root/services/payouts/cloudbuild.yaml" \
    --substitutions="_IMAGE=$image" --project="$project" --region="$region" \
    --service-account="$(read_setting .image_pipeline.builder)" \
    --gcs-source-staging-dir="gs://$(read_setting .image_pipeline.source_bucket)/source" --quiet
fi
digest="$(gcloud artifacts docker images describe "$image" --project="$project" \
  --format='value(image_summary.digest)')"
pinned="$registry/payouts@$digest"

echo "Waiting for the vulnerability scan"
for _ in {1..40}; do
  status="$(gcloud artifacts docker images describe "$pinned" --project="$project" \
    --show-package-vulnerability --format=json 2> /dev/null |
    jq -r '[.discovery_summary.discovery[]?.discovery.analysisStatus] | last // empty' || true)"
  [[ "$status" == FINISHED_SUCCESS ]] && break
  sleep 15
done
if [[ "$status" != FINISHED_SUCCESS ]]; then
  echo "The scan didn't finish (status: ${status:-none}). Nothing was signed." >&2
  exit 1
fi

# Only findings that an update would fix. Others would block every build.
fixable="$(gcloud artifacts docker images describe "$pinned" --project="$project" \
  --show-package-vulnerability --format=json |
  jq '[.package_vulnerability_summary.vulnerabilities // {} | (.CRITICAL // [])[]
       | select(.vulnerability.fixAvailable == true)] | length')"
if [[ "$fixable" -gt 0 ]]; then
  echo "$fixable critical vulnerabilities have a fix. Update the image and try again. Nothing was signed." >&2
  exit 1
fi

if ! gcloud container binauthz attestations list --project="$project" --attestor="$attestor" \
  --artifact-url="$pinned" --format='value(name)' | grep -q .; then
  gcloud beta container binauthz attestations sign-and-create --project="$project" \
    --artifact-url="$pinned" --attestor="$attestor" --keyversion="$key"
fi

printf 'payouts_image = "%s"\n' "$pinned" > "$environment/payouts-image.auto.tfvars"
echo "Signed $pinned"
echo "Run terraform apply again to start it."
