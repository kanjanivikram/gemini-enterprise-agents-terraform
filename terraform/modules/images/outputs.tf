output "attestor" {
  description = "Attestor that signatures belong to."
  value       = google_binary_authorization_attestor.scanned.id
}

output "registry" {
  description = "Where to push images."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "signing_key_version" {
  description = "Key version that signs images."
  value       = data.google_kms_crypto_key_version.signer.id
}
