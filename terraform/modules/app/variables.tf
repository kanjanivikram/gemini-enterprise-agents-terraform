variable "app_location" {
  description = "Multi-region of the app and its index: us or eu."
  type        = string

  validation {
    condition     = contains(["us", "eu"], var.app_location)
    error_message = "Use us or eu. The global location doesn't support your own encryption keys."
  }
}

variable "cloud_identity" {
  description = "The organization has Cloud Identity or Google Workspace, so staff can sign in with Google."
  type        = bool
  default     = true
}

variable "deletion_protection" {
  description = "Keep the wordings when the module is destroyed."
  type        = bool
  default     = true
}

variable "display_name" {
  description = "Name that staff see."
  type        = string
  default     = "Claims desk"
}

variable "key_release_duration" {
  description = "Pause between deleting the index and removing the key setting, when everything is deleted."
  type        = string
  default     = "1200s"
}

variable "kms_key" {
  description = "Encrypts the app and its index. Must be in the same multi-region."
  type        = string
}

variable "labels" {
  description = "Labels for the bucket."
  type        = map(string)
  default     = {}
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
  description = "Who may use the app, such as { claims = \"group:claims@example.com\" }."
  type        = map(string)
}

variable "wordings" {
  description = "Folder with the policy wordings, as text files."
  type        = string
}

variable "workforce_pool" {
  description = "Workforce pool that staff sign in with. Null means Google accounts."
  type        = string
  default     = null
}
