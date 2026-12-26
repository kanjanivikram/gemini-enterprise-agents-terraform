output "templates" {
  description = "Full names of the prompts and answers templates."
  value = {
    for key, template in google_model_armor_template.this :
    key = > "projects/${var.project_id}/locations/${var.location}/templates/${template.template_id}"
  }
}
