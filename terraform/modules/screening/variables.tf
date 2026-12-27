variable "injection_confidence" {
  description = "How sure Model Armor must be before it stops a prompt injection. LOW_AND_ABOVE stops the most."
  type        = string
  default     = "MEDIUM_AND_ABOVE"

  validation {
    condition     = contains(["LOW_AND_ABOVE", "MEDIUM_AND_ABOVE", "HIGH"], var.injection_confidence)
    error_message = "Use LOW_AND_ABOVE, MEDIUM_AND_ABOVE or HIGH."
  }
}

variable "labels" {
  description = "Labels for the templates."
  type        = map(string)
  default     = {}
}

variable "location" {
  description = "Region or multi-region. The gateway and the app only accept templates in their own location."
  type        = string
}

variable "log_contents" {
  description = "Write screened prompts and answers to the logs. They hold personal data."
  type        = bool
  default     = false
}

variable "name_prefix" {
  description = "Prefix for the template names."
  type        = string
}

variable "project_id" {
  description = "Project for the templates."
  type        = string
}
