# Run as: tofu test -test-directory=tests-mock

mock_provider "upcloud" {
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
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

run "paused_keeps_the_database" {
  command = plan

  variables {
    running = false
  }

  assert {
    condition     = module.cluster.node_counts["generic"] == 0
    error_message = "running = false must give 0 nodes."
  }

  assert {
    condition     = output.substrate.postgres_port == 11550 && output.substrate.cluster_name == "acme-prod"
    error_message = "the database and the cluster stay while paused."
  }
}
