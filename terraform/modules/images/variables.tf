variable "image_signer_key" {
  description = "KMS key that signs images."
  type        = string
}

variable "kms_key" {
  description = "Encrypts the images."
  type        = string
}

variable "labels" {
  description = "Labels for the registry."
  type        = map(string)
  default     = {}
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "project_id" {
  description = "Project for the registry."
  type        = string
}

variable "region" {
  description = "Region for the registry."
  type        = string
}
