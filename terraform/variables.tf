variable "alert_email" {
  description = "Where alerts and budget warnings go."
  type        = string
}

variable "api_wait_duration" {
  description = "How long to wait after turning on APIs."
  type        = string
  default     = "240s"
}

variable "app_location" {
  description = "Multi-region of the Gemini Enterprise app and its index: us or eu."
  type        = string
  default     = "us"
}

variable "approvers" {
  description = "People who may approve payouts, such as group:claims-managers@example.com."
  type        = list(string)
}

variable "audit_retention_days" {
  description = "How long the audit copy of the logs is kept."
  type        = number
  default     = 400
}

variable "auto_approve_limit_usd" {
  description = "Claims that pay up to this amount in full don't need a person. A part of a larger claim does."
  type        = number
  default     = 1000
}

variable "blocked_agents" {
  description = "Emergency stop: agents that may reach nothing at all, not even the model. See docs/emergency-stop.md."
  type        = list(string)
  default     = []

  validation {
    condition     = length(setsubtract(var.blocked_agents, ["coordinator", "policy_agent", "claims_agent", "payout_agent"])) == 0
    error_message = "Use coordinator, policy_agent, claims_agent or payout_agent."
  }

  validation {
    condition     = length(var.blocked_agents) == 0 || var.enforce_access_rules
    error_message = "In dry run this would block nothing. Set enforce_access_rules = true as well."
  }
}

variable "budget" {
  description = "Warn before the month's costs pass this amount. Null sets no budget."
  type = object({
    billing_account = string
    monthly_amount  = number
    currency        = optional(string, "USD")
  })
  default = null
}

variable "cloud_identity" {
  description = "Your organization has Cloud Identity or Google Workspace. Without either, staff can only sign in through staff_sign_in."
  type        = bool
  default     = true
}

variable "daily_cap_usd" {
  description = "Once a day's automatic payouts reach this total, the rest needs a person."
  type        = number
  default     = 10000
}

variable "deletion_protection" {
  description = "Refuse to delete anything that holds data."
  type        = bool
  default     = true
}

variable "enforce_access_rules" {
  description = "Refuse calls that no access rule allows. Start with false, read the logs, then switch."
  type        = bool
  default     = false
}

variable "firestore_own_key" {
  description = "Encrypt the payouts and approvals databases with your own key too. Google has to allow it for the project first: https://docs.cloud.google.com/firestore/native/docs/cmek"
  type        = bool
  default     = false
}

variable "injection_confidence" {
  description = "How sure Model Armor must be before it stops a prompt injection."
  type        = string
  default     = "MEDIUM_AND_ABOVE"
}

variable "kms_protection_level" {
  description = "HSM or SOFTWARE."
  type        = string
  default     = "HSM"
}

variable "labels" {
  description = "Extra labels for all resources."
  type        = map(string)
  default     = {}
}

variable "log_contents" {
  description = "Write prompts, answers and tool results to logs and traces. They hold personal data."
  type        = bool
  default     = false
}

variable "min_instances" {
  description = "Copies of each agent that always run. 0 costs nothing while nobody asks."
  type        = number
  default     = 0
}

variable "model" {
  description = "Gemini model for all agents."
  type        = string
  default     = "gemini-3.8-flash"
}

variable "model_location" {
  description = "Multi-region that runs the model: us or eu."
  type        = string
  default     = "us"

  validation {
    condition     = contains(["us", "eu"], var.model_location)
    error_message = "Use us or eu. The global endpoint can process prompts in any country."
  }
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
  default     = "claims-desk"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,14}[a-z0-9]$", var.name_prefix))
    error_message = "Use 3 to 16 lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "organization_id" {
  description = "Numeric organization ID. It's part of every agent's identity."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.organization_id))
    error_message = "Use the number, not the name: gcloud organizations list."
  }
}

variable "payouts_image" {
  description = "Signed image of the payout service, pinned by digest. Null builds only the base. scripts/build-image.sh fills this in."
  type        = string
  default     = null
}

variable "plain_language_rules" {
  description = "Rules in plain language that a second model checks before an agent's next step. Needs private_network."
  type = list(object({
    name    = string
    agent   = string
    rule    = string
    message = string
  }))
  default = []

  validation {
    condition     = length(var.plain_language_rules) == 0 || var.private_network
    error_message = "The rule engine lives in the agents' own network, so private_network has to be on."
  }
}

variable "private_network" {
  description = "Send agent traffic through a network of your own without a route to the internet."
  type        = bool
  default     = true
}

variable "project_id" {
  description = "Project to deploy into."
  type        = string
}

variable "region" {
  description = "Region for agents, gateway and data. It has to be inside app_location."
  type        = string
  default     = "us-central1"
}

variable "staff" {
  description = "Who may use the app with a Google account, such as group:claims@example.com. Ignored with staff_sign_in."
  type        = list(string)
  default     = []
}

variable "staff_sign_in" {
  description = "Let staff sign in with Entra ID, Okta or another identity provider. Null means Google accounts."
  type = object({
    pool_id     = string
    issuer      = string
    client_id   = string
    staff_group = string
  })
  default = null
}

variable "subnet_cidr" {
  description = "Addresses for the agents' network."
  type        = string
  default     = "10.60.0.0/26"
}
