variable "alert_email" {
  description = "Where alerts and budget warnings go."
  type        = string
}

variable "approvers" {
  description = "People who may approve payouts, such as user:ben@example.com."
  type        = list(string)
}

variable "blocked_agents" {
  description = "Emergency stop: agents that may reach nothing at all. See docs/emergency-stop.md."
  type        = list(string)
  default     = []
}

variable "budget" {
  description = "Warn before the month's costs pass this amount."
  type = object({
    billing_account = string
    monthly_amount  = number
    currency        = optional(string, "USD")
  })
  default = null
}

variable "cloud_identity" {
  description = "Your organization has Cloud Identity or Google Workspace."
  type        = bool
  default     = true
}

variable "enforce_access_rules" {
  description = "Refuse calls that no access rule allows. Start with false, read the logs, then switch."
  type        = bool
  default     = false
}

variable "kms_protection_level" {
  description = "HSM for real environments. SOFTWARE costs less and is fine for a quick test."
  type        = string
  default     = "HSM"
}

variable "organization_id" {
  description = "Numeric organization ID."
  type        = string
}

variable "payouts_image" {
  description = "scripts/build-image.sh writes this to payouts-image.auto.tfvars."
  type        = string
  default     = null
}

variable "plain_language_rules" {
  description = "Rules in plain language that a second model checks before an agent's next step."
  type = list(object({
    name    = string
    agent   = string
    rule    = string
    message = string
  }))
  default = []
}

variable "project_id" {
  description = "Project to deploy into."
  type        = string
}

variable "region" {
  description = "Region to deploy into."
  type        = string
  default     = "us-central1"
}

variable "staff" {
  description = "Who may use the app, such as user:ana@example.com."
  type        = list(string)
  default     = []
}

variable "staff_sign_in" {
  description = "Let staff sign in with Entra ID, Okta or another identity provider."
  type = object({
    pool_id     = string
    issuer      = string
    client_id   = string
    staff_group = string
  })
  default = null
}
