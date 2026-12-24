# Run as: tofu test -test-directory=tests-mock

mock_provider "upcloud" {
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
      service_host     = "private-db.example"
      service_port     = "11550"
      service_username = "upadmin"
      service_password = "mock"
      service_uri      = "postgres://upadmin:mock@private-db.example:11550/defaultdb"
      components       = [{ component = "pg", route = "public", host = "public-db.example", port = 11551, usage = "primary" }]
    }
  }
}
mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  name           = "acme-prod-pg"
  region         = "de-fra1"
  engine_version = "17"
  size           = "size"
  storage_gib    = 50
}

run "sql_steps_use_the_private_route_and_defaultdb" {
  command = apply

  assert {
    condition     = output.sql_host == "private-db.example" && output.sql_port == 11550 && local.sql_database == "defaultdb"
    error_message = "the SQL steps must receive the provider's port and the database defaultdb."
  }
}

run "allowed_public_addresses_use_the_public_route" {
  command = apply

  variables {
    public_allowed_addresses = ["203.0.113.10/32"]
  }

  assert {
    condition     = output.sql_host == "public-db.example" && output.sql_port == 11551 && output.host == "private-db.example"
    error_message = "SQL goes through the public route, while the host output stays private."
  }
}

run "open_database_address_is_refused" {
  command = plan

  variables {
    public_allowed_addresses = ["0.0.0.0/0"]
  }

  expect_failures = [var.public_allowed_addresses]
}
