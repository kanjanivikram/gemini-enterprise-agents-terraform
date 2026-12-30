variable "approvers" {
  description = "People who may approve payouts, such as group:claims-managers@example.com."
  type        = list(string)

  validation {
    condition     = alltrue([for who in var.approvers : can(regex("^(user|group|principal|principalSet):", who))])
    error_message = "Approvers are people: use user:, group:, principal: or principalSet:. A service account can't approve payouts."
  }
}

variable "auto_approve_limit_usd" {
  description = "Claims that pay up to this amount in full don't need a person. A part of a larger claim does."
  type        = number

  validation {
    condition     = var.auto_approve_limit_usd >= 0
    error_message = "The limit can't be negative. Use 0 if every payout needs a person."
  }
}

variable "daily_cap_usd" {
  description = "Once a day's automatic payouts reach this total, the rest needs a person."
  type        = number
}

variable "databases" {
  description = "Names of the payouts and approvals databases."
  type        = object({ payouts = string, approvals = string })
}

variable "dataset_id" {
  description = "BigQuery dataset with claims and policies."
  type        = string
}

variable "deletion_protection" {
  description = "Refuse to delete the services."
  type        = bool
  default     = true
}

variable "image" {
  description = "Signed container image, pinned by digest."
  type        = string

  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image))
    error_message = "Pin the image by digest (…@sha256:…). A tag can point to another image tomorrow."
  }
}

variable "kms_key" {
  description = "Encrypts the deployed containers."
  type        = string
}

variable "labels" {
  description = "Labels for the services."
  type        = map(string)
  default     = {}
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "private_network" {
  description = "The agents' calls come from the project's own network, so the tool server can stay off the internet."
  type        = bool
  default     = true
}

variable "project_id" {
  description = "Project for the services."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "region" {
  description = "Region for the services."
  type        = string
}
