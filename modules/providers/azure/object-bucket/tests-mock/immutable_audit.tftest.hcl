# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# immutable_audit is opt-in: with it unset no policy and no role are planned; set,
# the account carries a version-level default retention, versioning is required,
# and the audit-writer role holds blob read and write only (never delete).

mock_provider "azurerm" {
  # The role scope is validated as an ARM id, which the mock does not invent.
  override_resource {
    target = azurerm_storage_account.this
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/satest"
    }
  }
}

variables {
  name                = "satest"
  region              = "westeurope"
  resource_group_name = "rg"
}

run "default_has_no_policy_or_role" {
  command = plan

  assert {
    condition     = length(azurerm_storage_account.this.immutability_policy) == 0 && length(azurerm_role_definition.audit_writer) == 0
    error_message = "without immutable_audit no immutability policy and no role are planned."
  }
}

run "renders_unlocked_policy_and_versioning" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 365 }
  }

  assert {
    condition = (
      azurerm_storage_account.this.blob_properties[0].versioning_enabled
      && azurerm_storage_account.this.immutability_policy[0].state == "Unlocked"
      && azurerm_storage_account.this.immutability_policy[0].period_since_creation_in_days == 365
      && azurerm_storage_account.this.immutability_policy[0].allow_protected_append_writes == false
    )
    error_message = "the account is versioned with an Unlocked 365-day default policy."
  }
}

run "locked_is_opt_in" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 30, locked = true, allow_protected_append_writes = true }
  }

  assert {
    condition     = azurerm_storage_account.this.immutability_policy[0].state == "Locked" && azurerm_storage_account.this.immutability_policy[0].allow_protected_append_writes
    error_message = "locked = true renders Locked, and append writes pass through."
  }
}

run "role_reads_and_writes_without_delete" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 365 }
  }

  assert {
    condition = (
      azurerm_role_definition.audit_writer[0].name == "satest-audit-writer"
      && toset(azurerm_role_definition.audit_writer[0].permissions[0].data_actions) == toset([
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write",
      ])
      && length(azurerm_role_definition.audit_writer[0].permissions[0].actions) == 0
    )
    error_message = "the role holds blob read and write data actions only."
  }
}

run "per_blob_policy_adds_run_as_super_user" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 365, per_blob_policy = true }
  }

  assert {
    condition = (
      contains(azurerm_role_definition.audit_writer[0].permissions[0].data_actions, "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/immutableStorage/runAsSuperUser/action")
      && !anytrue([for a in azurerm_role_definition.audit_writer[0].permissions[0].data_actions : endswith(a, "/delete")])
    )
    error_message = "per_blob_policy adds runAsSuperUser and still no delete."
  }
}

run "immutable_with_recovery_window_allowed" {
  command = plan

  variables {
    versioning           = true
    recovery_window_days = 14
    immutable_audit      = { retention_days = 365 }
  }

  assert {
    condition     = azurerm_storage_account.this.blob_properties[0].delete_retention_policy[0].days == 14 && azurerm_storage_account.this.blob_properties[0].versioning_enabled
    error_message = "soft delete and versioning coexist on an immutable audit store."
  }
}

run "without_versioning_refused" {
  command = plan

  variables {
    immutable_audit = { retention_days = 365 }
  }

  expect_failures = [azurerm_storage_account.this]
}

run "zero_retention_refused" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 0 }
  }

  expect_failures = [var.immutable_audit]
}
