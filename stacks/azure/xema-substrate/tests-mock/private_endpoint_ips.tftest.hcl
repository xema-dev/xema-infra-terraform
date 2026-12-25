# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# The Postgres and object-storage private endpoints' addresses are bound into
# the `substrate` output, so a consumer derives its egress from what Azure
# allocated instead of a hand-typed address. The endpoint module is overridden:
# the mock provider cannot allocate an address, and the assertions are on the
# stack's own wiring. Under override_module the value is only known at apply.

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

# The server and its roles are not the subject, and an apply would run the role
# marker's local-exec against a host that does not exist.
override_module {
  target = module.postgres
  outputs = {
    cluster_id             = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/pg"
    host                   = "acme-dev-pg.postgres.database.azure.com"
    port                   = 5432
    uri                    = "postgres://pgadmin:x@acme-dev-pg.postgres.database.azure.com:5432/postgres?sslmode=require"
    role_passwords         = {}
    role_ownership_markers = {}
    databases              = []
    resource_group_name    = "rg"
    private_dns_zone_id    = null
    connect_grants         = {}
    extension_template     = null
    ca_certificate         = "test-ca"
    administrator_login    = "pgadmin"
    administrator_password = "x"
  }
}

run "private_endpoint_addresses_are_bound" {
  command = apply

  # override_module takes a module call address, so every instance returns this
  # one address; the assertions are on the stack's wiring, not on the allocation.
  override_module {
    target = module.private_endpoint
    outputs = {
      id                 = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net-rg/providers/Microsoft.Network/privateEndpoints/pe"
      private_ip_address = "10.20.30.4"
    }
  }

  assert {
    condition     = output.postgres_ca_certificate == "test-ca"
    error_message = "the server's CA bundle must be passed on."
  }

  assert {
    condition     = output.substrate.postgres_private_ip == "10.20.30.4"
    error_message = "substrate.postgres_private_ip is the private endpoint's allocated address."
  }
  assert {
    condition     = output.substrate.blob_private_ip == "10.20.30.4"
    error_message = "substrate.blob_private_ip is the object-storage private endpoint's allocated address."
  }
}

run "private_network_access_has_no_postgres_endpoint" {
  command = apply

  variables {
    postgres_network_access = "private"
  }

  assert {
    condition     = output.substrate.postgres_private_ip == null
    error_message = "no Postgres private endpoint: postgres_private_ip is null."
  }
}

run "public_network_access_has_no_postgres_endpoint" {
  command = apply

  variables {
    postgres_network_access = "public"
  }

  assert {
    condition     = output.substrate.postgres_private_ip == null
    error_message = "no Postgres private endpoint: postgres_private_ip is null."
  }
}

run "a_consumed_server_outputs_the_same_roots" {
  command = plan

  variables {
    enable_managed_postgres                       = false
    existing_postgres_host                        = "pg.postgres.database.azure.com"
    existing_postgres_admin_login                 = "pgadmin"
    existing_postgres_admin_password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/shared"
  }

  assert {
    condition     = startswith(output.postgres_ca_certificate, "-----BEGIN CERTIFICATE-----\n")
    error_message = "a consumed Flexible Server is verified with the public roots."
  }
}

run "no_server_no_ca" {
  command = plan

  variables {
    enable_managed_postgres = false
  }

  assert {
    condition     = output.postgres_ca_certificate == null
    error_message = "neither created nor consumed: there is no CA to output."
  }
}

run "an_open_postgres_firewall_rule_is_refused" {
  command = plan

  variables {
    postgres_public_firewall_rules = { azure = { start_ip_address = "0.0.0.0", end_ip_address = "0.0.0.0" } }
  }

  expect_failures = [var.postgres_public_firewall_rules]
}
