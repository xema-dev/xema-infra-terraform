locals {
  # Names derive from deployment_name when the specific name is not given.
  cluster_name  = var.cluster_name != "" ? var.cluster_name : var.deployment_name
  postgres_name = var.postgres_name != "" ? var.postgres_name : (var.deployment_name != "" ? "${var.deployment_name}-pg" : "")
  # The default pool is the first one when not named.
  default_pool_id = var.default_pool_id != "" ? var.default_pool_id : try(keys(var.node_pools)[0], "")
  vpc_id          = var.create_vpc ? one(module.network[*].vpc_id) : var.vpc_id

  object_storage_region = var.object_storage_region != "" ? var.object_storage_region : var.region
  blob_endpoint         = length(var.buckets) > 0 ? "https://${local.object_storage_region}.digitaloceanspaces.com" : null

  # null: no database firewall (the provider's default). A list, empty included,
  # restricts the database to the cluster (created or consumed) and the listed
  # addresses. With no cluster named (database only) there is none to admit.
  firewall_needs_consumed_cluster = var.enable_managed_postgres && var.postgres_allowed_addresses != null && var.cluster_name != ""
  postgres_trusted_sources = var.postgres_allowed_addresses == null ? [] : concat(
    [for id in concat(module.cluster[*].cluster_id, data.digitalocean_kubernetes_cluster.existing[*].id) : { type = "k8s", value = id }],
    [for a in var.postgres_allowed_addresses : { type = "ip_addr", value = a }],
  )

  postgres_tenancy = var.postgres_sql_tenancy ? {
    ownership_marker = var.postgres_ownership_marker
    database_owners  = var.postgres_database_owners
    connect_grants = var.postgres_connect_grants != null ? var.postgres_connect_grants : {
      for r in var.postgres_roles : r => toset([for db, owner in var.postgres_database_owners : db if owner == r])
    }
    role_options       = var.postgres_role_options
    extension_template = var.postgres_extension_template
    public_sql         = try(length(var.postgres_allowed_addresses) > 0, false)
  } : null

  # Any in-cluster resource (RWX storage, namespaces) needs a kubernetes/helm
  # connection. When the cluster is consumed (not created) we read it by name.
  needs_kube = var.enable_rwx_storage || var.enable_workload_namespaces || var.enable_deployer_identity

  # Kubernetes connection: from the created cluster, else the existing one read
  # via the data source. Null when no in-cluster resource is managed (the
  # kubernetes/helm providers then stay unconfigured but unused).
  kube_host = var.enable_cluster ? one(module.cluster[*].endpoint) : one(data.digitalocean_kubernetes_cluster.existing[*].endpoint)
  kube_token = (var.enable_cluster
    ? one(module.cluster[*].token)
  : try(one(data.digitalocean_kubernetes_cluster.existing[*].kube_config[0].token), null))
  kube_ca_b64 = (var.enable_cluster
    ? one(module.cluster[*].cluster_ca_certificate)
  : try(one(data.digitalocean_kubernetes_cluster.existing[*].kube_config[0].cluster_ca_certificate), null))

  # The managed-Postgres cluster id that hosts extension-claimed dedicated
  # databases: the created cluster, else the existing shared cluster id the
  # operator supplies.
  ext_db_cluster_id = var.enable_managed_postgres ? one(module.postgres[*].cluster_id) : var.existing_database_cluster_id

  # Extension claim flattening, keyed by "<extension>/<claim>" so adding/removing
  # an extension only adds/removes its own resources.
  ext_buckets = merge([
    for bid, e in var.extensions :
    { for k, v in e.object_buckets : "${bid}/${k}" => v }
  ]...)

  ext_databases = merge([
    for bid, e in var.extensions :
    { for k, v in e.managed_databases : "${bid}/${k}" => v }
  ]...)

  ext_dns = merge([
    for bid, e in var.extensions :
    { for k, v in e.dns_records : "${bid}/${k}" => v }
  ]...)

  # Reshaped extension DNS records, merged into the dns module's input.
  ext_dns_records = {
    for k, v in local.ext_dns : k => {
      name  = v.name
      type  = v.type
      value = v.value
      ttl   = v.ttl
    }
  }
}
