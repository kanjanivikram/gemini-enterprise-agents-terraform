output "dataset" {
  description = "The dataset, as project.dataset."
  value       = "${var.project_id}.${google_bigquery_dataset.claims.dataset_id}"
}

output "dataset_id" {
  description = "The dataset's short name."
  value       = google_bigquery_dataset.claims.dataset_id
}

output "databases" {
  description = "Names of the payouts and approvals databases."
  value       = { for key, database in google_firestore_database.this : key => database.name }
}

output "files_bucket" {
  description = "Bucket with the policy wordings."
  value       = google_storage_bucket.files.name
}

output "wordings_uri" {
  description = "Where the search index reads the policy wordings from."
  value       = "gs://${google_storage_bucket.files.name}/wordings/*.txt"
  depends_on  = [google_storage_bucket_object.wording]
}
