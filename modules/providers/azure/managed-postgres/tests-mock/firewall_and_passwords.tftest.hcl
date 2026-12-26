# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# A public server's firewall rules may not open it to the internet or to every
# Azure customer, and a password given alone is reported as unused.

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

# The rules given are ignored off the public endpoint, so none is reported.
run "a_private_server_reports_no_firewall_rule" {
  command = plan

  variables {
    network_access        = "private"
    private_dns_zone_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/pg.postgres.database.azure.com"
    delegated_subnet_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pg"
    public_firewall_rules = { one = { start_ip_address = "203.0.113.7", end_ip_address = "203.0.113.7" } }
  }

  assert {
    condition     = length(output.public_firewall_rules) == 0
    error_message = "a private server must report no firewall rule."
  }
}

run "a_private_endpoint_server_reports_no_firewall_rule" {
  command = plan

  variables {
    network_access        = "private_endpoint"
    public_firewall_rules = { one = { start_ip_address = "203.0.113.7", end_ip_address = "203.0.113.7" } }
  }

  assert {
    condition     = length(output.public_firewall_rules) == 0
    error_message = "a private_endpoint server must report no firewall rule."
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

run "an_end_below_the_start_is_refused" {
  command = plan

  variables {
    public_firewall_rules = { reversed = { start_ip_address = "10.0.0.2", end_ip_address = "10.0.0.1" } }
  }

  expect_failures = [var.public_firewall_rules]
}

run "allow_azure_services_written_with_zeros_is_refused" {
  command = plan

  variables {
    public_firewall_rules = { azure = { start_ip_address = "000.000.000.000", end_ip_address = "0.0.0.0" } }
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

run "a_pool_admin_password_alone_warns_and_creates_no_tenancy" {
  command = plan

  variables {
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [check.password_without_tenancy]
}

run "a_pooler_auth_password_alone_warns_and_creates_no_tenancy" {
  command = plan

  variables {
    pooler_auth_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [check.password_without_tenancy]
}

run "nothing_asked_creates_no_tenancy" {
  command = plan

  assert {
    condition     = length(module.tenancy) == 0
    error_message = "with no role, database, feature or password there is no tenancy."
  }
}
