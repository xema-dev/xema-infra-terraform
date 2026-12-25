# Run as: tofu test -test-directory=tests-mock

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

  assert {
    condition     = output.ca_certificate == null
    error_message = "the provider exposes no CA: null, never an empty string that reads as a bundle."
  }
}

run "allowed_public_addresses_use_the_public_route" {
  command = apply

  variables {
    public_allowed_addresses = ["203.0.113.10/32"]
  }

  assert {
    condition     = output.sql_host == "pg-public-primary.example" && output.sql_port == 11553 && output.host == "private-db.example"
    error_message = "SQL goes through the public primary, while the host output stays private."
  }
}

run "open_database_address_is_refused" {
  command = plan

  variables {
    public_allowed_addresses = ["0.0.0.0/0"]
  }

  expect_failures = [var.public_allowed_addresses]
}

run "two_halves_are_refused" {
  command = plan

  variables {
    public_allowed_addresses = ["0.0.0.0/1", "128.0.0.0/1"]
  }

  expect_failures = [var.public_allowed_addresses]
}

run "open_private_range_is_refused" {
  command = plan

  variables {
    private_cidrs = ["0.0.0.0/1"]
  }

  expect_failures = [var.private_cidrs]
}

run "verify_full_with_a_ca" {
  command = plan

  variables {
    sql_tls          = { sslmode = "verify-full", ca_file = "/etc/xema/upcloud-ca.pem" }
    ownership_marker = "xema-deploy:managed deployment=acme"
    databases        = ["acme_core"]
    roles            = ["acme_app"]
    database_owners  = { acme_core = "acme_app" }
  }

  assert {
    condition     = module.tenancy[0].sql_connection.sslmode == "verify-full" && module.tenancy[0].sql_connection.sslrootcert == "/etc/xema/upcloud-ca.pem"
    error_message = "the mode and the CA file must reach the tenancy module."
  }
}

run "a_ca_with_require_is_refused" {
  command = plan

  variables {
    sql_tls = { ca_file = "/etc/xema/upcloud-ca.pem" }
  }

  expect_failures = [var.sql_tls]
}

run "verify_without_a_ca_is_refused" {
  command = plan

  variables {
    sql_tls = { sslmode = "verify-ca" }
  }

  expect_failures = [var.sql_tls]
}

run "an_unverified_mode_name_is_refused" {
  command = plan

  variables {
    sql_tls = { sslmode = "disable" }
  }

  expect_failures = [var.sql_tls]
}

run "an_extension_template_alone_reaches_tenancy" {
  command = plan

  variables {
    ownership_marker   = "xema-deploy:managed deployment=acme"
    extension_template = { name = "acme_app_extension_template" }
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "extension_template must not be dropped when no role or database is listed."
  }
}

# modules/postgres-tenancy refuses these (its own tests). The refusal is only
# reachable if the lone input creates the module, which a run of this module can
# assert with the child overridden: expect_failures cannot name its resources.
run "a_lone_scoped_pool_admin_reaches_the_tenancy_refusal" {
  command = plan

  variables {
    ownership_marker           = "xema-deploy:managed deployment=acme"
    scoped_pool_admin          = { database = "acme_app_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  override_module {
    target = module.tenancy
    outputs = {
      databases              = []
      role_settings          = {}
      role_passwords         = {}
      role_ownership_markers = {}
      connect_grants         = {}
      extension_template     = null
      pool_admin_role        = null
    }
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "scoped_pool_admin must not be dropped when nothing else is listed."
  }
}

# modules/postgres-tenancy refuses these (its own tests). The refusal is only
# reachable if the lone input creates the module, which a run of this module can
# assert with the child overridden: expect_failures cannot name its resources.
run "a_lone_extension_template_reaches_the_tenancy_refusal" {
  command = plan

  variables {
    extension_template = { name = "acme_app_extension_template" }
  }

  override_module {
    target = module.tenancy
    outputs = {
      databases              = []
      role_settings          = {}
      role_passwords         = {}
      role_ownership_markers = {}
      connect_grants         = {}
      extension_template     = null
      pool_admin_role        = null
    }
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "extension_template must not be dropped when nothing else is listed."
  }
}

run "a_pool_admin_password_alone_reaches_tenancy" {
  command = plan

  # The module is created only to warn: targeting leaves its check unjudged.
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
