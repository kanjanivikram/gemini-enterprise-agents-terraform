variable "deletion_protection" {
  description = "Refuse to delete tables, files and databases that hold data."
  type        = bool
  default     = true
}

variable "kms_key" {
  description = "Encrypts everything in this module."
  type        = string
}

variable "labels" {
  description = "Labels for the resources."
  type        = map(string)
  default     = {}
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "project_id" {
  description = "Project for the data."
  type        = string
}

variable "region" {
  description = "Region for the data."
  type        = string
}

variable "sample_data" {
  description = "Folder with the sample records and policy wordings."
  type        = string
}
