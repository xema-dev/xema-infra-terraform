# Run as: tofu test -test-directory=tests-mock
# A service that lists no public route. A file of its own: the list is fixed
# once the mocked service is in state.

mock_provider "upcloud" {
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
      service_host     = "private-db.example"
      service_port     = "11550"
      service_username = "upadmin"
      service_password = "mock"
      service_uri      = "postgres://upadmin:mock@private-db.example:11550/defaultdb"
      components = [
        { component = "pg", route = "dynamic", usage = "primary", host = "pg-dynamic-primary.example", port = 11561 },
        { component = "pg", route = "dynamic", usage = "replica", host = "pg-dynamic-replica.example", port = 11562 },
      ]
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

run "private_database_uses_the_service_host" {
  command = apply

  assert {
    condition     = output.sql_host == "private-db.example" && output.sql_port == 11550
    error_message = "without public addresses SQL uses the service host."
  }
}

run "no_listed_public_route_falls_back_to_the_service_host" {
  command = apply

  variables {
    public_allowed_addresses = ["203.0.113.10/32"]
  }

  expect_failures = [check.public_primary_route]

  assert {
    condition     = output.sql_host == "private-db.example" && output.sql_port == 11550
    error_message = "with no public entry listed SQL uses the service host."
  }
}
