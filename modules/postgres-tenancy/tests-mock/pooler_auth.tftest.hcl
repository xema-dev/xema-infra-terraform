# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# The pooler auth objects: with pooler_auth set, the module runs the roster's
# SQL as connecting_role (one step); unset, it creates nothing. The step is
# replaced when either SQL or the password changes.

mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  connecting_role     = "admin"
  connecting_password = "not-a-real-password"
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = ["acme_dev_biomes"]
  roles               = ["acme_dev"]
  database_owners     = { acme_dev_biomes = "acme_dev" }
  connect_grants      = { acme_dev = ["acme_dev_biomes"] }
}

run "unset_creates_nothing" {
  command = plan

  assert {
    condition     = length(terraform_data.pooler_auth) == 0
    error_message = "with pooler_auth unset the module must plan no pooler auth step."
  }
}

run "set_plans_one_step_with_triggers" {
  command = plan

  variables {
    pooler_auth = {
      auth_user        = "acme_dev_pooler_auth"
      owner            = "acme_dev_pooler_auth_owner"
      database         = "acme_dev_pooler_auth"
      connection_limit = 3
      bootstrap_sql    = "CREATE DATABASE acme_dev_pooler_auth;"
      database_sql     = "CREATE SCHEMA IF NOT EXISTS xema_pooler;"
    }
    pooler_auth_password = "minted-by-the-secrets-phase"
  }

  assert {
    condition     = length(terraform_data.pooler_auth) == 1
    error_message = "with pooler_auth set the module must plan exactly one pooler auth step."
  }

  assert {
    condition = (
      terraform_data.pooler_auth[0].triggers_replace.bootstrap_sql_sha256 == sha256("CREATE DATABASE acme_dev_pooler_auth;")
      && terraform_data.pooler_auth[0].triggers_replace.database_sql_sha256 == sha256("CREATE SCHEMA IF NOT EXISTS xema_pooler;")
      && nonsensitive(terraform_data.pooler_auth[0].triggers_replace.password_sha256 == sha256("minted-by-the-secrets-phase"))
      && terraform_data.pooler_auth[0].triggers_replace.connecting_role == var.connecting_role
      && terraform_data.pooler_auth[0].triggers_replace.host == terraform_data.pooler_auth[0].input.host
      && terraform_data.pooler_auth[0].triggers_replace.port == terraform_data.pooler_auth[0].input.port
      && terraform_data.pooler_auth[0].triggers_replace.database == terraform_data.pooler_auth[0].input.database
      && terraform_data.pooler_auth[0].triggers_replace.owner == terraform_data.pooler_auth[0].input.owner
    )
    error_message = "the step must be replaced when its server, connecting role, database, owner, either SQL string or the password changes."
  }
}

run "refused_without_installation_ownership" {
  command = plan

  variables {
    role_ownership   = "unowned"
    ownership_marker = null
    pooler_auth = {
      auth_user        = "acme_dev_pooler_auth"
      owner            = "acme_dev_pooler_auth_owner"
      database         = "acme_dev_pooler_auth"
      connection_limit = 3
      bootstrap_sql    = "SELECT 1;"
      database_sql     = "SELECT 1;"
    }
    pooler_auth_password = "minted-by-the-secrets-phase"
  }

  expect_failures = [terraform_data.pooler_auth]
}

run "psql_keeps_its_own_ca_lookup" {
  command = plan

  assert {
    condition     = nonsensitive(!contains(keys(local.psql_session), "PGSSLROOTCERT") && local.psql_session["PGSSLMODE"] == "require")
    error_message = "without sslrootcert, psql's CA lookup is left alone."
  }
}

run "psql_verifies_against_the_ca_file" {
  command = plan

  variables {
    sql_connection = { host = "db.internal.example", sslmode = "verify-full", sslrootcert = "/etc/xema/ca.pem" }
  }

  assert {
    condition     = nonsensitive(local.psql_session["PGSSLROOTCERT"] == "/etc/xema/ca.pem" && local.psql_session["PGSSLMODE"] == "verify-full")
    error_message = "psql must get the mode and the CA file."
  }
}

run "a_ca_file_with_require_is_refused" {
  command = plan

  variables {
    sql_connection = { host = "db.internal.example", sslrootcert = "/etc/xema/ca.pem" }
  }

  expect_failures = [var.sql_connection]
}

run "a_weaker_sslmode_is_refused" {
  command = plan

  variables {
    sql_connection = { host = "db.internal.example", sslmode = "prefer", sslrootcert = "/etc/xema/ca.pem" }
  }

  expect_failures = [var.sql_connection]
}
