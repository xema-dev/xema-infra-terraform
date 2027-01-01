locals {
  create_resource_group = var.resource_group_name == ""
  resource_group_name   = local.create_resource_group ? azurerm_resource_group.this[0].name : var.resource_group_name

  public_read = var.acl == "public-read"

  # Version-level immutability: the account's default policy, inherited by every
  # blob version written to it (this module's containers included).
  immutable = var.immutable_audit != null

  # The checkpoint writer puts blobs under a per-version policy, so it holds the
  # one immutability data action Azure has; the container is made by Terraform,
  # so there is no containers/write.
  # The one definition of the audit-writer role: the resource below and the
  # audit_writer_role output both read it, so a root that defines the role itself
  # holds exactly what this module would have created.
  audit_role = local.immutable ? {
    name    = "${var.name}-audit-writer"
    actions = ["Microsoft.Storage/storageAccounts/blobServices/containers/read"]
    data_actions = [
      "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read",
      "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write",
      "Microsoft.Storage/storageAccounts/blobServices/containers/blobs/immutableStorage/runAsSuperUser/action",
    ]
    not_actions       = []
    not_data_actions  = []
    assignable_scopes = [azurerm_storage_account.this.id]
  } : null
  # An audit store needs no account key (the writer authenticates with its Entra
  # identity), so the key is off unless the caller says otherwise; any other
  # account keeps it on, as before.
  shared_access_key_enabled = var.shared_access_key_enabled == null ? !local.immutable : var.shared_access_key_enabled

  create_audit_role = local.immutable ? var.immutable_audit.create_writer_role : false
}

resource "azurerm_resource_group" "this" {
  count = local.create_resource_group ? 1 : 0

  name     = "${var.name}-rg"
  location = var.region
  tags     = var.tags
}

resource "azurerm_storage_account" "this" {
  name                = var.name
  location            = var.region
  resource_group_name = local.resource_group_name
  tags                = var.tags

  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = var.replication

  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = local.public_read
  public_network_access_enabled   = var.public_network_access_enabled
  shared_access_key_enabled       = local.shared_access_key_enabled

  # Opt-in only: absent (default) leaves the account's rules as Azure sets them.
  dynamic "network_rules" {
    for_each = var.network_rules == null ? [] : [var.network_rules]
    content {
      default_action             = "Deny"
      bypass                     = ["None"]
      virtual_network_subnet_ids = network_rules.value.virtual_network_subnet_ids
    }
  }

  lifecycle {
    # Deleting the account deletes every container and blob (README § Removing).
    prevent_destroy = true

    precondition {
      condition     = var.recovery_window_days == null || !var.versioning || local.immutable
      error_message = "recovery_window_days cannot be combined with versioning = true unless immutable_audit is set: blob versioning keeps earlier versions with no end, so a deleted file would outlive the window. Soft delete already recovers deleted and overwritten objects without versioning. An immutable audit store keeps its versions for the retention it states, not for the window."
    }
    precondition {
      condition     = !local.immutable || local.public_read == false
      error_message = "immutable_audit refuses acl = \"public-read\": an audit store is never readable anonymously."
    }
    precondition {
      condition     = !local.immutable || var.shared_access_key_enabled != true
      error_message = "immutable_audit refuses shared_access_key_enabled = true: the account key can read and write every blob outside Entra role assignments. Leave it unset (off for an audit store)."
    }
    precondition {
      condition     = !local.immutable || var.versioning
      error_message = "immutable_audit needs versioning = true: Azure version-level immutability is built on blob versions."
    }
    precondition {
      condition     = var.network_rules == null || var.public_network_access_enabled
      error_message = "network_rules (VNet service endpoints) needs public_network_access_enabled = true: storage evaluates service-endpoint rules on its public endpoint."
    }
  }

  # Opt-in only: absent (default) sets no policy. Azure creates it Unlocked;
  # locked = true needs the account to exist already (a second apply).
  dynamic "immutability_policy" {
    for_each = local.immutable ? [var.immutable_audit] : []
    content {
      state                         = immutability_policy.value.locked ? "Locked" : "Unlocked"
      period_since_creation_in_days = immutability_policy.value.retention_days
      allow_protected_append_writes = immutability_policy.value.allow_protected_append_writes
    }
  }

  blob_properties {
    versioning_enabled = var.versioning

    # Opt-in only: absent (default) keeps no deleted data. Soft delete recovers a
    # deleted or overwritten blob and a deleted container for this many days.
    dynamic "delete_retention_policy" {
      for_each = var.recovery_window_days == null ? [] : [var.recovery_window_days]
      content {
        days = delete_retention_policy.value
      }
    }
    dynamic "container_delete_retention_policy" {
      for_each = var.recovery_window_days == null ? [] : [var.recovery_window_days]
      content {
        days = container_delete_retention_policy.value
      }
    }

    # Opt-in only: no rules by default. Managed here, so an apply keeps them.
    dynamic "cors_rule" {
      for_each = var.cors_rules
      content {
        allowed_origins    = cors_rule.value.allowed_origins
        allowed_methods    = cors_rule.value.allowed_methods
        allowed_headers    = cors_rule.value.allowed_headers
        exposed_headers    = cors_rule.value.exposed_headers
        max_age_in_seconds = cors_rule.value.max_age
      }
    }
  }
}

resource "azurerm_storage_container" "this" {
  for_each = var.containers

  name                  = each.value
  storage_account_id    = azurerm_storage_account.this.id
  container_access_type = local.public_read ? "blob" : "private"

  # Deleting a container deletes its blobs (README § Removing).
  lifecycle {
    prevent_destroy = true
  }
}

# Least privilege for the writer of the audit store: read and write blob data and
# set a policy on a blob version. No delete action: the role cannot remove a blob or a version, and the policy
# refuses it anyway until the retention ends.
resource "azurerm_role_definition" "audit_writer" {
  count = local.create_audit_role ? 1 : 0

  name        = local.audit_role.name
  scope       = azurerm_storage_account.this.id
  description = "Reads and writes blob data and sets blob version policies in the immutable audit store ${var.name}; cannot delete."

  permissions {
    actions          = local.audit_role.actions
    data_actions     = local.audit_role.data_actions
    not_actions      = local.audit_role.not_actions
    not_data_actions = local.audit_role.not_data_actions
  }

  assignable_scopes = local.audit_role.assignable_scopes
}
