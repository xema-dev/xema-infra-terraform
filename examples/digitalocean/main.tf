terraform {
  required_version = ">= 1.6"

  # The providers whose source is not hashicorp/<name>; the stack pins their versions.
  required_providers {
    digitalocean = { source = "digitalocean/digitalocean" }
    keycloak     = { source = "keycloak/keycloak" }
    postgresql   = { source = "cyrilgdn/postgresql" }
  }

  # Remote state in a PRIVATE DigitalOcean Spaces bucket (S3-compatible).
  # Backend config is partial: the bucket/key/endpoint live in backend.hcl, NOT
  # here (that file holds deployment-specific values and is git-ignored). Init with:
  #   terraform init -backend-config=backend.hcl
  # See backend.hcl.example for the shape.
  backend "s3" {}
}

module "substrate" {
  # A released tag, so that a copy of this directory works anywhere. Upgrade by
  # changing it, after reading CHANGELOG.md.
  source = "git::https://github.com/xema-dev/xema-infra-terraform.git//stacks/digitalocean/xema-substrate?ref=v0.54.0"

  # --- enable / disable toggles ---
  # Greenfield (default): everything true → create cluster + DB + DNS + addons +
  # realm. Consume mode: set enable_cluster/enable_managed_postgres/enable_dns to
  # false to consume cloud infra owned by a separate "cloud substrate" Terraform;
  # the stack then manages ONLY the in-cluster and identity resources and reads
  # the existing cluster by name. See consume.tfvars.example.
  enable_cluster             = var.enable_cluster
  enable_managed_postgres    = var.enable_managed_postgres
  enable_dns                 = var.enable_dns
  enable_rwx_storage         = var.enable_rwx_storage
  enable_workload_namespaces = var.enable_workload_namespaces
  enable_identity_realm      = var.enable_identity_realm

  # Provider id of an existing managed-Postgres cluster to host extension
  # databases when enable_managed_postgres = false (consume mode).
  existing_database_cluster_id = var.existing_database_cluster_id

  # --- provider credentials ---
  do_token               = var.do_token
  do_spaces_access_id    = var.do_spaces_access_id
  do_spaces_secret_key   = var.do_spaces_secret_key
  keycloak_url           = var.keycloak_url
  keycloak_client_id     = var.keycloak_client_id
  keycloak_client_secret = var.keycloak_client_secret
  keycloak_admin_realm   = var.keycloak_admin_realm

  # --- global placement ---
  region = var.region
  tags   = var.tags

  # --- cluster ---
  cluster_name       = var.cluster_name
  kubernetes_version = var.kubernetes_version
  node_pools         = var.node_pools
  default_pool_id    = var.default_pool_id
  vpc_id             = var.vpc_id

  # --- who may connect: written by you, see variables.tf ---
  api_allowed_addresses      = var.api_allowed_addresses
  postgres_allowed_addresses = var.postgres_allowed_addresses

  # --- postgres ---
  postgres_name           = var.postgres_name
  postgres_engine_version = var.postgres_engine_version
  postgres_size           = var.postgres_size
  # The database roster is YOURS: derive it from what you deploy. The stack has
  # no default and refuses to plan without it ([] when consuming a cluster).
  platform_databases = var.platform_databases
  postgres_roles     = var.postgres_roles

  # --- object storage and SQL tenancy (off by default) ---
  deployment_name             = var.deployment_name
  buckets                     = var.buckets
  object_storage_region       = var.object_storage_region
  postgres_sql_tenancy        = var.postgres_sql_tenancy
  postgres_sslmode            = var.postgres_sslmode
  postgres_ownership_marker   = var.postgres_ownership_marker
  postgres_database_owners    = var.postgres_database_owners
  postgres_connect_grants     = var.postgres_connect_grants
  postgres_role_options       = var.postgres_role_options
  postgres_extension_template = var.postgres_extension_template

  # --- shared storage ---
  rwx_storage_class_name = var.rwx_storage_class_name
  rwx_is_default_class   = var.rwx_is_default_class

  # --- workload namespaces ---
  # The namespace roster is YOURS too. No default.
  workload_namespaces = var.workload_namespaces

  # --- dns ---
  dns_domain  = var.dns_domain
  dns_records = var.dns_records

  # --- identity realm ---
  realm_name             = var.realm_name
  realm_display_name     = var.realm_display_name
  realm_clients          = var.realm_clients
  realm_roles            = var.realm_roles
  realm_protocol_mappers = var.realm_protocol_mappers

  # --- extension substrate claims ---
  extensions = var.extensions
}

output "substrate" {
  description = "The binding contract: non-secret facts a consumer binds to (docs/CONTRACTS.md § Binding contract)."
  value       = module.substrate.substrate
}

output "cluster_endpoint" {
  description = "Kubernetes API server URL."
  value       = module.substrate.cluster_endpoint
}

output "kubeconfig_raw" {
  description = "Raw kubeconfig YAML for the cluster."
  value       = module.substrate.kubeconfig_raw
  sensitive   = true
}

output "postgres_host" {
  description = "Managed Postgres host."
  value       = module.substrate.postgres_host
}

output "realm_id" {
  description = "The managed Keycloak realm id."
  value       = module.substrate.realm_id
}

output "extension_buckets" {
  description = "Extension-claimed bucket names keyed by \"<extension>/<claim>\"."
  value       = module.substrate.extension_buckets
}

output "postgres_uri" {
  description = "Admin connection URI of the created database."
  value       = module.substrate.postgres_uri
  sensitive   = true
}

output "postgres_role_passwords" {
  description = "Passwords generated with postgres_sql_tenancy, keyed by role name."
  value       = module.substrate.postgres_role_passwords
  sensitive   = true
}

output "postgres_ca_certificate" {
  description = "PEM bundle that verifies the database server."
  value       = module.substrate.postgres_ca_certificate
}

output "realm_client_secrets" {
  description = "Realm OIDC client secrets keyed by realm_clients key."
  value       = module.substrate.realm_client_secrets
  sensitive   = true
}

output "buckets" {
  description = "Created bucket names keyed by logical name."
  value       = module.substrate.buckets
}

output "blob_region" {
  description = "Region of the buckets, which S3 clients sign with."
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
