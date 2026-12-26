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
