variable "blocked_agents" {
  description = "Agents that may reach nothing at all right now, not even the model."
  type        = list(string)
  default     = []
}

variable "destinations" {
  description = "Registry names of the destinations, from the gateway module. Any of a destination's names counts."
  type        = map(list(string))
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
}

variable "policy_wait_duration" {
  description = "How long to wait between creating the policy and binding it."
  type        = string
  default     = "60s"
}

variable "principals" {
  description = "Each agent's identity, from the agents module."
  type        = map(string)
}

variable "project_id" {
  description = "Project of the gateway."
  type        = string
}
