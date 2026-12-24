# Run as: tofu test -test-directory=tests-mock

mock_provider "upcloud" {}

variables {
  name         = "acme-prod-artifacts"
  service_uuid = "00000000-0000-0000-0000-000000000000"
}

run "plain_private_bucket" {
  command = plan

  assert {
    condition     = output.bucket == "acme-prod-artifacts"
    error_message = "the bucket keeps its name."
  }
}

run "public_acl_is_refused" {
  command = plan

  variables {
    acl = "public-read"
  }

  expect_failures = [var.acl]
}

run "versioning_is_refused" {
  command = plan

  variables {
    versioning = true
  }

  expect_failures = [var.versioning]
}

run "recovery_window_is_refused" {
  command = plan

  variables {
    recovery_window_days = 14
  }

  expect_failures = [var.recovery_window_days]
}

run "cors_is_refused" {
  command = plan

  variables {
    cors_rules = [{ allowed_origins = ["*"], allowed_methods = ["GET"] }]
  }

  expect_failures = [var.cors_rules]
}
