# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   terraform test -test-directory=tests-mock
#
# The extension template the org database pool clones: with extension_template
# set, the module creates `<app>_extension_template` from template0 as a
# template, with the named extensions, CONNECT revoked from PUBLIC and the
# installation's marker as its comment (the Postgres host door's step 3); unset,
# it creates nothing.

mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  connecting_role     = "admin"
  connecting_password = "not-a-real-password"
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = ["acme_dev_app"]
  roles               = ["acme_dev"]
  database_owners     = { acme_dev_app = "acme_dev" }
  connect_grants      = { acme_dev = ["acme_dev_app"] }
}

run "unset_creates_nothing" {
  command = plan

  assert {
    condition = (
      length(postgresql_database.extension_template) == 0
      && length(postgresql_extension.extension_template) == 0
      && length(postgresql_grant.extension_template_revoke_public) == 0
      && length(terraform_data.extension_template_marker) == 0
      && output.extension_template == null
    )
    error_message = "with extension_template unset the module must plan no template, extension, grant or marker."
  }
}

run "the_template_is_a_marked_closed_template_with_its_extensions" {
  command = plan

  variables {
    extension_template = { name = "acme_dev_extension_template", extensions = ["pg_trgm"] }
  }

  assert {
    condition = (
      postgresql_database.extension_template[0].name == "acme_dev_extension_template"
      && postgresql_database.extension_template[0].template == "template0"
      && postgresql_database.extension_template[0].is_template
    )
    error_message = "the template must be created from template0 with IS_TEMPLATE, so a CREATEDB role that does not own it can clone it."
  }

  assert {
    condition = (
      toset(keys(postgresql_extension.extension_template)) == toset(["pg_trgm"])
      && postgresql_extension.extension_template["pg_trgm"].database == "acme_dev_extension_template"
    )
    error_message = "exactly the declared extensions must be created in the template."
  }

  assert {
    condition = (
      postgresql_grant.extension_template_revoke_public[0].role == "public"
      && length(postgresql_grant.extension_template_revoke_public[0].privileges) == 0
      && postgresql_grant.extension_template_revoke_public[0].database == "acme_dev_extension_template"
    )
    error_message = "PUBLIC must hold nothing on the template."
  }

  assert {
    condition     = terraform_data.extension_template_marker[0].input.sql == "COMMENT ON DATABASE \"acme_dev_extension_template\" IS 'xema-deploy:managed deployment=acme-dev'"
    error_message = "the template must carry the installation's marker as its comment."
  }

  # A change to `input` alone runs nothing.
  assert {
    condition = (
      terraform_data.extension_template_marker[0].triggers_replace.sql == terraform_data.extension_template_marker[0].input.sql
      && terraform_data.extension_template_marker[0].triggers_replace.host == "db.internal.example"
      && terraform_data.extension_template_marker[0].triggers_replace.port == 5432
      && terraform_data.extension_template_marker[0].triggers_replace.database == "postgres"
    )
    error_message = "the template's marker must be written again when its server, database or SQL changes."
  }
}

run "an_invalid_template_name_is_refused" {
  command = plan

  variables {
    extension_template = { name = "acme\"; DROP DATABASE x; --", extensions = [] }
  }

  expect_failures = [var.extension_template]
}

run "a_template_without_an_installation_marker_is_refused" {
  command = plan

  variables {
    extension_template = { name = "acme_dev_extension_template", extensions = [] }
    role_ownership     = "unowned"
    ownership_marker   = null
  }

  expect_failures = [terraform_data.extension_template_contract]
}

run "a_template_that_is_also_a_managed_database_is_refused" {
  command = plan

  variables {
    extension_template = { name = "acme_dev_app", extensions = [] }
  }

  expect_failures = [terraform_data.extension_template_contract]
}
