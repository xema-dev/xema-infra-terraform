# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# recovery_window_days is opt-in: no soft-delete policy by default; set, it renders
# both the blob and the container policy with that many days. Versioning keeps
# earlier versions with no end, so the two are refused together.

mock_provider "azurerm" {}

variables {
  name                = "satest"
  region              = "westeurope"
  resource_group_name = "rg"
}

run "default_renders_no_policy" {
  command = plan

  assert {
    condition = (
      length(azurerm_storage_account.this.blob_properties[0].delete_retention_policy) == 0
      && length(azurerm_storage_account.this.blob_properties[0].container_delete_retention_policy) == 0
    )
    error_message = "without recovery_window_days no soft-delete policy is rendered."
  }
}

run "set_renders_both_policies" {
  command = plan

  variables {
    recovery_window_days = 30
  }

  assert {
    condition = (
      azurerm_storage_account.this.blob_properties[0].delete_retention_policy[0].days == 30
      && azurerm_storage_account.this.blob_properties[0].container_delete_retention_policy[0].days == 30
    )
    error_message = "both policies carry the stated days."
  }
}

run "versioning_with_window_refused" {
  command = plan

  variables {
    recovery_window_days = 30
    versioning           = true
  }

  expect_failures = [azurerm_storage_account.this]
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
