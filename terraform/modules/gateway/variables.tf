variable "app_location" {
  description = "Multi-region of the Gemini Enterprise app: us or eu."
  type        = string
}

variable "enforce" {
  description = "Refuse calls that no access policy allows. False only logs them."
  type        = bool
  default     = false
}

variable "labels" {
  description = "Labels for the gateway."
  type        = map(string)
  default     = {}
}

variable "model_location" {
  description = "Multi-region that runs the Gemini model: us or eu."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "payouts_url" {
  description = "Address of the payout tool server."
  type        = string
}

variable "private_network" {
  description = "Send agent traffic through a network of your own without a route to the internet. Needed inside a VPC Service Controls perimeter."
  type        = bool
  default     = true
}

variable "project_id" {
  description = "Project for the gateway."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "region" {
  description = "Region of the gateway. Must match the agents and the Model Armor templates."
  type        = string
}

variable "role_wait_duration" {
  description = "How long to wait after granting roles before the gateway is created."
  type        = string
  default     = "180s"
}

variable "subnet_cidr" {
  description = "Addresses for the agents' network. A /26 leaves room for a second gateway during an upgrade."
  type        = string
  default     = "10.60.0.0/26"
}

variable "templates" {
  description = "Model Armor templates for prompts and answers."
  type        = object({ prompts = string, answers = string })
}
