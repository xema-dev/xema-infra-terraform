terraform {
  required_version = ">= 1.6"

  # The two providers whose source is not hashicorp/<name>; the stack pins their versions. Without
  # these the root would resolve hashicorp/keycloak and hashicorp/postgresql, which do not exist.
  required_providers {
    postgresql = { source = "cyrilgdn/postgresql" }
    keycloak   = { source = "keycloak/keycloak" }
  }

  # Remote state in a PRIVATE Azure Storage container. Backend config is partial:
  # the account/container/key live in backend.hcl, NOT here (that file holds
  # deployment-specific values and is git-ignored). Init with:
  #   terraform init -backend-config=backend.hcl
  # See backend.hcl.example for the shape.
  backend "azurerm" {}
}

module "substrate" {
  # A released tag, so that a copy of this directory works anywhere. Upgrade by
  # changing it, after reading CHANGELOG.md.
  source = "git::https://github.com/xema-dev/xema-infra-terraform.git//stacks/azure/xema-substrate?ref=v0.54.0"

  # --- identity: everything else is derived from these ---
  deployment_name = var.deployment_name
  environment     = var.environment
  region          = var.region
  apex_domain     = var.apex_domain
  tags            = var.tags

  # --- overrides for the four GLOBALLY-unique derived names (empty = derive) ---
  operator_vault_name       = var.operator_vault_name
  storage_account_name      = var.storage_account_name
  blob_recovery_window_days = var.blob_recovery_window_days
  postgres_server_name      = var.postgres_server_name
  redis_cache_name          = var.redis_cache_name

  # --- enable / disable toggles ---
  # Greenfield (default): everything true → create cluster + DB + DNS + blob +
  # vault + addons + realm. Consume mode: set enable_cluster /
  # enable_managed_postgres / enable_dns to false to consume cloud infra owned
  # by a separate "cloud substrate" Terraform; the stack then manages ONLY the
  # in-cluster and identity resources and reads the existing cluster by name.
  # See consume.tfvars.example.
  enable_cluster             = var.enable_cluster
  enable_managed_postgres    = var.enable_managed_postgres
  enable_dns                 = var.enable_dns
  enable_object_storage      = var.enable_object_storage
  enable_secrets_backend     = var.enable_secrets_backend
  enable_cache               = var.enable_cache
  enable_rwx_storage         = var.enable_rwx_storage
  rwx_recovery_window_days   = var.rwx_recovery_window_days
  rwx_snapshot_every_hours   = var.rwx_snapshot_every_hours
  rwx_snapshot_namespaces    = var.rwx_snapshot_namespaces
  enable_workload_namespaces = var.enable_workload_namespaces
  enable_gateway_tls         = var.enable_gateway_tls
  enable_identity_realm      = var.enable_identity_realm

  # --- the network, from stacks/azure/xema-foundation (applied first) ---
  network                         = var.network
  backing_services_network_access = var.backing_services_network_access

  # --- consume-mode facts (existing cluster / server) ---
  cluster_name                                  = var.cluster_name
  cluster_resource_group_name                   = var.cluster_resource_group_name
  existing_postgres_server_id                   = var.existing_postgres_server_id
  existing_postgres_host                        = var.existing_postgres_host
  existing_postgres_admin_login                 = var.existing_postgres_admin_login
  existing_postgres_admin_password_key_vault_id = var.existing_postgres_admin_password_key_vault_id
  postgres_admin_password_secret_name           = var.postgres_admin_password_secret_name

  # --- provider credentials ---
  azure_subscription_id  = var.azure_subscription_id
  keycloak_url           = var.keycloak_url
  keycloak_client_id     = var.keycloak_client_id
  keycloak_client_secret = var.keycloak_client_secret
  keycloak_admin_realm   = var.keycloak_admin_realm

  # --- sizing + cluster ---
  azure_sizing       = var.azure_sizing
  kubernetes_version = var.kubernetes_version
  node_pools         = var.node_pools
  default_pool_id    = var.default_pool_id

  # --- who may reach the API server: written by you, see variables.tf ---
  cluster_authorized_ip_ranges = var.cluster_authorized_ip_ranges

  # --- NetworkPolicy engine: NetworkPolicies have no effect without one ---
  cluster_network_policy_engine = var.cluster_network_policy_engine

  # --- RBAC: false = the pipeline writes no role assignment; a person grants required_role_assignments ---
  manage_role_assignments = var.manage_role_assignments

  # --- postgres ---
  postgres_network_access        = var.postgres_network_access
  postgres_public_firewall_rules = var.postgres_public_firewall_rules
  # The database roster is YOURS: derive it from what you deploy. The stack has
  # no default and refuses to plan without it.
  platform_databases = var.platform_databases
  # The installation's ownership marker, every Postgres role's comment. From
  # the deployment engine's roster, like platform_databases; never typed.
  postgres_ownership_marker = var.postgres_ownership_marker
  postgres_extensions       = var.postgres_extensions
  postgres_parameters       = var.postgres_parameters
  # From xema-deploy's postgres-tfvars command (README); null checks nothing.
  postgres_required_connections = var.postgres_required_connections
  postgres_scoped_pool_admin    = var.postgres_scoped_pool_admin
  # From the deployment engine's roster (xema-deploy), like platform_databases; null creates none.
  postgres_extension_template   = var.postgres_extension_template
  postgres_org_provisioner_role = var.postgres_org_provisioner_role

  # --- workload namespaces ---
  # The namespace roster is YOURS too — full names, nothing derived.
  workload_namespaces = var.workload_namespaces

  # --- dns ---
  dns_records = var.dns_records

  # --- secrets backend ---
  key_vault_secrets = var.key_vault_secrets

  # --- gateway + tls ---
  acme_email                         = var.acme_email
  acme_server                        = var.acme_server
  tls_solver                         = var.tls_solver
  cluster_issuer_name                = var.cluster_issuer_name
  secret_store_name                  = var.secret_store_name
  secret_store_boundaries            = var.secret_store_boundaries
  gateway_infrastructure_annotations = var.gateway_infrastructure_annotations
  gateway_implementation             = var.gateway_implementation
  customer_gateway                   = var.customer_gateway
  gateway_listeners                  = var.gateway_listeners
  max_request_body_mib               = var.max_request_body_mib
  gateway_load_balancer_ip           = var.gateway_load_balancer_ip

  # --- identity realm ---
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

output "required_role_assignments" {
  description = "Every role assignment the stack would create, whatever manage_role_assignments says; grant these when it is false."
  value       = module.substrate.required_role_assignments
}

output "secret_stores" {
  description = "Per secret trust boundary: its identity client id, namespaces and its own vault id. Null when the secrets backend is disabled."
  value       = module.substrate.secret_stores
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

output "postgres_role_passwords" {
  description = "Generated passwords for the derived Postgres roles."
  value       = module.substrate.postgres_role_passwords
  sensitive   = true
}

# The two in-cluster names the consumer's own manifests reference — read from
# the stack (also in substrate.gateway / substrate.gateway.cluster_issuer_name /
# substrate.secret_store_name), never restated.
output "gateway_parent_refs" {
  description = "The parentRefs HTTPRoutes attach to, one per HTTPS listener, keyed by listener name ({ name, namespace, section_name }); null when the gateway is disabled."
  value       = module.substrate.gateway_parent_refs
}

output "cluster_issuer_name" {
  description = "The ACME ClusterIssuer name for cert-manager.io/cluster-issuer; null when the gateway is disabled."
  value       = module.substrate.cluster_issuer_name
}

output "secret_store_name" {
  description = "The SecretStore name for ExternalSecret secretStoreRef.name (kind SecretStore); null when the secrets backend is disabled."
  value       = module.substrate.secret_store_name
}

output "dns_name_servers" {
  description = "Delegate the apex to these at the registrar."
  value       = module.substrate.dns_name_servers
}

output "realm_id" {
  description = "The managed Keycloak realm id."
  value       = module.substrate.realm_id
}

output "extension_buckets" {
  description = "Extension-claimed storage account names keyed by \"<extension>/<claim>\"."
  value       = module.substrate.extension_buckets
}
