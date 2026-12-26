output "pool" {
  description = "The pool, for the Gemini Enterprise app."
  value       = google_iam_workforce_pool.staff.name
}

output "staff" {
  description = "Everyone in the staff group, as an IAM principal set."
  value       = "principalSet://iam.googleapis.com/${google_iam_workforce_pool.staff.name}/group/${var.staff_group}"
}
