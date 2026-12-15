# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# rwx_recovery_window_days is off by default (nothing new is planned and the StorageClass is the
# same). Set, it needs the RWX storage area and snapshot namespaces that the stack's roster holds.
# The cluster is read, not created; the other cloud areas are off.

mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "00000000-0000-0000-0000-000000000000"
      object_id = "00000000-0000-0000-0000-000000000001"
    }
  }
  mock_data "azurerm_kubernetes_cluster" {
    defaults = {
      oidc_issuer_url = "https://oidc.example/issuer/"
    }
  }
  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      principal_id = "00000000-0000-0000-0000-000000000002"
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
    }
  }
  mock_resource "azurerm_key_vault" {
    defaults = {
      id        = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv"
      vault_uri = "https://kv.vault.azure.net/"
    }
  }
  mock_resource "azurerm_storage_account" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/sa"
    }
  }
  mock_resource "azurerm_redis_cache" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Cache/redis/redis"
    }
  }
  mock_resource "azurerm_postgresql_flexible_server" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/pg"
    }
  }
}
mock_provider "postgresql" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "keycloak" {}

variables {
  deployment_name     = "acme-dev"
  environment         = "dev"
  region              = "westeurope"
  resource_group_name = "rg"
  platform_databases  = []
  workload_namespaces = ["apps-a", "apps-b"]

  enable_cluster             = false
  enable_dns                 = false
  enable_rwx_storage         = true
  enable_workload_namespaces = true
  enable_gateway_tls         = false
  enable_identity_realm      = false

  enable_managed_postgres = false
  postgres_network_access = "private_endpoint"
  enable_object_storage   = false
  enable_secrets_backend  = false
  enable_cache            = false

  network = {
    resource_group_name        = "net-rg"
    vnet_id                    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/virtualNetworks/vnet"
    aks_subnet_id              = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/aks"
    postgres_subnet_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pg"
    private_endpoint_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pe"
    private_dns_zone_ids = {
      vault    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/privateDnsZones/privatelink.vaultcore.azure.net"
      blob     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
      redis    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/privateDnsZones/privatelink.redis.cache.windows.net"
      postgres = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
    }
  }
}

run "off_by_default_plans_nothing_new" {
  command = plan

  assert {
    condition     = length(module.rwx_storage) == 1 && length(module.rwx_storage[0].snapshot_class_name == null ? [] : [1]) == 0
    error_message = "the storage area is planned and no snapshot class is."
  }
  assert {
    condition     = output.rwx_recovery_window_days == null && output.rwx_snapshot_age_command == null
    error_message = "with no window the recovery outputs are null."
  }
}

run "on_schedules_the_listed_namespaces" {
  command = plan

  variables {
    rwx_recovery_window_days = 14
    rwx_snapshot_namespaces  = ["apps-a", "apps-b"]
  }

  assert {
    condition     = output.rwx_recovery_window_days == 14 && module.rwx_storage[0].snapshot_class_name == "xema-rwx-recovery"
    error_message = "the window and the snapshot class are reported."
  }
  assert {
    condition     = strcontains(output.rwx_snapshot_age_command, "xema.io/driver") && strcontains(output.rwx_snapshot_age_command, "apps-a")
    error_message = "the read command names the claim label and the namespaces."
  }
}

run "namespace_outside_the_roster_refused" {
  command = plan

  variables {
    rwx_recovery_window_days = 14
    rwx_snapshot_namespaces  = ["apps-a", "elsewhere"]
  }

  expect_failures = [terraform_data.input_guards]
}

run "rwx_storage_disabled_refused" {
  command = plan

  variables {
    enable_rwx_storage       = false
    rwx_recovery_window_days = 14
    rwx_snapshot_namespaces  = ["apps-a"]
  }

  expect_failures = [terraform_data.input_guards]
}

run "zero_days_refused" {
  command = plan

  variables {
    rwx_recovery_window_days = 0
  }

  expect_failures = [var.rwx_recovery_window_days]
}

run "storage_class_names_the_node_subnet" {
  command = plan

  assert {
    condition = (
      module.rwx_storage[0].storage_class_parameters["vnetResourceGroup"] == "net-rg" &&
      module.rwx_storage[0].storage_class_parameters["vnetName"] == "vnet" &&
      module.rwx_storage[0].storage_class_parameters["subnetName"] == "aks" &&
      module.rwx_storage[0].storage_class_parameters["protocol"] == "nfs"
    )
    error_message = "the StorageClass names the node subnet (vnetResourceGroup, vnetName, subnetName) so no other subnet is touched."
  }
}
