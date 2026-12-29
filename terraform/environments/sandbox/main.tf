# A cheap, easy to delete copy of the claims desk. Copy this folder for each new
# environment (for example environments/production) and change the settings.

provider "google" {
  project               = var.project_id
  region                = var.region
  billing_project       = var.project_id
  user_project_override = true
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  billing_project       = var.project_id
  user_project_override = true
}

module "claims_desk" {
  source = "../.."

  project_id      = var.project_id
  organization_id = var.organization_id
  region          = var.region
  alert_email     = var.alert_email
  staff           = var.staff
  approvers       = var.approvers
  staff_sign_in   = var.staff_sign_in
  budget          = var.budget

  payouts_image        = var.payouts_image
  cloud_identity       = var.cloud_identity
  plain_language_rules = var.plain_language_rules
  enforce_access_rules = var.enforce_access_rules
  blocked_agents       = var.blocked_agents

  # Sandbox only: lets "terraform destroy" remove everything.
  deletion_protection  = false
  kms_protection_level = var.kms_protection_level
}
