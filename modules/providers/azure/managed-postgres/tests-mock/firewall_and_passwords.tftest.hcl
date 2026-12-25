# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# A public server's firewall rules may not open it to the internet or to every
# Azure customer, and a password given alone still reaches modules/postgres-tenancy,
# whose checks say it is ignored.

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
  name           = "pg-test"
  region         = "westeurope"
  engine_version = "16"
  size           = "B_Standard_B2s"
  network_access = "public"
}

run "a_slash_8_and_a_single_address_are_accepted" {
  command = plan

  variables {
    public_firewall_rules = {
      block = { start_ip_address = "10.0.0.0", end_ip_address = "10.255.255.255" }
      one   = { start_ip_address = "203.0.113.7", end_ip_address = "203.0.113.7" }
    }
  }

  assert {
    condition     = length(azurerm_postgresql_flexible_server_firewall_rule.this) == 2
    error_message = "both rules must be written."
  }
}

run "the_whole_internet_is_refused" {
  command = plan

  variables {
    public_firewall_rules = { all = { start_ip_address = "0.0.0.0", end_ip_address = "255.255.255.255" } }
  }

  expect_failures = [var.public_firewall_rules]
}

run "one_address_more_than_a_slash_8_is_refused" {
  command = plan

  variables {
    public_firewall_rules = { wide = { start_ip_address = "10.0.0.0", end_ip_address = "11.0.0.0" } }
  }

  expect_failures = [var.public_firewall_rules]
}

run "something_that_is_no_address_is_refused" {
  command = plan

  variables {
    public_firewall_rules = { typo = { start_ip_address = "10.0.0", end_ip_address = "10.0.0.1" } }
  }

  expect_failures = [var.public_firewall_rules]
}

run "allow_azure_services_is_refused" {
  command = plan

  variables {
    public_firewall_rules = { azure = { start_ip_address = "0.0.0.0", end_ip_address = "0.0.0.0" } }
  }

  expect_failures = [var.public_firewall_rules]
}

# The module is created only to warn, and a test fails on any warning:
# targeting it leaves its check unjudged.
run "a_pool_admin_password_alone_reaches_tenancy" {
  command = plan

  plan_options {
    target = [module.tenancy]
  }

  variables {
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
    ownership_marker           = "xema-deploy:managed deployment=acme"
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "the module that warns about the ignored password must be created."
  }
}

run "a_pooler_auth_password_alone_reaches_tenancy" {
  command = plan

  plan_options {
    target = [module.tenancy]
  }

  variables {
    pooler_auth_password = "minted-by-the-secrets-phase"
    ownership_marker     = "xema-deploy:managed deployment=acme"
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "the module that warns about the ignored password must be created."
  }
}

run "nothing_asked_creates_no_tenancy" {
  command = plan

  assert {
    condition     = length(module.tenancy) == 0
    error_message = "with no role, database, feature or password there is no tenancy."
  }
}
