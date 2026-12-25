# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# postgres_role_options is merged over the stack's own role options per role
# and per attribute: null keeps today's options, a stated value overrides.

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
  workload_namespaces = []

  enable_cluster             = false
  enable_dns                 = false
  enable_rwx_storage         = false
  enable_workload_namespaces = false
  enable_gateway_tls         = false
  enable_identity_realm      = false

  enable_managed_postgres   = true
  postgres_ownership_marker = "xema-deploy:managed deployment=acme-dev"
  postgres_network_access   = "private_endpoint"
  enable_object_storage     = true
  enable_secrets_backend    = true
  enable_cache              = true
  secret_store_boundaries = {
    app = { namespaces = ["app"], vault_name = "acme-dev-app" }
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

run "null_keeps_the_stack_options" {
  command = plan

  variables {
    postgres_org_provisioner_role = "enabled"
  }

  assert {
    condition = (
      module.postgres[0].role_settings["acme_dev_org_provisioner"].connection_limit == 7
      && module.postgres[0].role_settings["acme_dev_org_provisioner"].create_role
      && module.postgres[0].role_settings["acme_dev"].connection_limit == -1
    )
    error_message = "without postgres_role_options the org provisioner keeps connection_limit 7 and the app role stays unlimited."
  }
}

run "stated_limits_override_the_app_and_org_provisioner_roles" {
  command = plan

  variables {
    postgres_org_provisioner_role = "enabled"
    postgres_role_options = {
      acme_dev                 = { connection_limit = 20 }
      acme_dev_org_provisioner = { connection_limit = 12 }
    }
  }

  assert {
    condition = (
      module.postgres[0].role_settings["acme_dev"].connection_limit == 20
      && module.postgres[0].role_settings["acme_dev_org_provisioner"].connection_limit == 12
      && module.postgres[0].role_settings["acme_dev_org_provisioner"].create_role
      && module.postgres[0].role_settings["acme_dev_org_provisioner"].create_database
    )
    error_message = "a stated connection_limit overrides per role; the attributes it leaves unset keep the stack's options."
  }
}

run "a_valid_postgres_firewall_rule_reaches_the_server" {
  command = plan

  variables {
    postgres_network_access        = "public"
    postgres_public_firewall_rules = { office = { start_ip_address = "203.0.113.0", end_ip_address = "203.0.113.255" } }
  }

  assert {
    condition = (module.postgres[0].public_firewall_rules
    == { office = { start_ip_address = "203.0.113.0", end_ip_address = "203.0.113.255" } })
    error_message = "the stack's firewall rules must be the ones created on the server"
  }
}
