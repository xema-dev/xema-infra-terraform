# The DigitalOcean substrate stack. Each area is independently toggleable (see
# variables.tf § enable_*) so a deployment can manage ONLY its in-cluster and
# identity resources (namespaces, RWX storage, identity realm, extension claims)
# and CONSUME cloud infra (cluster, database, DNS) owned by a separate Terraform.
# Nothing here names a service or an application — the database and namespace
# rosters are inputs the consumer supplies.

# ---------------------------------------------------------------------------
# Cloud infra (optional — usually owned by a separate "cloud substrate" tf)
# ---------------------------------------------------------------------------

module "cluster" {
  source = "../../../modules/providers/digitalocean/cluster"
  count  = var.enable_cluster ? 1 : 0

  name               = local.cluster_name
  region             = var.region
  kubernetes_version = var.kubernetes_version
  node_pools         = var.node_pools
  default_pool_id    = local.default_pool_id
  vpc_id             = local.vpc_id
  running            = var.running

  api_allowed_addresses = var.api_allowed_addresses
  ha                    = var.cluster_ha
  auto_upgrade          = var.cluster_auto_upgrade
  surge_upgrade         = var.cluster_surge_upgrade
  tags                  = var.tags
}

# When NOT creating the cluster, read the existing one by name: the
# kubernetes/helm providers target it for the in-cluster addons, and the
# database firewall admits it.
data "digitalocean_kubernetes_cluster" "existing" {
  count = (!var.enable_cluster && (local.needs_kube || local.firewall_needs_consumed_cluster)) ? 1 : 0
  name  = local.cluster_name
}

# A consumed database cluster's CA, for the workloads that verify it. The token
# needs database:read, and the id must be known at plan (it decides the count).
data "digitalocean_database_ca" "existing" {
  count      = !var.enable_managed_postgres && var.existing_database_cluster_id != "" ? 1 : 0
  cluster_id = var.existing_database_cluster_id
}

# A warning, not a refusal: roots that never set the list keep planning. The
# cluster module says the same of the API.
check "database_is_firewalled" {
  assert {
    condition     = !var.enable_managed_postgres || var.postgres_allowed_addresses != null
    error_message = "postgres_allowed_addresses is null: no database firewall is set, so the database accepts connections from every address (a credential is still needed). List the addresses that may reach it, or [] for the cluster only."
  }
}

check "consumed_cluster_admitted" {
  assert {
    condition     = var.enable_cluster || !var.enable_managed_postgres || var.postgres_allowed_addresses == null || var.deployment_name == "" || var.cluster_name != "" || local.needs_kube
    error_message = "the database firewall admits no cluster: with enable_cluster = false, set cluster_name to admit the cluster you consume (deployment_name alone does not name it)."
  }
}

module "postgres" {
  source = "../../../modules/providers/digitalocean/managed-postgres"
  count  = var.enable_managed_postgres ? 1 : 0

  name           = local.postgres_name
  region         = var.region
  engine_version = var.postgres_engine_version
  size           = var.postgres_size
  node_count     = var.postgres_node_count

  # Attach to the cluster's VPC (created cluster) or an explicit VPC, when set.
  vpc_id = local.vpc_id != "" ? local.vpc_id : (var.enable_cluster ? one(module.cluster[*].vpc_id) : "")

  storage_size_mib = var.postgres_storage_gib != null ? var.postgres_storage_gib * 1024 : null
  trusted_sources  = local.postgres_trusted_sources
  tenancy          = local.postgres_tenancy
  sql_sslmode      = var.postgres_sslmode

  databases = var.platform_databases
  roles     = var.postgres_roles
  tags      = var.tags
}

module "network" {
  source = "../../../modules/providers/digitalocean/network"
  count  = var.create_vpc ? 1 : 0

  name   = var.deployment_name
  region = var.region
  cidr   = var.network_cidr
}

# ---------------------------------------------------------------------------
# Platform object storage: the buckets and one key limited to them
# ---------------------------------------------------------------------------

module "bucket" {
  source   = "../../../modules/providers/digitalocean/object-bucket"
  for_each = var.buckets

  name   = "${var.deployment_name}-${each.value}"
  region = local.object_storage_region
}

resource "digitalocean_spaces_key" "buckets" {
  count = length(var.buckets) > 0 ? 1 : 0

  name = "${var.deployment_name}-buckets"

  dynamic "grant" {
    for_each = module.bucket
    content {
      bucket     = grant.value.bucket
      permission = "readwrite"
    }
  }
}

module "dns" {
  source = "../../../modules/providers/digitalocean/dns"
  count  = var.enable_dns ? 1 : 0

  domain = var.dns_domain

  # Base records MERGED with the extension-claimed records (extensions.tf).
  records = merge(var.dns_records, local.ext_dns_records)
}

# ---------------------------------------------------------------------------
# In-cluster + identity resources
# ---------------------------------------------------------------------------

module "rwx_storage" {
  source = "../../../modules/cluster-addons/rwx-storage"
  count  = var.enable_rwx_storage ? 1 : 0

  storage_class_name        = var.rwx_storage_class_name
  storage_class_provisioner = var.rwx_storage_provisioner
  chart_version             = var.rwx_chart_version
  is_default_class          = var.rwx_is_default_class
  manage_provisioner_chart  = var.rwx_manage_provisioner_chart
  allow_volume_expansion    = var.rwx_allow_volume_expansion
}

module "workload_namespaces" {
  source = "../../../modules/cluster-addons/workload-namespaces"
  count  = var.enable_workload_namespaces ? 1 : 0

  namespaces = var.workload_namespaces
  labels     = var.workload_namespace_labels
}

check "sql_tenancy_inputs_are_applied" {
  assert {
    condition = var.postgres_sql_tenancy || (
      var.postgres_ownership_marker == null && var.postgres_extension_template == null &&
      length(var.postgres_database_owners) == 0 && var.postgres_connect_grants == null && length(var.postgres_role_options) == 0
    )
    error_message = "postgres_database_owners, postgres_connect_grants, postgres_role_options, postgres_ownership_marker and postgres_extension_template are not applied while postgres_sql_tenancy = false."
  }
}

# Cross-input guard. A `validation` block sees one variable, so a requirement
# that spans two fails here, naming the input, before anything is created.
resource "terraform_data" "input_guards" {
  lifecycle {
    precondition {
      condition     = var.deployment_name != "" || (!var.create_vpc && length(var.buckets) == 0)
      error_message = "create_vpc and buckets need deployment_name: every name is derived from it."
    }
    precondition {
      condition     = (length(var.buckets) == 0 && length(local.ext_buckets) == 0) || (var.do_spaces_access_id != "" && var.do_spaces_secret_key != "")
      error_message = "buckets (var.buckets or an extension's object_buckets) need do_spaces_access_id and do_spaces_secret_key: Spaces does not accept do_token."
    }
    precondition {
      condition     = var.postgres_allowed_addresses == null || var.enable_cluster || var.cluster_name != "" || local.needs_kube || try(length(var.postgres_allowed_addresses) > 0, false)
      error_message = "postgres_allowed_addresses = [] means \"the cluster only\", and this stack neither creates one nor is given cluster_name: it would set no firewall. Set cluster_name, list the addresses or leave it null."
    }
    precondition {
      condition     = !var.create_vpc || var.vpc_id == ""
      error_message = "create_vpc = true and vpc_id are two answers to where the cluster lives; set one."
    }
    precondition {
      condition     = !var.enable_deployer_identity || var.deployer_deployment_name != ""
      error_message = "enable_deployer_identity = true requires deployer_deployment_name: it names the cluster-scoped objects, which must be unique per deployment on a shared cluster."
    }
    precondition {
      condition     = !var.enable_deployer_identity || var.deployer_namespace != ""
      error_message = "enable_deployer_identity = true requires deployer_namespace: the namespace a deployment declares is a fact about the deployment, and the substrate refuses to invent one from deployment_name or from a directory."
    }
    precondition {
      condition     = var.rwx_recovery_window_days == null
      error_message = "rwx_recovery_window_days is not available on DigitalOcean: the default RWX provisioner (openebs.io/nfsrwx) keeps each share on its own block volume whose snapshots are only crash-consistent and limited to 25, and no restore of a share has been proved here. Snapshots are scheduled on Azure Files only. Leave rwx_recovery_window_days null; the deployment has no scheduled recovery of its shared storage on this cloud."
    }
  }
}

module "deployer_identity" {
  source = "../../../modules/cluster-addons/deployer-identity"
  count  = var.enable_deployer_identity ? 1 : 0

  deployment_name       = var.deployer_deployment_name
  namespace             = var.deployer_namespace
  additional_namespaces = var.deployer_additional_namespaces
  service_account_name  = var.deployer_service_account_name
  manage_namespaces     = var.deployer_manage_namespaces
  context_name          = var.deployer_context_name

  cluster_endpoint           = local.kube_host != null ? local.kube_host : ""
  cluster_ca_certificate_b64 = local.kube_ca_b64 != null ? local.kube_ca_b64 : ""
}

module "identity_realm" {
  source = "../../../modules/identity-realm"
  count  = var.enable_identity_realm ? 1 : 0

  realm_name   = var.realm_name
  display_name = var.realm_display_name

  clients          = var.realm_clients
  realm_roles      = var.realm_roles
  protocol_mappers = var.realm_protocol_mappers
}
