# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# The scoped plane's pool admin (XEMA-13169): with scoped_pool_admin set, the
# module creates `<database>_pool_admin` with the self-hosted Postgres host
# door's attributes and grants (xema-deploy door.sh § 6), and its fence; unset,
# it creates nothing new. Every refusal fails before anything is planned.

mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  connecting_role     = "admin"
  connecting_password = "not-a-real-password"
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = ["acme_dev_biomes", "acme_dev_openfga"]
  roles               = ["acme_dev", "acme_dev_provisioner"]
  database_owners     = { acme_dev_biomes = "acme_dev", acme_dev_openfga = "acme_dev" }
  connect_grants      = { acme_dev = ["acme_dev_biomes", "acme_dev_openfga"], acme_dev_provisioner = ["acme_dev_biomes", "acme_dev_openfga"] }
}

run "unset_creates_nothing_new" {
  command = plan

  assert {
    condition = (
      length(postgresql_role.pool_admin) == 0
      && length(postgresql_grant.pool_admin_database) == 0
      && length(terraform_data.pool_admin_fence) == 0
      && output.pool_admin_role == null
    )
    error_message = "with scoped_pool_admin unset the module must plan no pool admin, grant or fence."
  }
}

run "the_pool_admin_has_the_doors_attributes" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition = (
      postgresql_role.pool_admin[0].name == "acme_dev_biomes_pool_admin"
      && postgresql_role.pool_admin[0].login
      && postgresql_role.pool_admin[0].create_role
      && !postgresql_role.pool_admin[0].superuser
      && !postgresql_role.pool_admin[0].create_database
      && !postgresql_role.pool_admin[0].replication
      && !postgresql_role.pool_admin[0].bypass_row_level_security
      && postgresql_role.pool_admin[0].connection_limit == 5
    )
    error_message = "the pool admin must be <database>_pool_admin LOGIN CREATEROLE NOSUPERUSER NOCREATEDB NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5; the module grants it no role (it keeps the ADMIN memberships PostgreSQL 16 gives it for the roles it creates)."
  }

  assert {
    condition     = nonsensitive(postgresql_role.pool_admin[0].password == "minted-by-the-secrets-phase")
    error_message = "the pool admin's password must be the minted one passed in, never generated."
  }

  assert {
    condition     = !contains(keys(random_password.role), "acme_dev_biomes_pool_admin")
    error_message = "no password may be generated for the pool admin."
  }

  assert {
    condition     = output.pool_admin_role == "acme_dev_biomes_pool_admin"
    error_message = "pool_admin_role must name the role."
  }
}

run "the_database_grant_is_grantable_connect_temporary_create" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition = (
      postgresql_grant.pool_admin_database[0].database == "acme_dev_biomes"
      && postgresql_grant.pool_admin_database[0].role == "acme_dev_biomes_pool_admin"
      && postgresql_grant.pool_admin_database[0].object_type == "database"
      && toset(postgresql_grant.pool_admin_database[0].privileges) == toset(["CONNECT", "CREATE", "TEMPORARY"])
      && postgresql_grant.pool_admin_database[0].with_grant_option
    )
    error_message = "the pool admin must hold CONNECT, TEMPORARY, CREATE WITH GRANT OPTION on its database, and on no other."
  }

  assert {
    condition     = toset(keys(postgresql_grant.revoke_public)) == toset(["acme_dev_biomes", "acme_dev_openfga"]) && length(postgresql_grant.revoke_public["acme_dev_biomes"].privileges) == 0
    error_message = "PUBLIC must hold nothing on the pool admin's database."
  }
}

run "the_fence_is_written_as_the_owner" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition = (
      terraform_data.pool_admin_fence[0].input.database == "acme_dev_biomes"
      && terraform_data.pool_admin_fence[0].input.owner == "acme_dev"
      && terraform_data.pool_admin_fence[0].input.sql == join("\n", [
        "\\set pool_admin_password `printf '%s' \"$XEMA_POOL_ADMIN_PASSWORD\"`",
        "ALTER ROLE \"acme_dev_biomes_pool_admin\" PASSWORD :'pool_admin_password' CONNECTION LIMIT 5;",
        "COMMENT ON ROLE \"acme_dev_biomes_pool_admin\" IS 'xema-deploy:managed deployment=acme-dev';",
        "ALTER ROLE \"acme_dev_biomes_pool_admin\" SET timezone TO 'UTC';",
        "SET ROLE \"acme_dev\";",
        "SELECT pg_advisory_xact_lock(hashtext('xema-scoped-database:acme_dev_biomes'));",
        "ALTER DATABASE \"acme_dev_biomes\" SET timezone TO 'UTC';",
        "REVOKE CREATE ON SCHEMA public FROM PUBLIC;",
        "CREATE SCHEMA IF NOT EXISTS xema_pooler;",
        "REVOKE ALL ON SCHEMA xema_pooler FROM PUBLIC;",
        "GRANT USAGE ON SCHEMA xema_pooler TO \"acme_dev_biomes_pool_admin\";",
        "CREATE TABLE IF NOT EXISTS xema_pooler.credentials (usename text PRIMARY KEY, passwd text NOT NULL CHECK (passwd LIKE 'SCRAM-SHA-256$%'), valid_until timestamptz NOT NULL, updated_at timestamptz NOT NULL DEFAULT now());",
        "REVOKE ALL ON xema_pooler.credentials FROM PUBLIC;",
        "GRANT SELECT, INSERT, UPDATE, DELETE ON xema_pooler.credentials TO \"acme_dev_biomes_pool_admin\";",
      ])
    )
    error_message = "the fence must be the door's owner half (no PUBLIC on schema public, xema_pooler.credentials for the pool admin) under SET ROLE to the database owner, with the marker and UTC timezone."
  }
}

run "the_password_and_limit_reach_the_fence_step_not_its_sql" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes", connection_limit = 7 }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition = (
      terraform_data.pool_admin_fence[0].triggers_replace.password_sha256 == sha256("minted-by-the-secrets-phase")
      && terraform_data.pool_admin_fence[0].triggers_replace.connection_limit == 7
      && strcontains(terraform_data.pool_admin_fence[0].input.sql, "CONNECTION LIMIT 7;")
      && !strcontains(terraform_data.pool_admin_fence[0].input.sql, "minted-by-the-secrets-phase")
    )
    error_message = "a new password or connection limit must replace the fence step (triggers_replace); the password must never be in the SQL text."
  }

  # A change to `input` alone runs nothing.
  assert {
    condition = (
      terraform_data.pool_admin_fence[0].triggers_replace.host == terraform_data.pool_admin_fence[0].input.host
      && terraform_data.pool_admin_fence[0].triggers_replace.port == terraform_data.pool_admin_fence[0].input.port
      && terraform_data.pool_admin_fence[0].triggers_replace.database == terraform_data.pool_admin_fence[0].input.database
      && terraform_data.pool_admin_fence[0].triggers_replace.sql_sha256 == sha256(terraform_data.pool_admin_fence[0].input.sql)
      && terraform_data.pool_admin_server_version[0].triggers_replace.host == terraform_data.pool_admin_server_version[0].input.host
      && terraform_data.pool_admin_server_version[0].triggers_replace.port == terraform_data.pool_admin_server_version[0].input.port
      && terraform_data.pool_admin_server_version[0].triggers_replace.database == terraform_data.pool_admin_server_version[0].input.database
      && terraform_data.pool_admin_server_version[0].triggers_replace.sql == terraform_data.pool_admin_server_version[0].input.sql
      && alltrue([for step in terraform_data.role_marker : step.triggers_replace.sql == step.input.sql && step.triggers_replace.host != ""])
    )
    error_message = "the fence, the version check and the role markers must run again when their server, database or SQL changes."
  }
}

run "a_database_the_module_does_not_manage_is_refused" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_other" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [terraform_data.pool_admin_contract]
}

run "a_database_without_an_owner_is_refused" {
  command = plan

  variables {
    database_owners            = { acme_dev_openfga = "acme_dev" }
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [terraform_data.pool_admin_contract]
}

run "a_missing_password_is_refused" {
  command = plan

  variables {
    scoped_pool_admin = { database = "acme_dev_biomes" }
  }

  expect_failures = [terraform_data.pool_admin_contract]
}

run "a_password_without_a_pool_admin_warns_and_creates_nothing" {
  command = plan

  variables {
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  # A check block: a warning, not a refusal; the plan succeeds.
  expect_failures = [check.pool_admin_password_without_pool_admin]

  assert {
    condition     = length(postgresql_role.pool_admin) == 0 && length(terraform_data.pool_admin_server_version) == 0
    error_message = "a password without scoped_pool_admin must create no pool admin."
  }
}

run "the_server_version_is_checked_before_the_role" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition     = terraform_data.pool_admin_server_version[0].input.sql == "DO $$ BEGIN IF current_setting('server_version_num')::int < 160000 THEN RAISE EXCEPTION 'scoped_pool_admin needs PostgreSQL 16 or later: before 16 CREATEROLE is cluster-wide, so the pool admin could alter or grant itself any non-superuser role on this server'; END IF; END $$;"
    error_message = "a consumed server must be refused below PostgreSQL 16 (server_version_num < 160000) by a step the pool admin role depends on."
  }

  assert {
    condition = (
      terraform_data.pool_admin_server_version[0].input.host == "db.internal.example"
      && terraform_data.pool_admin_server_version[0].input.port == 5432
      && terraform_data.pool_admin_server_version[0].input.database == "postgres"
    )
    error_message = "the version step's input must carry the server it checks, so a changed target replaces it."
  }
}

run "another_server_carries_its_target_into_both_steps" {
  command = plan

  variables {
    sql_connection             = { host = "older.internal.example", port = 6432 }
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition = (
      terraform_data.pool_admin_server_version[0].input.host == "older.internal.example"
      && terraform_data.pool_admin_server_version[0].input.port == 6432
      && terraform_data.pool_admin_fence[0].input.host == "older.internal.example"
      && terraform_data.pool_admin_fence[0].input.port == 6432
    )
    error_message = "a changed sql_connection must change the version step's and the fence's input, so both are replaced and rerun against the new server."
  }
}

run "unowned_roles_cannot_carry_a_pool_admin" {
  command = plan

  variables {
    role_ownership             = "unowned"
    ownership_marker           = null
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [terraform_data.pool_admin_contract]
}

run "a_non_integer_connection_limit_is_refused" {
  command = plan

  variables {
    scoped_pool_admin          = { database = "acme_dev_biomes", connection_limit = 0 }
    scoped_pool_admin_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [var.scoped_pool_admin]
}
