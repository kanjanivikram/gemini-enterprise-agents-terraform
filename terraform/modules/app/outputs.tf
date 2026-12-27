output "app" {
  description = "Full name of the app."
  value       = "projects/${var.project_id}/locations/${var.app_location}/collections/default_collection/engines/${google_discovery_engine_search_engine.app.engine_id}"
}

output "data_store" {
  description = "Full name of the index that holds the policy wordings."
  value       = "projects/${var.project_id}/locations/${var.app_location}/collections/default_collection/dataStores/${google_discovery_engine_data_store.wordings.data_store_id}"
}

output "app_id" {
  description = "Short name of the app."
  value       = google_discovery_engine_search_engine.app.engine_id
}

output "wordings_uri" {
  description = "Where the index reads the policy wordings from."
  value       = "gs://${google_storage_bucket.wordings.name}/*.txt"
  depends_on  = [google_storage_bucket_object.wording]
}
