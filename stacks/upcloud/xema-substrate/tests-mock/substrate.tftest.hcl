# Run as: tofu test -test-directory=tests-mock
#
# The runs share one state, in order. A mocked provider decides no replacement
# and refuses no deletion: these runs hold what the configuration sends, and the
# provider's and the API's own behaviour needs a live run.

mock_provider "upcloud" {
  mock_resource "upcloud_network" {
    defaults = {
      id = "network-1"
    }
  }
  mock_resource "upcloud_kubernetes_cluster" {
    defaults = {
      id = "cluster-1"
    }
  }
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
      id               = "database-1"
      service_host     = "private-db.example"
      service_port     = "11550"
      service_username = "upadmin"
      service_password = "mock"
      service_uri      = "postgres://upadmin:mock@private-db.example:11550/defaultdb"
      components = [
        { component = "pg", route = "dynamic", usage = "primary", host = "pg-dynamic-primary.example", port = 11561 },
        { component = "pg", route = "dynamic", usage = "replica", host = "pg-dynamic-replica.example", port = 11562 },
      ]
    }
  }
}
mock_provider "postgresql" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}

variables {
  deployment_name            = "acme-prod"
  region                     = "de-fra1"
  object_storage_region      = "europe-2"
  kubernetes_version         = "1.34"
  control_plane_plan         = "plan"
  node_pools                 = { generic = { size = "size", node_count = 2 } }
  api_allowed_addresses      = ["203.0.113.10/32"]
  postgres_engine_version    = "17"
  postgres_size              = "size"
  postgres_storage_gib       = 50
  platform_databases         = []
  workload_namespaces        = ["apps"]
  enable_rwx_storage         = false
  enable_workload_namespaces = false
}

run "create" {
  command = apply

  assert {
    condition     = module.cluster.node_counts["generic"] == 2 && module.postgres.storage_gib == 50
    error_message = "the declared nodes and database storage must be created."
  }

  assert {
    condition     = module.postgres.termination_protection
    error_message = "by default the database must refuse deletion."
  }

  # docs/CONTRACTS.md, binding contract: every key but the registry and kubelet identity ones.
  assert {
    condition = toset(keys(output.substrate)) == toset([
      "deployment_name",
      "environment",
      "region",
      "tenant_id",
      "cluster_name",
      "cluster_resource_group_name",
      "oidc_issuer_url",
      "storage_class_name",
      "namespaces",
      "cluster_identity",
      "postgres_host",
      "postgres_port",
      "postgres_app_role",
      "postgres_provisioner_role",
      "postgres_databases",
      "postgres_private_ip",
      "blob_account",
      "blob_endpoint",
      "blob_container_prefix",
      "blob_private_ip",
      "operator_vault_name",
      "operator_vault_uri",
      "secret_store_name",
      "secret_stores",
      "redis_host",
      "redis_port",
      "dns_zone",
      "dns_name_servers",
      "gateway",
      "keycloak_url",
      "realm_name",
    ])
    error_message = "substrate must have exactly the contract's keys."
  }
}

run "second_plan_keeps_everything" {
  command = plan

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.substrate.postgres_host == "private-db.example" &&
      output.substrate.postgres_port == 11550
    )
    error_message = "the same inputs must keep the cluster, network, database and substrate."
  }
}

run "storage_grows_on_the_same_database" {
  command = apply

  variables {
    postgres_storage_gib = 100
  }

  assert {
    condition = (
      module.postgres.storage_gib == 100 &&
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.substrate.postgres_host == "private-db.example" &&
      output.substrate.postgres_port == 11550
    )
    error_message = "more storage must change the storage of the same database."
  }
}

run "paused_keeps_the_database" {
  command = apply

  variables {
    postgres_storage_gib = 100
    running              = false
  }

  assert {
    condition     = module.cluster.node_counts["generic"] == 0
    error_message = "running = false must give 0 nodes."
  }

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.substrate.postgres_host == "private-db.example" &&
      output.substrate.postgres_port == 11550
    )
    error_message = "the database and the cluster stay while paused."
  }
}

run "resumed_brings_the_nodes_back" {
  command = apply

  variables {
    postgres_storage_gib = 100
  }

  assert {
    condition = (
      module.cluster.node_counts["generic"] == 2 &&
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.substrate.postgres_host == "private-db.example" &&
      output.substrate.postgres_port == 11550
    )
    error_message = "resuming must bring the nodes back and change nothing else."
  }
}

run "protection_flag_reaches_the_database" {
  command = apply

  variables {
    postgres_storage_gib            = 100
    postgres_termination_protection = false
  }

  assert {
    condition     = !module.postgres.termination_protection && module.postgres.cluster_id == "database-1"
    error_message = "postgres_termination_protection = false must reach the same database."
  }
}

run "verify_without_a_ca_is_refused" {
  command = plan

  variables {
    postgres_sql_tls = { sslmode = "verify-full" }
  }

  expect_failures = [var.postgres_sql_tls]
}
