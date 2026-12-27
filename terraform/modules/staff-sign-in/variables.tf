variable "oidc" {
  description = "Your identity provider. For Entra ID the issuer is https://login.microsoftonline.com/TENANT_ID/v2.0."
  type = object({
    issuer    = string
    client_id = string
  })

  validation {
    condition     = startswith(var.oidc.issuer, "https://")
    error_message = "The issuer must be an https:// address."
  }
}

variable "organization_id" {
  description = "Numeric organization ID. Workforce pools belong to an organization."
  type        = string
}

variable "pool_id" {
  description = "Name of the pool. It has to be unique across Google Cloud."
  type        = string
}

variable "session_duration" {
  description = "How long staff stay signed in, in seconds."
  type        = string
  default     = "28800s"
}

variable "staff_group" {
  description = "Group in your identity provider whose members may sign in. Entra ID sends the group's object ID."
  type        = string
}
