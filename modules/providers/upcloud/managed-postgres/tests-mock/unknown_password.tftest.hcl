# The count of module.tenancy must not depend on a password's value. Under mocks:
# no UpCloud account.
# Run as `tofu init -test-directory=tests-mock` (it installs the test root
# below), then `tofu test -test-directory=tests-mock`.

mock_provider "upcloud" {
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
      service_host     = "private-db.example"
      service_port     = "11550"
      service_username = "upadmin"
      service_password = "mock"
      service_uri      = "postgres://upadmin:mock@private-db.example:11550/defaultdb"
      components = [
        { component = "pg", route = "dynamic", usage = "primary", host = "pg-dynamic-primary.example", port = 11551 },
        { component = "pg", route = "dynamic", usage = "replica", host = "pg-dynamic-replica.example", port = 11552 },
        { component = "pg", route = "public", usage = "primary", host = "pg-public-primary.example", port = 11553 },
        { component = "pg", route = "public", usage = "replica", host = "pg-public-replica.example", port = 11554 },
        { component = "pgbouncer", route = "dynamic", usage = "primary", host = "pgbouncer-dynamic-primary.example", port = 11555 },
        { component = "pgbouncer", route = "dynamic", usage = "replica", host = "pgbouncer-dynamic-replica.example", port = 11556 },
        { component = "pgbouncer", route = "public", usage = "primary", host = "pgbouncer-public-primary.example", port = 11557 },
        { component = "pgbouncer", route = "public", usage = "replica", host = "pgbouncer-public-replica.example", port = 11558 },
      ]
    }
  }
}
mock_provider "postgresql" {}
mock_provider "random" {}

run "an_unknown_password_alone_plans_and_applies" {
  command = apply

  module {
    source = "./tests-mock/unknown-password"
  }
}
