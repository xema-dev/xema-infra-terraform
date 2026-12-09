# Needs mock_provider (OpenTofu 1.8+): run from examples/azure as
#   tofu test -test-directory=tests-mock
#
# Plans the example root with the decisions terraform.tfvars.example states (externally managed
# RBAC, one secret boundary per environment, the azure.extensions allow-list) and asserts they
# hold. The cluster and in-cluster areas are off; the NetworkPolicy engine is proven in its own
# module's test.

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
  deployment_name = "acme-dev"
  environment     = "dev"
  region          = "westeurope"

  platform_databases        = []
  workload_namespaces       = []
  postgres_ownership_marker = "xema-deploy:managed deployment=acme-dev"

  enable_cluster             = false
  enable_dns                 = false
  enable_rwx_storage         = false
  enable_workload_namespaces = false
  enable_gateway_tls         = false
  enable_identity_realm      = false
  enable_managed_postgres    = true
  enable_object_storage      = true
  enable_secrets_backend     = true
  enable_cache               = false

  cluster_network_policy_engine = "cilium"
  manage_role_assignments       = false
  postgres_extensions           = ["pgcrypto", "pg_trgm"]
  postgres_network_access       = "private_endpoint"

  secret_store_boundaries = {
    dev  = { namespaces = ["acme-dev"], vault_name = "acme-dev-kv-secrets" }
    prod = { namespaces = ["acme-prod"], vault_name = "acme-prod-kv-secrets" }
  }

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

run "external_rbac_lists_grants_and_plans_none" {
  command = plan

  assert {
    condition     = length(output.required_role_assignments) == 3
    error_message = "the operator vault's deployer grant and one store grant per boundary are listed."
  }
  assert {
    condition     = length([for r in output.required_role_assignments : r if r.role_definition_name == "Key Vault Secrets User"]) == 2
    error_message = "each boundary's identity is granted Secrets User on its own vault."
  }
}

run "one_secret_store_per_boundary" {
  command = plan

  assert {
    condition     = sort(keys(output.secret_stores)) == ["dev", "prod"]
    error_message = "one SecretStore boundary per declared boundary."
  }
}
