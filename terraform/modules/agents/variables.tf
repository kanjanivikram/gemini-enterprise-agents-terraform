variable "dataset" {
  description = "BigQuery dataset with claims and policies, as project.dataset."
  type        = string
}

variable "dataset_id" {
  description = "The same dataset's short name."
  type        = string
}

variable "gateway" {
  description = "Agent Gateway that carries everything the agents send."
  type        = string
}

variable "kms_key" {
  description = "Encrypts the agents and their chat sessions."
  type        = string
}

variable "labels" {
  description = "Labels for the agents."
  type        = map(string)
  default     = {}
}

variable "log_contents" {
  description = "Put prompts, answers and tool results into the traces. They hold personal data."
  type        = bool
  default     = false
}

variable "max_instances" {
  description = "Most copies of each agent that may run at once. This also limits the bill."
  type        = number
  default     = 3
}

variable "min_instances" {
  description = "Copies of each agent that always run. 0 costs nothing while nobody asks, and makes the first question slower."
  type        = number
  default     = 0
}

variable "model" {
  description = "Gemini model for all agents."
  type        = string
}

variable "model_location" {
  description = "Multi-region that runs the model: us or eu."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "organization_id" {
  description = "Numeric organization ID. It's part of every agent's identity."
  type        = string
}

variable "payouts_service" {
  description = "Cloud Run service with the payout tools."
  type        = string
}

variable "payouts_url" {
  description = "Address of the payout tools."
  type        = string
}

variable "project_id" {
  description = "Project for the agents."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "region" {
  description = "Region for the agents."
  type        = string
}

variable "source_dir" {
  description = "Folder with the agents' source code."
  type        = string
}

variable "templates" {
  description = "Model Armor templates for prompts and answers."
  type        = object({ prompts = string, answers = string })
}

variable "wordings_index" {
  description = "Data store with the policy wordings. Not the app: searching through the app needs a license, and an agent can't have one."
  type        = string
}
