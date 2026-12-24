# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# The postgresql provider signs in to a database to grant in it and to create
# extensions there. One psql step per such database pins search_path=pg_catalog
# for connecting_role in it first, and creates the declared extensions, because
# under that pin an extension created without a schema lands in pg_catalog.
# That the pin comes before every grant and extension, and that a replaced
# database is pinned again, is tooling/postgres-tenancy-pooler-grants.test.mjs.

mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  connecting_role     = "admin"
  connecting_password = "not-a-real-password"
  sql_connection      = { host = "db.internal.example", port = 6432, database = "maintenance" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = ["acme_dev_biomes", "acme_dev_openfga"]
  roles               = ["acme_dev"]
  database_owners     = { acme_dev_biomes = "acme_dev", acme_dev_openfga = "acme_dev" }
  connect_grants      = { acme_dev = ["acme_dev_biomes", "acme_dev_openfga"] }
  extensions          = { acme_dev_biomes = ["vector", "pg_trgm"] }
}

run "one_pin_per_database" {
  command = plan

  assert {
    condition     = toset(keys(terraform_data.database_session)) == toset(["acme_dev_biomes", "acme_dev_openfga"])
    error_message = "every managed database must be pinned, once."
  }

  assert {
    condition = alltrue([
      for name, step in terraform_data.database_session :
      step.input.database == name
      && step.input.role == "admin"
      && step.input.host == "db.internal.example"
      && step.input.port == 6432
      && step.input.maintenance_database == "maintenance"
      && step.input.sql == "ALTER ROLE :\"role\" IN DATABASE :\"database\" SET search_path = pg_catalog;"
    ])
    error_message = "the pin must set connecting_role's search_path in that database, from the maintenance database of sql_connection."
  }

  assert {
    condition = (
      terraform_data.database_session["acme_dev_biomes"].input.extensions == "pg_trgm,vector"
      && terraform_data.database_session["acme_dev_openfga"].input.extensions == ""
      && strcontains(terraform_data.database_session["acme_dev_biomes"].input.extensions_query, "' SCHEMA public'")
      && toset(keys(postgresql_extension.this)) == toset(["acme_dev_biomes/pg_trgm", "acme_dev_biomes/vector"])
    )
    error_message = "the pin step must create each database's declared extensions, in public, and the extension resources stay at their addresses."
  }
}

# The provisioner's own values plan nothing when they change: only
# triggers_replace runs the step again.
run "a_changed_statement_or_connection_pins_again" {
  command = plan

  assert {
    condition = alltrue([
      for step in terraform_data.database_session :
      step.triggers_replace.statements == sha256(join("\n", [step.input.sql, step.input.extensions_query]))
      && step.triggers_replace.maintenance_database == step.input.maintenance_database
      && step.triggers_replace.host == step.input.host
      && step.triggers_replace.port == step.input.port
      && step.triggers_replace.role == step.input.role
    ])
    error_message = "whatever the step sends, and where, must be in its triggers_replace."
  }
}

run "the_pool_admins_database_and_the_template_are_pinned_once" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
    extension_template         = { name = "acme_dev_extension_template", extensions = ["uuid-ossp"] }
  }

  assert {
    condition = (
      toset(keys(terraform_data.database_session)) == toset(["acme_dev_biomes", "acme_dev_openfga", "acme_dev_extension_template"])
      && terraform_data.database_session["acme_dev_extension_template"].input.extensions == "uuid-ossp"
    )
    error_message = "the extension template is pinned with its extensions, and the pool admin's database, a managed one, is not pinned twice."
  }
}

run "without_sql_connection_nothing_is_pinned_and_the_plan_warns" {
  command = plan

  variables {
    role_ownership      = "unowned"
    ownership_marker    = null
    sql_connection      = null
    connecting_password = null
  }

  expect_failures = [check.database_sessions_pinned]

  assert {
    condition     = length(terraform_data.database_session) == 0 && length(postgresql_grant.connect) == 2
    error_message = "an unowned tenancy without sql_connection must keep its grants and plan no pin."
  }
}

run "unowned_with_sql_connection_is_pinned" {
  command = plan

  variables {
    role_ownership   = "unowned"
    ownership_marker = null
  }

  assert {
    condition     = length(terraform_data.database_session) == 2
    error_message = "role_ownership does not decide the pin: sql_connection does."
  }
}

run "sql_connection_without_the_password_is_refused" {
  command = plan

  variables {
    role_ownership      = "unowned"
    ownership_marker    = null
    connecting_password = null
  }

  expect_failures = [terraform_data.ownership_contract]
}

run "sql_connection_with_an_empty_password_is_refused" {
  command = plan

  variables {
    role_ownership      = "unowned"
    ownership_marker    = null
    connecting_password = ""
  }

  expect_failures = [terraform_data.ownership_contract]
}
