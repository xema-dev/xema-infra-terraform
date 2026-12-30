# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock

mock_provider "digitalocean" {
  mock_data "digitalocean_kubernetes_cluster" {
    defaults = {
      id = "consumed-cluster"
    }
  }
  mock_resource "digitalocean_kubernetes_cluster" {
    defaults = {
      kube_config = [{ host = "h", raw_config = "r", token = "t", cluster_ca_certificate = "Yw==", client_certificate = "", client_key = "", expires_at = "" }]
    }
  }
}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "keycloak" {}
mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  do_token = "fake-token"
  # Empty would fail the run: the cluster module warns about an open API.
  api_allowed_addresses      = ["203.0.113.10/32"]
  # Null would fail the run: the stack warns about an open database.
  postgres_allowed_addresses = []
  region                     = "fra1"
  cluster_name               = "acme"
  kubernetes_version         = "1.34."
  default_pool_id            = "generic"
  node_pools                 = { generic = { size = "s-4vcpu-8gb", node_count = 2 } }
  postgres_name              = "acme-pg"
  postgres_engine_version    = "16"
  postgres_size              = "db-s-1vcpu-2gb"
  platform_databases         = ["acme_core"]
  postgres_roles             = ["acme_app"]
  workload_namespaces        = ["apps"]
  enable_dns                 = false
  enable_rwx_storage         = false
  enable_workload_namespaces = false
  enable_identity_realm      = false
}

run "todays_inputs_add_nothing" {
  command = plan

  assert {
    condition = (
      length(module.network) == 0 &&
      length(module.bucket) == 0 &&
      length(digitalocean_spaces_key.buckets) == 0 &&
      output.substrate.blob_endpoint == null &&
      output.substrate.deployment_name == null &&
      output.substrate.cluster_name == "acme"
    )
    error_message = "a root that sets no new input must plan no new resource."
  }
}

run "a_database_without_a_firewall_warns" {
  command = plan

  variables {
    postgres_allowed_addresses = null
  }

  expect_failures = [check.database_is_firewalled]
}

run "one_name_and_buckets" {
  command = plan

  variables {
    deployment_name = "acme-prod"
    cluster_name    = ""
    postgres_name   = ""
    default_pool_id = ""
    create_vpc      = true
    buckets         = ["files", "artifacts"]

    do_spaces_access_id  = "not-a-real-id"
    do_spaces_secret_key = "not-a-real-key"
  }

  assert {
    condition = (
      output.substrate.cluster_name == "acme-prod" &&
      output.substrate.blob_endpoint == "https://fra1.digitaloceanspaces.com" &&
      output.buckets["files"] == "acme-prod-files" &&
      length(digitalocean_spaces_key.buckets[0].grant) == 2 &&
      output.blob_region == "fra1"
    )
    error_message = "names derive from deployment_name and the key covers exactly the buckets."
  }
}

run "buckets_without_a_name_are_refused" {
  command = plan

  variables {
    buckets = ["files"]
  }

  expect_failures = [terraform_data.input_guards]
}

run "buckets_without_the_spaces_keys_are_refused" {
  command = plan

  variables {
    deployment_name      = "acme-prod"
    buckets              = ["files"]
    do_spaces_access_id  = "not-a-real-id"
    do_spaces_secret_key = ""
  }

  expect_failures = [terraform_data.input_guards]
}

run "sql_tenancy_has_no_provider_cycle" {
  command = plan

  variables {
    postgres_sql_tenancy      = true
    postgres_database_owners  = { acme_core = "acme_app" }
    postgres_ownership_marker = "xema-deploy:managed deployment=acme"
  }

  assert {
    condition     = output.substrate.cluster_name == "acme"
    error_message = "the SQL tenancy plan must resolve."
  }
}

run "the_consumed_cluster_joins_the_database_firewall" {
  command = plan

  variables {
    enable_cluster             = false
    postgres_allowed_addresses = []
  }

  assert {
    condition     = jsonencode(local.postgres_trusted_sources) == jsonencode([{ type = "k8s", value = "consumed-cluster" }])
    error_message = "a consumed cluster named by cluster_name must be admitted, also with no addresses."
  }
}

run "a_deployment_name_alone_admits_no_cluster" {
  command = plan

  variables {
    enable_cluster             = false
    deployment_name            = "acme-prod"
    cluster_name               = ""
    postgres_allowed_addresses = ["203.0.113.7"]
  }

  expect_failures = [check.consumed_cluster_admitted]

  assert {
    condition = (
      length(data.digitalocean_kubernetes_cluster.existing) == 0 &&
      jsonencode(local.postgres_trusted_sources) == jsonencode([{ type = "ip_addr", value = "203.0.113.7" }])
    )
    error_message = "without cluster_name no cluster is read or admitted."
  }
}

run "no_addresses_and_no_cluster_is_refused" {
  command = plan

  variables {
    enable_cluster             = false
    deployment_name            = "acme-prod"
    cluster_name               = ""
    postgres_allowed_addresses = []
  }

  expect_failures = [terraform_data.input_guards, check.consumed_cluster_admitted]
}

run "without_a_database_no_cluster_is_read" {
  command = plan

  variables {
    enable_cluster             = false
    enable_managed_postgres    = false
    platform_databases         = []
    postgres_roles             = []
    postgres_allowed_addresses = ["203.0.113.7"]
  }

  assert {
    condition     = length(data.digitalocean_kubernetes_cluster.existing) == 0
    error_message = "the consumed cluster is read only for a database firewall or an in-cluster area."
  }

  assert {
    condition     = output.postgres_ca_certificate == null
    error_message = "no server is created, so there is no CA to output."
  }
}

run "verified_sql_tenancy_has_no_provider_cycle" {
  command = plan

  variables {
    postgres_sql_tenancy      = true
    postgres_sslmode          = "verify-full"
    postgres_database_owners  = { acme_core = "acme_app" }
    postgres_ownership_marker = "xema-deploy:managed deployment=acme"
  }

  assert {
    condition     = output.substrate.cluster_name == "acme"
    error_message = "the verifying SQL tenancy plan must resolve."
  }
}

run "a_consumed_database_outputs_its_cluster_ca" {
  command = plan

  variables {
    enable_cluster               = false
    enable_managed_postgres      = false
    platform_databases           = []
    postgres_roles               = []
    existing_database_cluster_id = "consumed-database"
  }

  override_data {
    target = data.digitalocean_database_ca.existing
    values = { certificate = "consumed\r\nca" }
  }

  assert {
    condition     = output.postgres_ca_certificate == "consumed\nca"
    error_message = "the consumed cluster's CA must be passed on."
  }
}

run "the_shared_storage_chart_is_pinned" {
  command = plan

  variables {
    enable_rwx_storage = true
  }

  assert {
    condition = (
      module.rwx_storage[0].release.version == "0.11.0" &&
      module.rwx_storage[0].release.repository == "https://openebs-archive.github.io/dynamic-nfs-provisioner"
    )
    error_message = "the NFS provisioner chart must be pinned."
  }
}

# An apply: the CA is read once the cluster exists.
# LAST IN THE FILE: it applies, and the cluster it leaves in the state cannot be
# destroyed (prevent_destroy), so no later run may turn the database off. The
# teardown is refused, which the runner reports and still passes.
run "the_sql_mode_reaches_the_database_module" {
  variables {
    postgres_sslmode = "verify-full"
  }

  assert {
    condition     = endswith(module.postgres[0].sql_sslrootcert, "/postgres-ca-acme-pg.pem")
    error_message = "postgres_sslmode must reach the database module."
  }

  assert {
    condition     = output.postgres_ca_certificate != "" && output.postgres_ca_certificate == module.postgres[0].ca_certificate
    error_message = "the cluster's CA bundle must be passed on."
  }
}
