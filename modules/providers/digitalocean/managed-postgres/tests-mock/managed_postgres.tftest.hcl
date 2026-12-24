# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock

mock_provider "digitalocean" {}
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
