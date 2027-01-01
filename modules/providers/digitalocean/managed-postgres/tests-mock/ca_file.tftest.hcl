# The CA file and tenancy. No database of its own: the applied run leaves state
# behind, and a later run with tenancy would drop an API database, which
# prevent_destroy refuses. The teardown is refused by the cluster's, which the
# runner reports and still passes.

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
  databases      = []
  roles          = ["acme_app"]
}

# The external provider is real here: the file is written.
run "verify_full_writes_the_ca_file" {
  command = apply

  variables {
    sql_sslmode = "verify-full"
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
