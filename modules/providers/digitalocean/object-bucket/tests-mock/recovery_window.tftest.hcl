# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# recovery_window_days is opt-in: unchanged bucket by default; set, it turns
# versioning on and expires noncurrent versions after that many days.

mock_provider "digitalocean" {}

variables {
  name   = "xema-test-bucket"
  region = "fra1"
}

run "default_renders_no_rule" {
  command = plan

  assert {
    condition = (
      length(digitalocean_spaces_bucket.this.lifecycle_rule) == 0
      && digitalocean_spaces_bucket.this.versioning[0].enabled == false
    )
    error_message = "without recovery_window_days there is no lifecycle rule and versioning stays off."
  }
}

run "versioning_alone_has_no_rule" {
  command = plan

  variables {
    versioning = true
  }

  assert {
    condition = (
      length(digitalocean_spaces_bucket.this.lifecycle_rule) == 0
      && digitalocean_spaces_bucket.this.versioning[0].enabled == true
    )
    error_message = "versioning = true without the window stays as before."
  }
}

run "set_enables_versioning_and_expiry" {
  command = plan

  variables {
    recovery_window_days = 30
  }

  assert {
    condition = (
      digitalocean_spaces_bucket.this.versioning[0].enabled == true
      && digitalocean_spaces_bucket.this.lifecycle_rule[0].enabled == true
      && [for e in digitalocean_spaces_bucket.this.lifecycle_rule[0].noncurrent_version_expiration : e.days] == [30]
    )
    error_message = "the window enables versioning and expires noncurrent versions after the stated days."
  }
}

run "zero_refused" {
  command = plan

  variables {
    recovery_window_days = 0
  }

  expect_failures = [var.recovery_window_days]
}

run "negative_refused" {
  command = plan

  variables {
    recovery_window_days = -1
  }

  expect_failures = [var.recovery_window_days]
}

run "fraction_refused" {
  command = plan

  variables {
    recovery_window_days = 1.5
  }

  expect_failures = [var.recovery_window_days]
}

run "too_large_refused" {
  command = plan

  variables {
    recovery_window_days = 366
  }

  expect_failures = [var.recovery_window_days]
}
