variable "alert_email" {
  description = "Where alerts and budget warnings go."
  type        = string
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

variable "dataset_id" {
  description = "BigQuery dataset with the customers' personal details."
  type        = string
}

variable "gateway_name" {
  description = "Short name of the gateway, as it appears in the logs."
  type        = string
}

variable "labels" {
  description = "Labels for the alerts."
  type        = map(string)
  default     = {}
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "project_id" {
  description = "Project to watch."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "region" {
  description = "Region for the log bucket."
  type        = string
}

variable "retention_days" {
  description = "How long the audit copy is kept."
  type        = number
  default     = 400

  validation {
    condition     = var.retention_days >= 365
    error_message = "Keep at least a year. Most insurance and banking rules ask for more."
  }
}
