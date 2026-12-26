variable "app_location" {
  description = "Multi-region of the app and its index: us or eu."
  type        = string

  validation {
    condition     = contains(["us", "eu"], var.app_location)
    error_message = "Use us or eu. The global location doesn't support your own encryption keys."
  }
}

variable "app_templates" {
  description = "Model Armor templates in the app's own multi-region."
  type        = object({ prompts = string, answers = string })
}

variable "display_name" {
  description = "Name that staff see."
  type        = string
  default     = "Claims desk"
}

variable "files_bucket" {
  description = "Bucket with the policy wordings."
  type        = string
}

variable "kms_key" {
  description = "Encrypts the app and its index. Must be in the same multi-region."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "project_id" {
  description = "Project for the app."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "staff" {
  description = "Who may use the app, such as group:claims@example.com."
  type        = list(string)
}

variable "wordings_uri" {
  description = "Where the index reads the policy wordings from."
  type        = string
}

variable "workforce_pool" {
  description = "Workforce pool that staff sign in with. Null means Google accounts."
  type        = string
  default     = null
}
