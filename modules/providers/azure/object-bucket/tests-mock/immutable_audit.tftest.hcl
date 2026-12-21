# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# immutable_audit is opt-in: with it unset no policy and no role are planned; set,
# the account carries a version-level default retention, versioning is required,
# and the audit-writer role holds containers read and blob read, write and runAsSuperUser (never delete).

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

run "append_writes_pass_through_unlocked" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 30, allow_protected_append_writes = true }
  }

  assert {
    condition     = azurerm_storage_account.this.immutability_policy[0].state == "Unlocked" && azurerm_storage_account.this.immutability_policy[0].allow_protected_append_writes
    error_message = "allow_protected_append_writes renders with locked = false too."
  }
}

# The provider (not this mock) refuses Locked on a create at plan time
# ("initial value of immutability_policy.0.state can be either Disabled or
# Unlocked") and updates Unlocked to Locked in place, so the module only has to
# keep the account and role unchanged apart from the state. The mock does not run
# the provider's checks: this proves the module's side of the second apply.
run "unlocked_first" {
  command = apply

  variables {
    versioning      = true
    immutable_audit = { retention_days = 30 }
  }

  assert {
    condition     = azurerm_storage_account.this.immutability_policy[0].state == "Unlocked"
    error_message = "the first apply is Unlocked."
  }
}

run "then_locked_changes_only_the_state" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 30, locked = true }
  }

  assert {
    condition = (
      azurerm_storage_account.this.immutability_policy[0].state == "Locked"
      && azurerm_storage_account.this.immutability_policy[0].period_since_creation_in_days == 30
      && azurerm_storage_account.this.name == "satest"
      && azurerm_role_definition.audit_writer[0].name == "satest-audit-writer"
    )
    error_message = "locking changes the policy state of the same account; its name, retention and role stay."
  }
}

run "role_has_no_delete_and_no_container_write" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 365 }
  }

  assert {
    condition = (
      !anytrue([for a in setunion(azurerm_role_definition.audit_writer[0].permissions[0].actions, azurerm_role_definition.audit_writer[0].permissions[0].data_actions) : endswith(a, "/delete") || endswith(a, "containers/write")])
      && azurerm_role_definition.audit_writer[0].name == "satest-audit-writer"
      && toset(azurerm_role_definition.audit_writer[0].permissions[0].data_actions) == toset([
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/immutableStorage/runAsSuperUser/action",
      ])
      && toset(azurerm_role_definition.audit_writer[0].permissions[0].actions) == toset(["Microsoft.Storage/storageAccounts/blobServices/containers/read"])
    )
    error_message = "the role holds containers read, and blob read, write and runAsSuperUser data actions."
  }

  assert {
    condition = (
      toset(output.audit_writer_role.data_actions) == toset(azurerm_role_definition.audit_writer[0].permissions[0].data_actions)
      && toset(output.audit_writer_role.actions) == toset(azurerm_role_definition.audit_writer[0].permissions[0].actions)
      && output.audit_writer_role.name == azurerm_role_definition.audit_writer[0].name
    )
    error_message = "the audit_writer_role output is what the role resource holds."
  }
}

run "role_defined_elsewhere" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 365, create_writer_role = false }
  }

  assert {
    condition     = length(azurerm_role_definition.audit_writer) == 0 && output.audit_writer_role_definition_id == null
    error_message = "create_writer_role = false creates no role definition and no role id."
  }

  assert {
    condition = (
      output.audit_writer_role.name == "satest-audit-writer"
      && toset(output.audit_writer_role.actions) == toset(["Microsoft.Storage/storageAccounts/blobServices/containers/read"])
      && toset(output.audit_writer_role.data_actions) == toset([
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write",
        "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/immutableStorage/runAsSuperUser/action",
      ])
      && length(output.audit_writer_role.not_actions) == 0
      && length(output.audit_writer_role.not_data_actions) == 0
      && output.audit_writer_role.assignable_scopes == [azurerm_storage_account.this.id]
    )
    error_message = "the output carries the role the module would have created."
  }
}

run "default_has_no_role_output" {
  command = plan

  assert {
    condition     = output.audit_writer_role == null
    error_message = "without immutable_audit the role output is null."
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

run "audit_account_defaults_to_no_account_key" {
  command = plan

  variables {
    versioning      = true
    immutable_audit = { retention_days = 365 }
  }

  assert {
    condition     = azurerm_storage_account.this.shared_access_key_enabled == false
    error_message = "an audit account has the account key off when nothing is set."
  }
}

run "other_accounts_keep_the_account_key" {
  command = plan

  assert {
    condition     = azurerm_storage_account.this.shared_access_key_enabled == true
    error_message = "an account without immutable_audit keeps the account key on by default."
  }
}

run "other_accounts_may_turn_the_account_key_off" {
  command = plan

  variables {
    shared_access_key_enabled = false
  }

  assert {
    condition     = azurerm_storage_account.this.shared_access_key_enabled == false
    error_message = "an explicit false is kept."
  }
}

run "audit_account_with_explicit_key_refused" {
  command = plan

  variables {
    versioning                = true
    shared_access_key_enabled = true
    immutable_audit           = { retention_days = 365 }
  }

  expect_failures = [azurerm_storage_account.this]
}

run "audit_account_public_read_refused" {
  command = plan

  variables {
    versioning      = true
    acl             = "public-read"
    immutable_audit = { retention_days = 365 }
  }

  expect_failures = [azurerm_storage_account.this]
}
