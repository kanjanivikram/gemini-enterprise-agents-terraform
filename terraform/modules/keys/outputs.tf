# The outputs wait for the grants, so nothing tries to use a key too early.

output "agents_key" {
  description = "Encrypts the agents and their chat sessions."
  value       = google_kms_crypto_key.this["agents"].id
  depends_on  = [google_kms_crypto_key_iam_member.this]
}

output "app_key" {
  description = "Encrypts the Gemini Enterprise app and its search index."
  value       = google_kms_crypto_key.this["app"].id
  depends_on  = [google_kms_crypto_key_iam_member.this]
}

output "data_key" {
  description = "Encrypts claims, payouts, documents and container images."
  value       = google_kms_crypto_key.this["data"].id
  depends_on  = [google_kms_crypto_key_iam_member.this]
}

output "image_signer_key" {
  description = "Signs container images."
  value       = google_kms_crypto_key.image_signer.id
}
