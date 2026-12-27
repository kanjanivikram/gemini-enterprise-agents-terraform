variable "agent_names" {
  description = "Display name of each agent, as it appears in Agent Registry."
  type        = map(string)
}

variable "enforce" {
  description = "Refuse steps that break a rule. False only logs them."
  type        = bool
  default     = false
}

variable "gateway" {
  description = "Agent Gateway to attach the check to."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "network" {
  description = "The agents' network, its subnetwork, and the DNS zone for the rule engine."
  type        = object({ id = string, subnetwork = string, rules_zone = string })
}

variable "project_id" {
  description = "Project for the rule engine."
  type        = string
}

variable "project_number" {
  description = "Number of the same project."
  type        = string
}

variable "region" {
  description = "Region for the rule engine. Must match the gateway."
  type        = string
}

variable "registry_wait_duration" {
  description = "How long to wait for new agents to show up in Agent Registry."
  type        = string
  default     = "120s"
}

variable "role_wait_duration" {
  description = "How long to wait after granting roles before the engine is created."
  type        = string
  default     = "120s"
}

variable "rules" {
  description = "The rules. Each one applies to one agent."
  type = list(object({
    name    = string
    agent   = string
    rule    = string
    message = string
  }))

  validation {
    condition     = alltrue([for rule in var.rules : contains(["coordinator", "policy_agent", "claims_agent", "payout_agent"], rule.agent)])
    error_message = "agent must be coordinator, policy_agent, claims_agent or payout_agent."
  }

  validation {
    condition     = length(distinct([for rule in var.rules : rule.name])) == length(var.rules)
    error_message = "Every rule needs its own name."
  }
}
