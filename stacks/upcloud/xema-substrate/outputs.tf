output "cluster_id" {
  description = "Cluster uuid."
  value       = module.cluster.cluster_id
}

output "vpc_id" {
  description = "Private network uuid."
  value       = module.cluster.vpc_id
}

output "postgres_host" {
  description = "Private host of the database."
  value       = module.postgres.host
}

output "postgres_port" {
  description = "Postgres port."
  value       = module.postgres.port
}

output "postgres_uri" {
  description = "Admin connection URI of the database."
  value       = module.postgres.uri
  sensitive   = true
}

output "postgres_role_passwords" {
  description = "Passwords keyed by role name: the generated ones and, when set, the pool admin's (as passed in)."
  value = merge(
    module.postgres.role_passwords,
    { for role in module.postgres.pool_admin_role[*] : role => var.postgres_scoped_pool_admin_password },
  )
  sensitive = true
}

output "postgres_databases" {
  description = "The databases ensured (var.platform_databases, verbatim)."
  value       = var.platform_databases
}

output "storage_class_name" {
  description = "Name of the ReadWriteMany StorageClass; null when disabled."
  value       = one(module.rwx_storage[*].storage_class_name)
}

output "workload_namespaces" {
  description = "Namespaces ensured; null when disabled."
  value       = one(module.workload_namespaces[*].namespaces)
}

output "buckets" {
  description = "Created bucket names keyed by logical name."
  value       = { for k, m in module.bucket : k => m.bucket }
}

output "file_storage_ids" {
  description = "uuid of the File Storage holding the shared files, as a list so that its length is known at plan; empty unless rwx_backend is file_storage. It empties or changes when an apply would delete that File Storage (README § One node)."
  value       = upcloud_file_storage.this[*].id
}

output "blob_endpoint" {
  description = "S3 endpoint URL of the object storage; null without buckets."
  value       = local.blob_endpoint
}

output "blob_region" {
  description = "Region of the object storage, which S3 clients sign with; null without buckets."
  value       = local.has_buckets ? var.object_storage_region : null
}

output "blob_access_key_id" {
  description = "S3 access key id, limited to the buckets; null without buckets."
  value       = one(upcloud_managed_object_storage_user_access_key.this[*].access_key_id)
  sensitive   = true
}

output "blob_secret_access_key" {
  description = "S3 secret access key, limited to the buckets; null without buckets."
  value       = one(upcloud_managed_object_storage_user_access_key.this[*].secret_access_key)
  sensitive   = true
}

output "deployer_kubeconfig" {
  description = "Kubeconfig for the deployer ServiceAccount. A credential; null when disabled or cluster_endpoint is empty."
  value       = one(module.deployer_identity[*].deployer_kubeconfig)
  sensitive   = true
}

output "postgres_ca_certificate" {
  description = "PEM bundle that verifies the Postgres server with sslmode=verify-full. Null on UpCloud: the provider exposes no CA; take it from GET https://api.upcloud.com/1.3/database/certificate."
  value       = module.postgres.ca_certificate
}

# The BINDING CONTRACT (docs/CONTRACTS.md): one meaning per key on every
# cloud; null where this stack does not model the fact. Non-secret only.
output "substrate" {
  description = "Non-secret facts a consumer binds to, with the cross-cloud key shape of docs/CONTRACTS.md."
  value = {
    deployment_name = var.deployment_name
    environment     = null
    region          = var.region
    tenant_id       = null

    cluster_name                = var.deployment_name
    cluster_resource_group_name = null
    oidc_issuer_url             = null
    storage_class_name          = one(module.rwx_storage[*].storage_class_name)
    namespaces                  = one(module.workload_namespaces[*].namespaces)
    cluster_identity            = var.cluster_endpoint != "" ? one(module.deployer_identity[*].cluster_identity) : null

    postgres_host             = module.postgres.host
    postgres_port             = module.postgres.port
    postgres_app_role         = null
    postgres_provisioner_role = null
    postgres_databases        = var.platform_databases
    postgres_private_ip       = null

    blob_account          = null
    blob_endpoint         = local.blob_endpoint
    blob_container_prefix = null
    blob_private_ip       = null

    operator_vault_name = null
    operator_vault_uri  = null
    secret_store_name   = null
    secret_stores       = null

    redis_host = null
    redis_port = null

    dns_zone         = null
    dns_name_servers = null

    gateway = null

    keycloak_url = null
    realm_name   = null
  }
}
