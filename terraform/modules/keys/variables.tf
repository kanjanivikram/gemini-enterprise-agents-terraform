variable "app_location" {
  description = "Multi-region of the Gemini Enterprise app: us or eu."
  type        = string
}

variable "labels" {
  description = "Labels for the keys."
  type        = map(string)
  default     = {}
}

variable "name_prefix" {
  description = "Prefix for the key ring names."
  type        = string
}

variable "project_id" {
  description = "Project for the keys."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "protection_level" {
  description = "HSM or SOFTWARE."
  type        = string
  default     = "HSM"
}

variable "region" {
  description = "Region for the keys."
  type        = string
}

variable "rotation_period" {
  description = "How often the encryption keys rotate, in seconds."
  type        = string
  default     = "7776000s"
}
