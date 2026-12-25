# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# The pooler auth grants: with pooler_auth_grants set, the module runs the
# roster's GRANTs in the auth database (one step); unset, it creates nothing. The
# step is replaced when the SQL, the database or its owner changes. What psql
# prints is proven by tooling/postgres-tenancy-pooler-grants.test.mjs.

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
    condition     = length(terraform_data.pooler_auth_grants) == 0
    error_message = "with pooler_auth_grants unset the module must plan no grant step."
  }
}

run "set_plans_one_step_without_pooler_auth" {
  command = plan

  variables {
    pooler_auth_grants = {
      owner    = "acme_dev_pooler_auth_owner"
      database = "acme_dev_pooler_auth"
      sql      = "GRANT USAGE ON SCHEMA pgbouncer TO acme_dev;"
    }
  }

  assert {
    condition     = length(terraform_data.pooler_auth_grants) == 1 && length(terraform_data.pooler_auth) == 0
    error_message = "a served deployment plans exactly the grant step, and no pooler auth objects."
  }

  assert {
    condition = (
      terraform_data.pooler_auth_grants[0].input.owner == "acme_dev_pooler_auth_owner"
      && terraform_data.pooler_auth_grants[0].input.database == "acme_dev_pooler_auth"
      && terraform_data.pooler_auth_grants[0].input.sql == "GRANT USAGE ON SCHEMA pgbouncer TO acme_dev;"
    )
    error_message = "the step must carry the roster's owner, database and SQL."
  }

  assert {
    condition = (
      terraform_data.pooler_auth_grants[0].triggers_replace.sql_sha256 == sha256("GRANT USAGE ON SCHEMA pgbouncer TO acme_dev;")
      && terraform_data.pooler_auth_grants[0].triggers_replace.database == "acme_dev_pooler_auth"
      && terraform_data.pooler_auth_grants[0].triggers_replace.owner == "acme_dev_pooler_auth_owner"
      && terraform_data.pooler_auth_grants[0].triggers_replace.connecting_role == "admin"
      && terraform_data.pooler_auth_grants[0].triggers_replace.host == terraform_data.pooler_auth_grants[0].input.host
      && terraform_data.pooler_auth_grants[0].triggers_replace.port == terraform_data.pooler_auth_grants[0].input.port
    )
    error_message = "the step must be replaced when the server, the SQL, the database or the owner changes."
  }
}

run "refused_without_installation_ownership" {
  command = plan

  variables {
    role_ownership   = "unowned"
    ownership_marker = null
    pooler_auth_grants = {
      owner    = "acme_dev_pooler_auth_owner"
      database = "acme_dev_pooler_auth"
      sql      = "SELECT 1;"
    }
  }

  expect_failures = [terraform_data.pooler_auth_grants]
}

run "refused_without_sql_connection" {
  command = plan

  variables {
    role_ownership   = "unowned"
    ownership_marker = null
    sql_connection   = null
    pooler_auth_grants = {
      owner    = "acme_dev_pooler_auth_owner"
      database = "acme_dev_pooler_auth"
      sql      = "SELECT 1;"
    }
  }

  expect_failures = [terraform_data.pooler_auth_grants, check.database_sessions_pinned]
}
