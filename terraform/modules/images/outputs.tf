output "attestor" {
  description = "Attestor that signatures belong to."
  value       = google_binary_authorization_attestor.scanned.id
}

output "builder" {
  description = "Account that builds run as."
  value       = google_service_account.builder.id
}

output "registry" {
  description = "Where to push images."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "signing_key_version" {
  description = "Key version that signs images."
  value       = trimprefix(data.google_kms_crypto_key_version.signer.id, "//cloudkms.googleapis.com/v1/")
}

output "source_bucket" {
  description = "Bucket that builds read the source from."
  value       = google_storage_bucket.source.name
}
