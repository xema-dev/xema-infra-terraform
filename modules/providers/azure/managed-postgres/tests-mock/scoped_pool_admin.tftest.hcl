# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# scoped_pool_admin is threaded to modules/postgres-tenancy, and a created
# server below PostgreSQL 16 refuses it at plan: before 16 CREATEROLE is
# cluster-wide (XEMA-13169).

mock_provider "azurerm" {
  mock_resource "azurerm_postgresql_flexible_server" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/pg"
    }
  }
}
mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  name                       = "pg-test"
  region                     = "westeurope"
  engine_version             = "16"
  size                       = "B_Standard_B2s"
  network_access             = "public"
  roles                      = ["acme_dev"]
  databases                  = ["acme_dev_biomes"]
  database_owners            = { acme_dev_biomes = "acme_dev" }
  ownership_marker           = "xema-deploy:managed deployment=acme-dev"
  scoped_pool_admin          = { database = "acme_dev_biomes" }
  scoped_pool_admin_password = "minted-by-the-secrets-phase"
}

run "postgresql_16_plans_the_pool_admin" {
  command = plan

  assert {
    condition     = module.tenancy[0].pool_admin_role == "acme_dev_biomes_pool_admin"
    error_message = "scoped_pool_admin must reach modules/postgres-tenancy."
  }
}

run "below_postgresql_16_is_refused" {
  command = plan

  variables {
    engine_version = "15"
  }

  expect_failures = [azurerm_postgresql_flexible_server.this]
}

run "an_extension_template_alone_reaches_tenancy" {
  command = plan

  variables {
    roles                      = []
    databases                  = []
    database_owners            = {}
    scoped_pool_admin          = null
    scoped_pool_admin_password = null
    extension_template         = { name = "acme_dev_extension_template" }
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "extension_template must not be dropped when no role or database is listed."
  }
}
