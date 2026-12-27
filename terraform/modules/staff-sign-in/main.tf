# ---------------------------------------------------------------------------
# Staff sign in with your own identity provider (Entra ID, Okta or anything
# else that speaks OpenID Connect). Google never stores their passwords, and
# someone who leaves the company loses access where you already manage it.
# ---------------------------------------------------------------------------

resource "google_iam_workforce_pool" "staff" {
  parent            = "organizations/${var.organization_id}"
  location          = "global"
  workforce_pool_id = var.pool_id
  display_name      = "Claims staff"
  description       = "Employees who use the claims desk"
  session_duration  = var.session_duration

  # Staff use the web page. Nobody needs a token for scripts.
  access_restrictions {
    disable_programmatic_signin = true
  }
}

resource "google_iam_workforce_pool_provider" "company" {
  workforce_pool_id = google_iam_workforce_pool.staff.workforce_pool_id
  location          = google_iam_workforce_pool.staff.location
  provider_id       = "company"
  display_name      = "Company sign-in"

  # Being an employee isn't enough: only this group gets in.
  attribute_condition = "'${var.staff_group}' in assertion.groups"

  # The agents and the approval page need the email address.
  attribute_mapping = {
    "google.subject"      = "assertion.sub"
    "google.email"        = "assertion.email"
    "google.display_name" = "assertion.name"
    "google.groups"       = "assertion.groups"
  }

  oidc {
    issuer_uri = var.oidc.issuer
    client_id  = var.oidc.client_id

    web_sso_config {
      response_type             = "ID_TOKEN"
      assertion_claims_behavior = "ONLY_ID_TOKEN_CLAIMS"
      additional_scopes         = ["email", "profile", "groups"]
    }
  }
}
