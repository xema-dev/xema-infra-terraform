# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock

mock_provider "digitalocean" {
  mock_data "digitalocean_database_ca" {
    defaults = {
      certificate = "test-ca"
    }
  }
}
mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  name           = "acme-pg"
  region         = "fra1"
  engine_version = "16"
  size           = "db-s-1vcpu-2gb"
  databases      = ["acme_core"]
  roles          = ["acme_app"]
}

run "unset_inputs_keep_the_plan" {
  command = plan

  assert {
    condition = (
      length(digitalocean_database_db.this) == 1 &&
      length(digitalocean_database_user.this) == 1 &&
      length(digitalocean_database_firewall.this) == 0 &&
      length(module.tenancy) == 0
    )
    error_message = "no new input, no new resource."
  }
}

run "listed_sources_create_the_firewall" {
  command = plan

  variables {
    trusted_sources = [{ type = "ip_addr", value = "203.0.113.7" }]
  }

  assert {
    condition     = length(digitalocean_database_firewall.this) == 1
    error_message = "trusted sources must create the database firewall."
  }
}

run "an_ipv6_source_is_refused" {
  command = plan

  variables {
    trusted_sources = [{ type = "ip_addr", value = "2001:db8::1" }]
  }

  expect_failures = [var.trusted_sources]
}

run "tenancy_replaces_the_api_databases_and_roles" {
  command = plan

  variables {
    tenancy = {
      ownership_marker = "xema-deploy:managed deployment=acme"
      database_owners  = { acme_core = "acme_app" }
      connect_grants   = { acme_app = ["acme_core"] }
    }
  }

  assert {
    condition = (
      length(digitalocean_database_db.this) == 0 &&
      length(digitalocean_database_user.this) == 0 &&
      length(module.tenancy) == 1
    )
    error_message = "with tenancy, the databases and roles are created over SQL only."
  }
}

run "two_halves_are_refused" {
  command = plan

  variables {
    trusted_sources = [{ type = "ip_addr", value = "0.0.0.0/1" }, { type = "ip_addr", value = "128.0.0.0/1" }]
  }

  expect_failures = [var.trusted_sources]
}

# An apply: the CA is read once the cluster exists. The teardown of this file is
# refused by the cluster's prevent_destroy, which the runner reports and still
# passes.
run "require_outputs_the_ca_and_writes_no_file" {
  command = apply

  assert {
    condition     = output.ca_certificate == "test-ca" && length(data.external.sql_ca_file) == 0 && output.sql_sslrootcert == null
    error_message = "the cluster's CA is for the workloads; by default the module writes no file."
  }
}

# The external provider is real here: the file is written.
run "verify_full_writes_the_ca_file" {
  command = apply

  variables {
    sql_sslmode = "verify-full"
    databases   = []
    roles       = []
  }

  assert {
    condition     = file(output.sql_sslrootcert) == "test-ca\n"
    error_message = "the verify modes must write the cluster's CA to the returned path."
  }
}

run "verified_mode_and_ca_reach_tenancy" {
  command = plan

  variables {
    sql_sslmode = "verify-ca"
    tenancy     = { ownership_marker = "xema-deploy:managed deployment=acme" }
  }

  assert {
    condition     = module.tenancy[0].sql_connection.sslmode == "verify-ca" && module.tenancy[0].sql_connection.sslrootcert == output.sql_sslrootcert && endswith(module.tenancy[0].sql_connection.sslrootcert, ".pem")
    error_message = "the mode and the CA file must reach the tenancy module."
  }
}

run "an_unverified_mode_name_is_refused" {
  command = plan

  variables {
    sql_sslmode = "disable"
  }

  expect_failures = [var.sql_sslmode]
}

run "an_extension_template_alone_reaches_tenancy" {
  command = plan

  variables {
    databases = []
    roles     = []
    tenancy = {
      ownership_marker   = "xema-deploy:managed deployment=acme"
      extension_template = { name = "acme_app_extension_template" }
    }
  }

  assert {
    condition     = length(module.tenancy) == 1
    error_message = "extension_template must not be dropped when no role or database is listed."
  }
}
