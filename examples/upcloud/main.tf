terraform {
  required_version = ">= 1.11"

  # The provider whose source is not hashicorp/<name>; the stack pins its version.
  required_providers {
    upcloud    = { source = "UpCloudLtd/upcloud" }
    postgresql = { source = "cyrilgdn/postgresql" }
  }

  # Remote state in a PRIVATE bucket of UpCloud Managed Object Storage
  # (S3-compatible). Partial config: bucket, key and endpoint live in
  # backend.hcl (git-ignored), see backend.hcl.example:
  #   terraform init -backend-config=backend.hcl
  backend "s3" {}
}

module "substrate" {
  # A released tag, so that a copy of this directory works anywhere. Upgrade by
  # changing it, after reading CHANGELOG.md.
  source = "git::https://github.com/xema-dev/xema-infra-terraform.git//stacks/upcloud/xema-substrate?ref=v0.54.0"

  deployment_name       = var.deployment_name
  region                = var.region
  object_storage_region = var.object_storage_region
  tags                  = var.tags

  # --- cluster ---
  kubernetes_version = var.kubernetes_version
  control_plane_plan = var.control_plane_plan
  node_pools         = var.node_pools
  running            = var.running

  # --- who may connect: written by you, see variables.tf ---
  api_allowed_addresses      = var.api_allowed_addresses
  postgres_allowed_addresses = var.postgres_allowed_addresses

  # --- database ---
  postgres_engine_version   = var.postgres_engine_version
  postgres_size             = var.postgres_size
  postgres_node_count       = var.postgres_node_count
  postgres_storage_gib      = var.postgres_storage_gib
  platform_databases        = var.platform_databases
  postgres_roles            = var.postgres_roles
  postgres_database_owners  = var.postgres_database_owners
  postgres_ownership_marker = var.postgres_ownership_marker

  # --- object storage and in-cluster ---
  buckets             = var.buckets
  enable_rwx_storage  = var.enable_rwx_storage
  rwx_backend         = var.rwx_backend
  workload_namespaces = var.workload_namespaces
}

output "substrate" {
  description = "The binding contract: non-secret facts a consumer binds to (docs/CONTRACTS.md, Binding contract)."
  value       = module.substrate.substrate
}

output "postgres_uri" {
  description = "Admin connection URI of the database."
  value       = module.substrate.postgres_uri
  sensitive   = true
}

output "postgres_role_passwords" {
  description = "Generated passwords keyed by role name."
  value       = module.substrate.postgres_role_passwords
  sensitive   = true
}

output "buckets" {
  description = "Created bucket names keyed by logical name."
  value       = module.substrate.buckets
}

output "blob_region" {
  description = "Region of the object storage, which S3 clients sign with."
  value       = module.substrate.blob_region
}

output "blob_access_key_id" {
  description = "S3 access key id, limited to the buckets."
  value       = module.substrate.blob_access_key_id
  sensitive   = true
}

output "blob_secret_access_key" {
  description = "S3 secret access key, limited to the buckets."
  value       = module.substrate.blob_secret_access_key
  sensitive   = true
}

output "file_storage_ids" {
  description = "uuid of the File Storage of rwx_backend = \"file_storage\"; empty otherwise."
  value       = module.substrate.file_storage_ids
}
