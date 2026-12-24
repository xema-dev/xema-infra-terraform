# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# Every role the module creates carries the installation's ownership marker as
# its comment (`xema installation import` refuses an unmarked role as foreign),
# with the marker text taken as given, and a marker outside the grammar is
# refused before anything is planned.

mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  connecting_role     = "admin"
  connecting_password = "not-a-real-password"
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = ["acme_dev_app"]
  roles               = ["acme_dev", "acme_dev_provisioner"]
  database_owners     = { acme_dev_app = "acme_dev" }
  connect_grants      = { acme_dev = ["acme_dev_app"], acme_dev_provisioner = ["acme_dev_app"] }
  role_options        = { acme_dev_provisioner = { create_database = true } }
}

run "every_role_is_commented_with_the_marker" {
  command = plan

  assert {
    condition     = toset(keys(terraform_data.role_marker)) == toset(["acme_dev", "acme_dev_provisioner"])
    error_message = "every managed role must get a marker step, and nothing else."
  }

  assert {
    condition = alltrue([
      for role, marker in terraform_data.role_marker :
      marker.input.role == role && marker.input.comment == "xema-deploy:managed deployment=acme-dev"
    ])
    error_message = "each role's comment must be the given ownership_marker, verbatim."
  }

  assert {
    condition = (
      terraform_data.role_marker["acme_dev"].input.sql == "COMMENT ON ROLE \"acme_dev\" IS 'xema-deploy:managed deployment=acme-dev'"
      && terraform_data.role_marker["acme_dev_provisioner"].input.sql == "COMMENT ON ROLE \"acme_dev_provisioner\" IS 'xema-deploy:managed deployment=acme-dev'"
    )
    error_message = "the statement must be COMMENT ON ROLE <role> IS '<ownership_marker>'."
  }
}

run "a_marker_outside_the_grammar_is_refused" {
  command = plan

  variables {
    ownership_marker = "xema-deploy:managed deployment=acme'; DROP ROLE admin; --"
  }

  expect_failures = [var.ownership_marker]
}

run "an_empty_marker_is_refused" {
  command = plan

  variables {
    ownership_marker = "xema-deploy:managed deployment="
  }

  expect_failures = [var.ownership_marker]
}

run "unowned_roles_plan_with_no_marker_step" {
  command = plan

  variables {
    role_ownership      = "unowned"
    ownership_marker    = null
    sql_connection      = null
    connecting_password = null
  }

  # Nothing can pin the provider's sessions without sql_connection: a warning.
  expect_failures = [check.database_sessions_pinned]

  assert {
    condition     = length(terraform_data.role_marker) == 0 && length(output.role_ownership_markers) == 0
    error_message = "unowned roles must get no marker step and report no marker."
  }

  assert {
    condition     = toset(keys(postgresql_role.this)) == toset(["acme_dev", "acme_dev_provisioner"])
    error_message = "unowned roles are still created."
  }
}

run "unowned_with_a_marker_is_refused" {
  command = plan

  variables {
    role_ownership = "unowned"
  }

  expect_failures = [terraform_data.ownership_contract]
}

run "an_unknown_role_ownership_is_refused" {
  command = plan

  variables {
    role_ownership = "shared"
  }

  expect_failures = [var.role_ownership]
}

run "installation_without_a_marker_is_refused" {
  command = plan

  variables {
    ownership_marker = null
  }

  expect_failures = [terraform_data.ownership_contract]
}

run "an_org_provisioner_is_a_role_with_createdb_createrole_a_password_and_the_marker" {
  command = plan

  variables {
    roles          = ["acme_dev", "acme_dev_org_provisioner"]
    connect_grants = { acme_dev = ["acme_dev_app"], acme_dev_org_provisioner = ["acme_dev_app"] }
    role_options   = { acme_dev_org_provisioner = { create_database = true, create_role = true, connection_limit = 7 } }
  }

  assert {
    condition = (
      postgresql_role.this["acme_dev_org_provisioner"].login
      && postgresql_role.this["acme_dev_org_provisioner"].create_database
      && postgresql_role.this["acme_dev_org_provisioner"].create_role
      && postgresql_role.this["acme_dev_org_provisioner"].connection_limit == 7
      && !postgresql_role.this["acme_dev"].create_role
      && length(random_password.role) == 2
      && terraform_data.role_marker["acme_dev_org_provisioner"].input.sql == "COMMENT ON ROLE \"acme_dev_org_provisioner\" IS 'xema-deploy:managed deployment=acme-dev'"
    )
    error_message = "the org provisioner must be LOGIN CREATEDB CREATEROLE with its own generated password and the ownership comment; the app role must not get CREATEROLE."
  }
}
