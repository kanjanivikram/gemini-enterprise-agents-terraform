mock_provider "google" {
  mock_resource "google_iam_workforce_pool" {
    defaults = { name = "locations/global/workforcePools/acme-staff" }
  }
}

variables {
  organization_id = "42"
  pool_id         = "acme-staff"
  staff_group     = "claims-staff"
  oidc            = { issuer = "https://login.example.com", client_id = "app" }
}

run "only_the_staff_group_gets_in" {
  command = apply

  assert {
    condition     = google_iam_workforce_pool_provider.company.attribute_condition == "'claims-staff' in assertion.groups"
    error_message = "Without the condition, every account in the identity provider could sign in."
  }

  assert {
    condition     = google_iam_workforce_pool.staff.access_restrictions[0].disable_programmatic_signin
    error_message = "Staff need the web page, not tokens."
  }

  assert {
    condition     = output.staff == "principalSet://iam.googleapis.com/locations/global/workforcePools/acme-staff/group/claims-staff"
    error_message = "Roles go to the group, not to the whole pool."
  }
}

run "plain_http_is_refused" {
  command = plan

  variables {
    oidc = { issuer = "http://login.example.com", client_id = "app" }
  }

  expect_failures = [var.oidc]
}
