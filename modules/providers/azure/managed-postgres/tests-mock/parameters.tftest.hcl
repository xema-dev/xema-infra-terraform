# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock

mock_provider "azurerm" {
  mock_resource "azurerm_resource_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg"
    }
  }
  mock_resource "azurerm_postgresql_flexible_server" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.DBforPostgreSQL/flexibleServers/pg"
    }
  }
}

variables {
  name           = "pg-test"
  region         = "westeurope"
  engine_version = "16"
  size           = "B_Standard_B2s"
  network_access = "public"
}

run "no_parameters_render_nothing" {
  command = plan

  assert {
    condition     = length(azurerm_postgresql_flexible_server_configuration.parameters) == 0
    error_message = "an empty map must create no server configuration"
  }
}

run "one_parameter_renders_one_configuration" {
  command = plan

  variables {
    parameters = { max_connections = "429" }
  }

  assert {
    condition     = length(azurerm_postgresql_flexible_server_configuration.parameters) == 1
    error_message = "one entry must create one server configuration"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.parameters["max_connections"].name == "max_connections"
    error_message = "the configuration must carry the parameter name"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.parameters["max_connections"].value == "429"
    error_message = "the configuration must carry the parameter value"
  }
}

run "extensions_parameter_is_refused" {
  command = plan

  variables {
    parameters = { "azure.extensions" = "pg_trgm" }
  }

  expect_failures = [var.parameters]
}

run "malformed_name_is_refused" {
  command = plan

  variables {
    parameters = { "Max Connections" = "429" }
  }

  expect_failures = [var.parameters]
}

run "hyphenated_extension_is_allow_listed" {
  command = plan

  variables {
    extensions = ["uuid-ossp", "pg_trgm"]
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.extensions[0].value == "pg_trgm,uuid-ossp"
    error_message = "a hyphenated extension such as uuid-ossp is accepted and written in the sorted list"
  }
}

# GP_Standard_D2ds_v5 (2 vCore, 8 GiB) is a supported size; its default max_connections is 859
# (Microsoft's published table), so the parameter can be pinned to it explicitly.
run "general_purpose_d2ds_v5_with_its_max_connections" {
  command = plan

  variables {
    size       = "GP_Standard_D2ds_v5"
    parameters = { max_connections = "859" }
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.this.sku_name == "GP_Standard_D2ds_v5"
    error_message = "the server must carry the General Purpose SKU"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.parameters["max_connections"].value == "859"
    error_message = "max_connections 859 is the default for 8 GiB"
  }
}

# The expression is the one a consumer holds the bundle to: certificate blocks
# only, LF, nothing between them.
run "the_ca_bundle_is_the_two_documented_roots" {
  command = plan

  assert {
    condition = (
      can(regex("^(-----BEGIN CERTIFICATE-----\n[A-Za-z0-9+/=\n]+-----END CERTIFICATE-----\n){2}$", output.ca_certificate)) &&
      length(regexall("-----BEGIN CERTIFICATE-----", output.ca_certificate)) == 2
    )
    error_message = "the module must output the two public roots as a bare PEM bundle."
  }
}
