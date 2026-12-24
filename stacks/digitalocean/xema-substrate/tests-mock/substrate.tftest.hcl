# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock

mock_provider "digitalocean" {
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
  do_token                   = "fake-token"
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

run "one_name_and_buckets" {
  command = plan

  variables {
    deployment_name = "acme-prod"
    cluster_name    = ""
    postgres_name   = ""
    default_pool_id = ""
    create_vpc      = true
    buckets         = ["files", "artifacts"]
  }

  assert {
    condition = (
      output.substrate.cluster_name == "acme-prod" &&
      output.substrate.blob_endpoint == "https://fra1.digitaloceanspaces.com" &&
      output.buckets["files"] == "acme-prod-files" &&
      length(digitalocean_spaces_key.buckets[0].grant) == 2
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
