# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# A stack that creates Postgres roles refuses to plan without the installation's
# ownership marker (`xema installation import` refuses an unmarked role as
# foreign); one that creates no role needs none. With it, every role carries
# the marker as its comment, on a created server and on a consumed one alike.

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



run "managed_postgres_marks_every_role" {
  command = plan

  assert {
    condition = (
      toset(keys(module.postgres[0].role_ownership_markers)) == toset(["acme_dev", "acme_dev_provisioner"])
      && alltrue([for marker in values(module.postgres[0].role_ownership_markers) : marker == "xema-deploy:managed deployment=acme-dev"])
    )
    error_message = "every role of the created server must carry postgres_ownership_marker, verbatim."
  }
}

run "org_provisioner_enabled_creates_its_role_marked_and_with_a_password" {
  command = plan

  variables {
    postgres_org_provisioner_role = "enabled"
  }

  assert {
    condition = (
      toset(keys(module.postgres[0].role_ownership_markers)) == toset(["acme_dev", "acme_dev_provisioner", "acme_dev_org_provisioner"])
      && module.postgres[0].role_ownership_markers["acme_dev_org_provisioner"] == "xema-deploy:managed deployment=acme-dev"
      && contains(keys(nonsensitive(module.postgres[0].role_passwords)), "acme_dev_org_provisioner")
    )
    error_message = "enabled, the org provisioner is a marked role with a generated password, beside the app and provisioner roles."
  }
}

run "org_provisioner_disabled_creates_nothing" {
  command = plan

  assert {
    condition     = !contains(keys(nonsensitive(module.postgres[0].role_passwords)), "acme_dev_org_provisioner")
    error_message = "by default no org provisioner role or password is created."
  }
}

run "org_provisioner_is_granted_no_platform_database_on_a_created_server" {
  command = plan

  variables {
    platform_databases            = ["identity"]
    postgres_org_provisioner_role = "enabled"
  }

  assert {
    condition = (
      !contains(keys(module.postgres[0].connect_grants), "acme_dev_org_provisioner")
      && contains(keys(module.postgres[0].connect_grants), "acme_dev")
      && contains(keys(module.postgres[0].connect_grants), "acme_dev_provisioner")
    )
    error_message = "the org provisioner must be absent from the created server's connect grants; the app and provisioner roles keep theirs."
  }
}

run "org_provisioner_is_granted_no_platform_database_on_a_consumed_server" {
  command = plan

  variables {
    enable_managed_postgres                       = false
    platform_databases                            = ["identity"]
    postgres_org_provisioner_role                 = "enabled"
    existing_postgres_host                        = "pg.example"
    existing_postgres_admin_login                 = "pgadmin"
    existing_postgres_admin_password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/shared"
  }

  assert {
    condition = (
      !contains(keys(module.postgres_tenancy[0].connect_grants), "acme_dev_org_provisioner")
      && contains(keys(module.postgres_tenancy[0].connect_grants), "acme_dev")
    )
    error_message = "the org provisioner must be absent from a consumed server's connect grants."
  }
}

run "consumed_postgres_marks_every_role" {
  command = plan

  variables {
    enable_managed_postgres                       = false
    platform_databases                            = ["identity"]
    existing_postgres_host                        = "pg.example"
    existing_postgres_admin_login                 = "pgadmin"
    existing_postgres_admin_password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/shared"
  }

  assert {
    condition = (
      toset(keys(module.postgres_tenancy[0].role_ownership_markers)) == toset(["acme_dev", "acme_dev_provisioner"])
      && alltrue([for marker in values(module.postgres_tenancy[0].role_ownership_markers) : marker == "xema-deploy:managed deployment=acme-dev"])
    )
    error_message = "every role ensured on a consumed server must carry postgres_ownership_marker, verbatim."
  }
}

run "a_stack_that_creates_roles_refuses_no_marker" {
  command = plan

  variables {
    postgres_ownership_marker = null
  }

  expect_failures = [terraform_data.postgres_ownership_marker]
}

run "a_stack_that_creates_no_role_needs_no_marker" {
  command = plan

  variables {
    enable_managed_postgres   = false
    platform_databases        = []
    postgres_ownership_marker = null
  }

  assert {
    condition     = length(module.postgres) == 0 && length(module.postgres_tenancy) == 0
    error_message = "with no role created, no tenancy is instantiated and no marker is required."
  }
}

run "pooler_grants_with_no_tenancy_are_reported" {
  command = plan

  variables {
    enable_managed_postgres     = false
    platform_databases          = []
    postgres_ownership_marker   = null
    postgres_pooler_auth_grants = { owner = "acme_pooler_auth_owner", database = "acme_pooler_auth", sql = "SELECT 1;" }
  }

  expect_failures = [check.postgres_tenancy_inputs_without_databases]
}

run "scoped_pool_admin_with_no_tenancy_is_reported" {
  command = plan

  variables {
    enable_managed_postgres    = false
    platform_databases         = []
    postgres_ownership_marker  = null
    postgres_scoped_pool_admin = { database = "acme_biomes", password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv", password_secret_name = "pool-admin" }
  }

  assert {
    condition     = length(data.azurerm_key_vault_secret.postgres_pool_admin_password) == 0
    error_message = "a pool admin that is not created must not read its Key Vault secret."
  }

  expect_failures = [check.postgres_tenancy_inputs_without_databases]
}

run "pooler_auth_with_no_tenancy_is_reported" {
  command = plan

  variables {
    enable_managed_postgres   = false
    platform_databases        = []
    postgres_ownership_marker = null
    postgres_pooler_auth      = { auth_user = "acme_pooler_auth", owner = "acme_pooler_auth_owner", database = "acme_pooler_auth", connection_limit = 3, bootstrap_sql = "SELECT 1;", database_sql = "SELECT 1;" }
  }

  expect_failures = [check.postgres_tenancy_inputs_without_databases]
}

run "pooler_auth_password_with_no_tenancy_is_reported" {
  command = plan

  variables {
    enable_managed_postgres       = false
    platform_databases            = []
    postgres_ownership_marker     = null
    postgres_pooler_auth_password = "not-a-real-password"
  }

  expect_failures = [check.postgres_tenancy_inputs_without_databases]
}

run "extension_template_with_no_tenancy_is_reported" {
  command = plan

  variables {
    enable_managed_postgres     = false
    platform_databases          = []
    postgres_ownership_marker   = null
    postgres_extension_template = { name = "acme_dev_extension_template" }
  }

  expect_failures = [check.postgres_tenancy_inputs_without_databases]
}

run "unowned_roles_plan_with_no_marker_and_no_stamp" {
  command = plan

  variables {
    postgres_role_ownership   = "unowned"
    postgres_ownership_marker = null
  }

  assert {
    condition     = length(module.postgres[0].role_ownership_markers) == 0
    error_message = "unowned roles must carry no marker."
  }
}

run "unowned_with_a_marker_is_refused" {
  command = plan

  variables {
    postgres_role_ownership = "unowned"
  }

  expect_failures = [terraform_data.postgres_ownership_marker]
}

run "an_unknown_role_ownership_is_refused" {
  command = plan

  variables {
    postgres_role_ownership = "shared"
  }

  expect_failures = [var.postgres_role_ownership]
}

run "installation_without_a_marker_is_still_refused" {
  command = plan

  variables {
    postgres_role_ownership   = "installation"
    postgres_ownership_marker = null
  }

  expect_failures = [terraform_data.postgres_ownership_marker]
}

# postgres_required_connections guards the created server's explicit max_connections.
# No plan_options.target: target skips validation and preconditions' reach.
run "required_connections_null_changes_nothing" {
  command = plan

  variables {
    postgres_parameters = { max_connections = "100" }
  }

  assert {
    condition     = terraform_data.postgres_ownership_marker.input == "xema-deploy:managed deployment=acme-dev"
    error_message = "null postgres_required_connections must not alter the plan."
  }
}

run "required_connections_at_or_below_max_passes" {
  command = plan

  variables {
    postgres_parameters           = { max_connections = "429" }
    postgres_required_connections = 429
  }

  assert {
    condition     = module.postgres[0].role_ownership_markers != null
    error_message = "required 429 against max_connections 429 must plan."
  }
}

run "required_connections_above_max_is_refused" {
  command = plan

  variables {
    postgres_parameters           = { max_connections = "429" }
    postgres_required_connections = 430
  }

  expect_failures = [terraform_data.postgres_ownership_marker]
}

run "extension_template_is_created_on_a_created_server" {
  command = plan

  variables {
    platform_databases          = ["identity"]
    postgres_extension_template = { name = "acme_dev_extension_template", extensions = ["pg_trgm"] }
  }

  assert {
    condition = (
      module.postgres[0].extension_template.name == "acme_dev_extension_template"
      && toset(module.postgres[0].extension_template.extensions) == toset(["pg_trgm"])
    )
    error_message = "the roster's extension template must reach the tenancy module on a created server."
  }
}

run "extension_template_is_created_on_a_consumed_server" {
  command = plan

  variables {
    enable_managed_postgres                       = false
    platform_databases                            = ["identity"]
    postgres_extension_template                   = { name = "acme_dev_extension_template", extensions = ["pg_trgm"] }
    existing_postgres_host                        = "pg.example"
    existing_postgres_admin_login                 = "pgadmin"
    existing_postgres_admin_password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/shared"
  }

  assert {
    condition     = module.postgres_tenancy[0].extension_template.name == "acme_dev_extension_template"
    error_message = "the roster's extension template must reach the tenancy module on a consumed server."
  }
}

run "extension_template_of_another_deployment_is_refused" {
  command = plan

  variables {
    platform_databases          = ["identity"]
    postgres_extension_template = { name = "other_extension_template", extensions = [] }
  }

  expect_failures = [terraform_data.postgres_extension_template_name]
}

# The pool admin's password is read from Key Vault once wherever a tenancy
# creates the pool admin, on a created server and on a consumed one.
run "scoped_pool_admin_reads_its_secret_once_on_a_created_server" {
  command = plan

  variables {
    platform_databases         = ["biomes"]
    postgres_scoped_pool_admin = { database = "biomes", password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv", password_secret_name = "pool-admin" }
  }

  assert {
    condition     = length(data.azurerm_key_vault_secret.postgres_pool_admin_password) == 1
    error_message = "a pool admin on a created server must read its Key Vault secret once."
  }
}

run "scoped_pool_admin_reads_its_secret_once_on_a_consumed_server" {
  command = plan

  variables {
    enable_managed_postgres                       = false
    platform_databases                            = ["biomes"]
    postgres_scoped_pool_admin                    = { database = "biomes", password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv", password_secret_name = "pool-admin" }
    existing_postgres_host                        = "pg.example"
    existing_postgres_admin_login                 = "pgadmin"
    existing_postgres_admin_password_key_vault_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/shared"
  }

  assert {
    condition     = length(data.azurerm_key_vault_secret.postgres_pool_admin_password) == 1
    error_message = "a pool admin on a consumed server must read its Key Vault secret once."
  }
}

run "an_extension_database_is_pinned_before_the_provider_signs_in" {
  command = plan

  variables {
    extensions = { acme = { managed_databases = { main = { database = "acme_ext", owner = "acme_ext" } } } }
  }

  assert {
    condition = (
      toset(keys(terraform_data.extension_database_session)) == toset(["acme/main"])
      && terraform_data.extension_database_session["acme/main"].input.database == "acme_ext"
      && terraform_data.extension_database_session["acme/main"].input.role == "pgadmin"
      && terraform_data.extension_database_session["acme/main"].input.host == "acme-dev-pg.postgres.database.azure.com"
      && terraform_data.extension_database_session["acme/main"].input.sql == "ALTER ROLE :\"role\" IN DATABASE :\"database\" SET search_path = pg_catalog;"
      && terraform_data.extension_database_session["acme/main"].triggers_replace.statements == sha256(terraform_data.extension_database_session["acme/main"].input.sql)
      && terraform_data.extension_database_session["acme/main"].input.port == 5432
      && terraform_data.extension_database_session["acme/main"].input.maintenance_database == "postgres"
      && terraform_data.extension_database_session["acme/main"].triggers_replace.port == 5432
      && terraform_data.extension_database_session["acme/main"].triggers_replace.maintenance_database == "postgres"
    )
    error_message = "every extension database must have the server admin's sessions pinned, on the server the provider connects to, and pinned again when the statement changes."
  }
}
