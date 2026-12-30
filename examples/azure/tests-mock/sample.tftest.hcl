# Every sample tfvars of this directory plans as published. Run once per sample
# (tooling/ci/test-examples.sh):
#   tofu test -test-directory=tests-mock -var-file=terraform.tfvars.example
#
# Two runs, because a mock replaces only the providers of the module under
# test, not those a called module configures: the first checks that the root
# takes the sample, the second that the stack plans its values.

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

run "the_root_accepts_the_sample" {
  command = plan

  # Nothing of the called module is planned: only the root's own variables.
  plan_options {
    target = [terraform_data.none]
  }
}

run "the_stack_plans_the_sample" {
  command = plan

  module {
    source = "../../stacks/azure/xema-substrate"
  }

  # A mock gives every Key Vault the same id, and the stack refuses two secret
  # boundaries that share a vault: planned with one.
  variables {
    secret_store_boundaries = {
      dev = { namespaces = ["acme-dev"], vault_name = "acme-dev-kv-secrets" }
    }
  }
}
