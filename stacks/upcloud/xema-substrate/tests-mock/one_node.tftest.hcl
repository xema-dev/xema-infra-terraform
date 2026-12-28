# Run as: tofu test -test-directory=tests-mock
#
# The smallest installation (one-node.tfvars.example): one server, then growth.
# The runs share one state, in order. A mocked provider decides no replacement,
# and it gives a recreated cluster, network or database the same fixed id: the
# ids show only that each is still declared. README § One node says from the
# provider's schema what a change replaces.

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
  mock_resource "upcloud_managed_object_storage" {
    defaults = {
      endpoint = [{ domain_name = "objects.example", type = "public", iam_url = "https://iam.example", sts_url = "https://sts.example", mode = "public" }]
    }
  }
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
      id               = "database-1"
      service_host     = "private-db.example"
      service_port     = "11550"
      service_username = "upadmin"
      service_password = "mock"
      components = [
        { component = "pg", route = "dynamic", usage = "primary", host = "pg-dynamic-primary.example", port = 11561 },
      ]
    }
  }
}
mock_provider "postgresql" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}

variables {
  deployment_name         = "acme-prod"
  region                  = "de-fra1"
  object_storage_region   = "europe-2"
  kubernetes_version      = "1.34"
  control_plane_plan      = "plan"
  api_allowed_addresses   = ["203.0.113.10/32"]
  node_pools              = { generic = { size = "CLOUDNATIVE-8xCPU-48GB", node_count = 1 } }
  postgres_engine_version = "17"
  postgres_size           = "rdb.standard.2CPU-8GB"
  postgres_storage_gib    = 50
  platform_databases      = []
  buckets                 = ["artifacts"]
  workload_namespaces     = ["acme-prod"]
  rwx_backend             = "file_storage"
}

run "one_node" {
  command = apply

  assert {
    condition     = length(module.cluster.node_counts) == 1 && module.cluster.node_counts["generic"] == 1
    error_message = "one node must be planned."
  }

  assert {
    condition     = output.substrate.storage_class_name == "nfs-rwx-storage"
    error_message = "shared files must be on the class a second node can mount, from the first install."
  }

  assert {
    condition     = output.buckets == { artifacts = "acme-prod-artifacts" }
    error_message = "the bucket must be created."
  }

  assert {
    condition = (
      upcloud_file_storage.this[0].size == 250 &&
      one(upcloud_file_storage.this[0].network).ip_address == "10.0.0.250" &&
      upcloud_file_storage_share.this[0].path == "/shared" &&
      upcloud_file_storage_share_acl.this[0].target == "10.0.0.0/24" &&
      upcloud_file_storage_share_acl.this[0].permission == "rw"
    )
    error_message = "shared files must be on a File Storage that the private network mounts."
  }

  assert {
    condition     = length(output.file_storage_ids) == 1 && output.file_storage_ids[0] == upcloud_file_storage.this[0].id
    error_message = "a root must be able to watch the File Storage."
  }

  assert {
    condition = (
      module.rwx_storage[0].storage_class_parameters["server"] == "10.0.0.250" &&
      module.rwx_storage[0].storage_class_parameters["share"] == "/shared" &&
      module.rwx_storage[0].storage_class.provisioner == "nfs.csi.k8s.io" &&
      module.rwx_storage[0].storage_class.reclaim_policy == "Retain"
    )
    error_message = "the StorageClass must use the share and keep a deleted claim's files."
  }

  assert {
    condition = (
      module.rwx_storage[0].release.chart == "csi-driver-nfs" &&
      module.rwx_storage[0].release.version == "4.13.6" &&
      module.rwx_storage[0].release.namespace == "kube-system" &&
      module.rwx_storage[0].release.repository == "https://raw.githubusercontent.com/kubernetes-csi/csi-driver-nfs/master/charts"
    )
    error_message = "csi-driver-nfs must be installed at its pinned version."
  }
}

run "second_node_changes_only_the_count" {
  command = apply

  variables {
    node_pools = { generic = { size = "CLOUDNATIVE-8xCPU-48GB", node_count = 2 } }
  }

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.buckets == { artifacts = "acme-prod-artifacts" } &&
      length(module.cluster.node_counts) == 1 && module.cluster.node_counts["generic"] == 2 &&
      module.postgres.size == "rdb.standard.2CPU-8GB"
    )
    error_message = "a second node must change the node count and keep the database plan."
  }
}

run "back_to_one_node" {
  command = apply

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.buckets == { artifacts = "acme-prod-artifacts" } &&
      length(module.cluster.node_counts) == 1 && module.cluster.node_counts["generic"] == 1
    )
    error_message = "going back to one node must change the node count."
  }
}

run "larger_database_plan_on_the_same_database" {
  command = apply

  variables {
    postgres_size = "rdb.standard.4CPU-16GB"
  }

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.buckets == { artifacts = "acme-prod-artifacts" } &&
      module.postgres.size == "rdb.standard.4CPU-16GB" &&
      module.postgres.storage_gib == 50 &&
      length(module.cluster.node_counts) == 1 && module.cluster.node_counts["generic"] == 1
    )
    error_message = "a larger database plan must change the same database."
  }
}

run "kubernetes_version_is_not_applied_by_a_plan" {
  command = apply

  variables {
    kubernetes_version = "1.35"
  }

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.buckets == { artifacts = "acme-prod-artifacts" } &&
      length(module.cluster.node_counts) == 1 && module.cluster.node_counts["generic"] == 1 &&
      module.postgres.size == "rdb.standard.2CPU-8GB"
    )
    error_message = "with a changed version the plan must still declare the cluster, node group, database and buckets."
  }
}

run "node_group_replaced_beside_the_data" {
  command = apply

  variables {
    node_pools = { larger = { size = "CLOUDNATIVE-8xCPU-64GB", node_count = 1 } }
  }

  assert {
    condition = (
      output.cluster_id == "cluster-1" &&
      output.vpc_id == "network-1" &&
      module.postgres.cluster_id == "database-1" &&
      output.buckets == { artifacts = "acme-prod-artifacts" } &&
      length(module.cluster.node_counts) == 1 && module.cluster.node_counts["larger"] == 1 &&
      output.substrate.postgres_host == "private-db.example" &&
      output.substrate.storage_class_name == "nfs-rwx-storage"
    )
    error_message = "a new node group must leave the cluster, database, buckets and storage class."
  }
}

run "file_storage_grows_in_place" {
  command = apply

  variables {
    rwx_file_storage_size_gib = 500
  }

  assert {
    condition     = upcloud_file_storage.this[0].size == 500
    error_message = "more shared storage must be planned as the size of the File Storage."
  }
}

run "block_volume_backend_creates_no_file_storage" {
  command = apply

  variables {
    rwx_backend = "block_volume"
  }

  assert {
    condition     = length(upcloud_file_storage.this) == 0
    error_message = "the block_volume backend must create no File Storage."
  }

  assert {
    condition = (
      module.rwx_storage[0].release.chart == "nfs-provisioner" &&
      module.rwx_storage[0].release.version == "0.11.0" &&
      module.rwx_storage[0].release.namespace == "openebs" &&
      module.rwx_storage[0].release.repository == "https://openebs-archive.github.io/dynamic-nfs-provisioner" &&
      length(output.file_storage_ids) == 0 &&
      module.rwx_storage[0].storage_class.provisioner == "openebs.io/nfsrwx" &&
      module.rwx_storage[0].storage_class.reclaim_policy == "Delete"
    )
    error_message = "the block_volume backend must stay as it was."
  }
}

run "a_file_storage_below_the_minimum_is_refused" {
  command = plan

  variables {
    rwx_file_storage_size_gib = 100
  }

  expect_failures = [var.rwx_file_storage_size_gib]
}

run "chart_versions_are_the_callers" {
  command = plan

  variables {
    rwx_file_storage_chart_version = "4.13.5"
    rwx_chart_version              = "0.10.2"
  }

  assert {
    condition     = module.rwx_storage[0].release.version == "4.13.5"
    error_message = "file_storage must take its own version variable."
  }
}

run "block_volume_takes_its_own_chart_version" {
  command = plan

  variables {
    rwx_backend                    = "block_volume"
    rwx_file_storage_chart_version = "4.13.5"
    rwx_chart_version              = "0.10.2"
  }

  assert {
    condition     = module.rwx_storage[0].release.version == "0.10.2"
    error_message = "block_volume must take its own version variable."
  }
}

run "an_empty_driver_version_is_refused" {
  command = plan

  variables {
    rwx_file_storage_chart_version = ""
  }

  expect_failures = [var.rwx_file_storage_chart_version]
}
