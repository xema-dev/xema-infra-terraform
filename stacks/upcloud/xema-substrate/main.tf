# The UpCloud substrate stack: network, cluster, database with its roles and
# databases, object storage, and the in-cluster storage and namespaces. It
# manages no DNS zone and no identity realm (README). Nothing here names a
# service or an application: the database, bucket and namespace rosters are
# inputs the consumer supplies.

locals {
  has_buckets = length(var.buckets) > 0
  connect_grants = var.postgres_connect_grants != null ? var.postgres_connect_grants : {
    for r in var.postgres_roles : r => toset([for db, owner in var.postgres_database_owners : db if owner == r])
  }
  blob_endpoint = local.has_buckets ? "https://${one([for e in one(upcloud_managed_object_storage.this[*].endpoint) : e.domain_name if e.type == "public"])}" : null
}

module "network" {
  source = "../../../modules/providers/upcloud/network"

  name          = var.deployment_name
  region        = var.region
  cidr          = var.network_cidr
  private_nodes = var.private_nodes
  tags          = var.tags
}

module "cluster" {
  source = "../../../modules/providers/upcloud/cluster"

  name                  = var.deployment_name
  region                = var.region
  kubernetes_version    = var.kubernetes_version
  control_plane_plan    = var.control_plane_plan
  node_pools            = var.node_pools
  vpc_id                = module.network.network_id
  running               = var.running
  api_allowed_addresses = var.api_allowed_addresses
  private_nodes         = var.private_nodes
  tags                  = var.tags
}

module "postgres" {
  source = "../../../modules/providers/upcloud/managed-postgres"

  name                   = "${var.deployment_name}-pg"
  region                 = var.region
  engine_version         = var.postgres_engine_version
  size                   = var.postgres_size
  node_count             = var.postgres_node_count
  storage_gib            = var.postgres_storage_gib
  termination_protection = var.postgres_termination_protection

  vpc_id                   = module.network.network_id
  private_cidrs            = [module.network.cidr]
  public_allowed_addresses = var.postgres_allowed_addresses
  sql_tls                  = var.postgres_sql_tls

  databases          = var.platform_databases
  database_owners    = var.postgres_database_owners
  roles              = var.postgres_roles
  role_options       = var.postgres_role_options
  connect_grants     = local.connect_grants
  ownership_marker   = var.postgres_ownership_marker
  extension_template = var.postgres_extension_template
  tags               = var.tags

  scoped_pool_admin          = var.postgres_scoped_pool_admin
  scoped_pool_admin_password = var.postgres_scoped_pool_admin_password
}

# ── object storage: one service, one key limited to the buckets ────────────

resource "upcloud_managed_object_storage" "this" {
  count = local.has_buckets ? 1 : 0

  name              = var.deployment_name
  region            = var.object_storage_region
  configured_status = "started"
  labels            = var.tags

  network {
    family = "IPv4"
    name   = "public"
    type   = "public"
  }

  lifecycle {
    precondition {
      condition     = var.object_storage_region != ""
      error_message = "object_storage_region is required when buckets are declared."
    }
  }
}

module "bucket" {
  source   = "../../../modules/providers/upcloud/object-bucket"
  for_each = var.buckets

  name         = "${var.deployment_name}-${each.value}"
  service_uuid = one(upcloud_managed_object_storage.this[*].id)
  endpoint     = local.blob_endpoint
}

resource "upcloud_managed_object_storage_user" "this" {
  count = local.has_buckets ? 1 : 0

  username     = var.deployment_name
  service_uuid = one(upcloud_managed_object_storage.this[*].id)
}

resource "upcloud_managed_object_storage_user_access_key" "this" {
  count = local.has_buckets ? 1 : 0

  username     = one(upcloud_managed_object_storage_user.this[*].username)
  service_uuid = one(upcloud_managed_object_storage.this[*].id)
  status       = "Active"
}

resource "upcloud_managed_object_storage_policy" "this" {
  count = local.has_buckets ? 1 : 0

  name         = "${var.deployment_name}-buckets"
  service_uuid = one(upcloud_managed_object_storage.this[*].id)
  document = urlencode(jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["s3:*"]
      Resource = flatten([
        for b in var.buckets : [
          "arn:aws:s3:::${var.deployment_name}-${b}",
          "arn:aws:s3:::${var.deployment_name}-${b}/*",
        ]
      ])
    }]
  }))
}

resource "upcloud_managed_object_storage_user_policy" "this" {
  count = local.has_buckets ? 1 : 0

  name         = one(upcloud_managed_object_storage_policy.this[*].name)
  username     = one(upcloud_managed_object_storage_user.this[*].username)
  service_uuid = one(upcloud_managed_object_storage.this[*].id)
}

# ── in-cluster ─────────────────────────────────────────────────────────────

locals {
  use_file_storage = var.enable_rwx_storage && var.rwx_backend == "file_storage"

  # A fixed address high in the private network, so the StorageClass knows it.
  file_storage_address = cidrhost(var.network_cidr, -6)
  file_storage_path    = "/shared"
}

resource "upcloud_file_storage" "this" {
  count = local.use_file_storage ? 1 : 0

  name              = var.deployment_name
  zone              = var.region
  size              = var.rwx_file_storage_size_gib
  configured_status = "started"
  encrypt           = true
  labels            = var.tags

  network {
    family     = "IPv4"
    name       = "private"
    uuid       = module.network.network_id
    ip_address = local.file_storage_address
  }
}

resource "upcloud_file_storage_share" "this" {
  count = local.use_file_storage ? 1 : 0

  file_storage = one(upcloud_file_storage.this[*].id)
  name         = "shared"
  path         = local.file_storage_path
}

# Every address of the private network: the nodes, whichever they are.
resource "upcloud_file_storage_share_acl" "this" {
  count = local.use_file_storage ? 1 : 0

  file_storage = one(upcloud_file_storage.this[*].id)
  share_name   = one(upcloud_file_storage_share.this[*].name)
  name         = "nodes"
  target       = var.network_cidr
  permission   = "rw"
}

# Over the cluster's default block storage class, or over the File Storage share.
module "rwx_storage" {
  source = "../../../modules/cluster-addons/rwx-storage"
  count  = var.enable_rwx_storage ? 1 : 0

  storage_class_name = var.rwx_storage_class_name

  chart_repository          = local.use_file_storage ? "https://raw.githubusercontent.com/kubernetes-csi/csi-driver-nfs/master/charts" : "https://openebs-archive.github.io/dynamic-nfs-provisioner"
  chart_name                = local.use_file_storage ? "csi-driver-nfs" : "nfs-provisioner"
  chart_version             = var.rwx_chart_version != "" ? var.rwx_chart_version : (local.use_file_storage ? "4.13.6" : "0.11.0")
  release_name              = local.use_file_storage ? "csi-driver-nfs" : "openebs-nfs-provisioner"
  namespace                 = local.use_file_storage ? "kube-system" : "openebs"
  storage_class_provisioner = local.use_file_storage ? "nfs.csi.k8s.io" : "openebs.io/nfsrwx"
  storage_class_parameters  = local.use_file_storage ? { server = local.file_storage_address, share = local.file_storage_path } : {}
  # A deleted claim keeps its files on File Storage, as the block volumes do.
  reclaim_policy = local.use_file_storage ? "Retain" : "Delete"

  depends_on = [module.cluster, upcloud_file_storage_share_acl.this]
}

module "workload_namespaces" {
  source = "../../../modules/cluster-addons/workload-namespaces"
  count  = var.enable_workload_namespaces ? 1 : 0

  namespaces = var.workload_namespaces

  depends_on = [module.cluster]
}

resource "terraform_data" "input_guards" {
  lifecycle {
    precondition {
      condition     = !var.enable_deployer_identity || var.deployer_namespace != ""
      error_message = "enable_deployer_identity = true requires deployer_namespace: the namespace a deployment declares is a fact about the deployment."
    }
  }
}

module "deployer_identity" {
  source = "../../../modules/cluster-addons/deployer-identity"
  count  = var.enable_deployer_identity ? 1 : 0

  deployment_name       = var.deployment_name
  namespace             = var.deployer_namespace
  additional_namespaces = var.deployer_additional_namespaces
  service_account_name  = var.deployer_service_account_name
  manage_namespaces     = var.deployer_manage_namespaces
  context_name          = var.deployer_context_name

  cluster_endpoint           = var.cluster_endpoint
  cluster_ca_certificate_b64 = var.cluster_ca_certificate_b64

  depends_on = [module.cluster]
}
