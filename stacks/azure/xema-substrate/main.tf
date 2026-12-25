# The Azure substrate stack. Each area is independently toggleable (see
# variables.tf § enable_*) so a deployment can manage ONLY its in-cluster and
# identity resources and CONSUME cloud infra owned by a separate Terraform.
# Every name is DERIVED from var.deployment_name (locals.tf); nothing here
# names a deployment, a service or an application — the database and
# namespace rosters are inputs the consumer supplies.

# ---------------------------------------------------------------------------
# Cross-input guards. Terraform 1.6 validation blocks see one variable only, so
# the requirements that span inputs fail fast here, naming the input.
# ---------------------------------------------------------------------------

resource "terraform_data" "input_guards" {
  lifecycle {
    precondition {
      condition     = var.network != null || !(var.enable_cluster || (var.enable_managed_postgres && contains(["private", "private_endpoint"], var.postgres_network_access)) || length(local.private_endpoint_services_wanted) > 0)
      error_message = "network is required when this stack creates the cluster, a private PostgreSQL server, or a private backing service: pass the foundation stack's `network` output."
    }
    precondition {
      condition     = var.network == null || alltrue([for s in local.private_endpoint_services : contains(keys(var.network.private_dns_zone_ids), s)])
      error_message = "A private backing service needs its private DNS zone: the foundation's private_link_services must include every one of ${jsonencode(local.private_endpoint_services_wanted)}."
    }
    precondition {
      condition     = !(var.key_vault_network_access == "service_endpoint" || var.backing_services_network_access == "service_endpoint") || length(var.service_endpoint_subnet_ids) > 0
      error_message = "key_vault_network_access or backing_services_network_access = \"service_endpoint\" requires service_endpoint_subnet_ids (the cluster and management subnets, with the Microsoft.KeyVault / Microsoft.Storage service endpoints enabled by their owner)."
    }
    precondition {
      condition     = !var.enable_dns || var.apex_domain != ""
      error_message = "enable_dns = true requires apex_domain."
    }
    precondition {
      condition     = !(var.enable_gateway_tls && local.dns01) || var.enable_dns
      error_message = "tls_solver = \"dns01-azure\" requires enable_dns = true (the solver edits this stack's zone through workload identity)."
    }
    precondition {
      condition     = !var.enable_identity_realm || var.keycloak_url != ""
      error_message = "enable_identity_realm = true requires keycloak_url."
    }
    precondition {
      condition     = !(var.enable_managed_postgres && var.enable_secrets_backend) || !contains(keys(var.key_vault_secrets), var.postgres_admin_password_secret_name)
      error_message = "key_vault_secrets has a key named \"${var.postgres_admin_password_secret_name}\", which is postgres_admin_password_secret_name — the secret this stack writes the created server's admin password to. Rename one of them."
    }
    precondition {
      condition     = var.rwx_recovery_window_days == null || var.enable_rwx_storage
      error_message = "rwx_recovery_window_days is set but enable_rwx_storage = false: this stack does not manage the StorageClass, so it cannot schedule snapshots of its claims. Enable it, or leave rwx_recovery_window_days null."
    }
    precondition {
      condition     = var.rwx_recovery_window_days == null || !var.enable_workload_namespaces || alltrue([for ns in var.rwx_snapshot_namespaces : contains(var.workload_namespaces, ns)])
      error_message = "rwx_snapshot_namespaces has a namespace that is not in workload_namespaces, which this stack creates: ${jsonencode([for ns in var.rwx_snapshot_namespaces : ns if !contains(var.workload_namespaces, ns)])}. Snapshotting a namespace that does not exist fails at apply."
    }
    precondition {
      condition     = !var.enable_deployer_identity || var.deployer_namespace != ""
      error_message = "enable_deployer_identity = true requires deployer_namespace: the namespace a deployment declares is a fact about the deployment, and the substrate refuses to invent one from deployment_name or from a directory."
    }
  }
}

# The ownership marker every Postgres role this stack creates carries as its
# comment (modules/postgres-tenancy). Required only when a role is created, a
# fact spanning three inputs, so it is a precondition here rather than a
# validation (cross-variable validation needs Terraform 1.9 / OpenTofu 1.8;
# this stack supports 1.6). Both tenancy calls read the marker THROUGH this
# resource (`.input`, known at plan): when the precondition fails, OpenTofu
# skips them, so the refusal is this one message, naming the input, and never
# a module's validation of a null.
resource "terraform_data" "postgres_ownership_marker" {
  input = var.postgres_ownership_marker

  lifecycle {
    precondition {
      condition     = var.postgres_role_ownership != "installation" || var.postgres_ownership_marker != null || !(var.enable_managed_postgres || length(local.postgres_databases) > 0)
      error_message = "This stack creates Postgres roles (enable_managed_postgres, or a non-empty platform_databases), so it requires postgres_ownership_marker: the installation's `xema-deploy:managed deployment=<installation>`, written as every role's comment so `xema installation import` recognises the roles. Take it from the deployment engine's roster (generate-postgres-database-bootstrap.mjs --terraform-roster); never type it. A tenant that belongs to no installation is declared with postgres_role_ownership = \"unowned\" (and no marker), never with a made-up marker."
    }
    precondition {
      condition     = var.postgres_role_ownership != "unowned" || var.postgres_ownership_marker == null
      error_message = "postgres_role_ownership = \"unowned\" and postgres_ownership_marker are mutually exclusive: unowned roles are never stamped, so no installation can adopt them. Unset postgres_ownership_marker, or use postgres_role_ownership = \"installation\"."
    }
    precondition {
      condition     = var.postgres_required_connections == null || !var.enable_managed_postgres || local.postgres_max_connections == null || local.postgres_max_connections >= var.postgres_required_connections
      error_message = "The deployment needs ${coalesce(var.postgres_required_connections, 0)} Postgres connections (postgres_required_connections) but postgres_parameters.max_connections is ${coalesce(local.postgres_max_connections, 0)}. Move azure_sizing.postgres_sku_name to a larger SKU and set postgres_parameters.max_connections to at least ${coalesce(var.postgres_required_connections, 0)}, or raise postgres_parameters.max_connections to that."
    }
  }
}

# ---------------------------------------------------------------------------
# Cloud infra (optional — usually owned by a separate "cloud substrate" tf)
# ---------------------------------------------------------------------------

module "cluster" {
  source = "../../../modules/providers/azure/cluster"
  count  = var.enable_cluster ? 1 : 0

  manage_role_assignments = var.manage_role_assignments

  name                            = local.cluster_name
  region                          = var.region
  kubernetes_version              = var.kubernetes_version
  node_pools                      = var.node_pools
  default_pool_id                 = var.default_pool_id
  resource_group_name             = local.cluster_resource_group_name
  vnet_id                         = local.vpc_id
  node_subnet_id                  = var.network == null ? "" : var.network.aks_subnet_id
  sku_tier                        = var.azure_sizing.aks_sku_tier
  automatic_upgrade_channel       = var.cluster_automatic_upgrade_channel
  node_os_upgrade_channel         = var.cluster_node_os_upgrade_channel
  maintenance_window_auto_upgrade = var.cluster_maintenance_window_auto_upgrade
  maintenance_window_node_os      = var.cluster_maintenance_window_node_os
  authorized_ip_ranges            = var.cluster_authorized_ip_ranges
  enable_log_analytics            = var.cluster_enable_log_analytics
  tags                            = local.tags

  outbound_type                       = var.cluster_outbound_type
  custom_ca_trust_certificates        = var.cluster_custom_ca_trust_certificates
  route_table_id                      = var.network == null ? "" : var.network.route_table_id
  private_cluster_enabled             = var.cluster_private != null
  private_cluster_public_fqdn_enabled = var.cluster_private != null ? var.cluster_private.public_fqdn : false
  private_dns_zone_id                 = var.cluster_private != null ? var.cluster_private.private_dns_zone : null
  entra_rbac                          = var.cluster_entra_rbac
  network_policy_engine               = var.cluster_network_policy_engine
  auto_scaler_profile                 = var.cluster_auto_scaler_profile

  # null = the cluster module's own defaults (its range variables are non-nullable).
  service_cidr   = var.cluster_address_ranges != null ? var.cluster_address_ranges.service_cidr : null
  dns_service_ip = var.cluster_address_ranges != null ? var.cluster_address_ranges.dns_service_ip : null
  pod_cidr       = var.cluster_address_ranges != null ? var.cluster_address_ranges.pod_cidr : null
}

# When NOT creating the cluster, read the existing one by name so the
# kubernetes/helm providers can target it and workload identity can federate
# against its OIDC issuer.
data "azurerm_kubernetes_cluster" "existing" {
  count = (!var.enable_cluster && local.needs_cluster_facts) ? 1 : 0

  name                = local.cluster_name
  resource_group_name = local.cluster_resource_group_name
}

# Minted HERE so the postgresql provider can be configured without reading a
# module output (see locals.tf). Kept in state, exposed as a sensitive output.
resource "random_password" "postgres_admin" {
  count = var.enable_managed_postgres && var.postgres_administrator_password == "" ? 1 : 0

  length  = 32
  special = false
}

module "postgres" {
  source = "../../../modules/providers/azure/managed-postgres"
  count  = var.enable_managed_postgres ? 1 : 0

  name           = local.postgres_name
  region         = var.region
  engine_version = var.postgres_engine_version
  size           = var.azure_sizing.postgres_sku_name
  storage_mb     = var.azure_sizing.postgres_storage_mb
  node_count     = var.azure_sizing.postgres_ha ? 2 : 1
  zone           = var.postgres_zone == null ? "" : var.postgres_zone

  network_access        = var.postgres_network_access
  vpc_id                = local.vpc_id
  delegated_subnet_id   = var.postgres_network_access == "private" ? local.delegated_subnet_id : ""
  resource_group_name   = var.resource_group_name
  public_firewall_rules = var.postgres_public_firewall_rules

  private_dns_zone_name           = local.postgres_private_dns_zone_name
  administrator_login             = local.pg_admin_login
  generate_administrator_password = false # minted by the stack (random_password.postgres_admin) or supplied
  administrator_password          = local.pg_admin_password
  backup_retention_days           = local.postgres_backup_retention
  extensions                      = var.postgres_extensions
  parameters                      = var.postgres_parameters

  databases       = local.postgres_databases
  database_owners = local.postgres_database_owners
  roles           = local.postgres_roles
  role_options    = local.postgres_role_options
  connect_grants  = local.postgres_connect_grants
  tags            = local.tags

  # Every role carries the installation's marker; the psql step that writes it
  # connects where the stack's postgresql provider does (providers.tf).
  ownership_marker = terraform_data.postgres_ownership_marker.input
  role_ownership   = var.postgres_role_ownership
  sql_host         = local.pg_host

  scoped_pool_admin          = local.postgres_scoped_pool_admin
  scoped_pool_admin_password = local.postgres_pool_admin_password

  pooler_auth          = var.postgres_pooler_auth
  pooler_auth_password = var.postgres_pooler_auth_password
  pooler_auth_grants   = var.postgres_pooler_auth_grants

  extension_template = var.postgres_extension_template
}

# The roots that verify a Flexible Server, created here or consumed.
module "postgres_public_roots" {
  source = "../../../modules/providers/azure/postgres-public-roots"
}

# CONSUME MODE: the server already exists — another environment's, another
# team's, a server shared between this deployment's dev and prod — so it has no
# control plane this stack owns, and the tenancy is done INSIDE it, over SQL,
# by modules/postgres-tenancy through the postgresql provider (providers.tf,
# which targets the existing server's admin credentials in this mode).
#
# The databases and roles are the SAME derivation the created server gets
# (locals.tf): `<deployment>_<name>` for every platform_databases entry, the
# `<deployment>` app role and its `_provisioner` sibling. So two instances of
# this stack — one per environment — pointed at ONE server each ensure exactly
# their own set, and neither can name the other's: every name carries its
# deployment. Until this existed a consumed server got NO databases and NO roles
# from here, so every environment after the first had no producer for them.
#
# The tenancy module creates-or-adopts what it is told and touches nothing
# else (no drop of unnamed databases), which is what makes a shared server safe
# to manage from N stacks. ABSENT IS THE IDENTITY: an empty platform_databases
# in consume mode instantiates nothing — a consumer that manages its tenancy
# elsewhere keeps exactly today's plan.
module "postgres_tenancy" {
  source = "../../../modules/postgres-tenancy"
  count  = !var.enable_managed_postgres && length(local.postgres_databases) > 0 ? 1 : 0

  # The provider's username (providers.tf). On PostgreSQL 16+ the module grants
  # it every managed role, without which the ownership and grants below cannot
  # be applied by a non-superuser admin (modules/postgres-tenancy/README.md).
  connecting_role = local.pg_admin_login

  # The marker step (psql) connects exactly as the provider does (providers.tf).
  connecting_password = local.pg_admin_password
  sql_connection      = { host = local.pg_host, port = 5432, database = "postgres", sslmode = "require" }
  ownership_marker    = terraform_data.postgres_ownership_marker.input
  role_ownership      = var.postgres_role_ownership

  databases    = local.postgres_databases
  roles        = toset(local.postgres_roles)
  role_options = local.postgres_role_options

  # The same ownership rule as the created server (locals.tf).
  database_owners = local.postgres_database_owners
  connect_grants  = local.postgres_connect_grants

  scoped_pool_admin          = local.postgres_scoped_pool_admin
  scoped_pool_admin_password = local.postgres_pool_admin_password

  pooler_auth          = var.postgres_pooler_auth
  pooler_auth_password = var.postgres_pooler_auth_password
  pooler_auth_grants   = var.postgres_pooler_auth_grants

  extension_template = var.postgres_extension_template
}

# In consume mode with no platform_databases nothing above runs, so what these
# inputs ask for is not created; say so.
check "postgres_tenancy_inputs_without_databases" {
  assert {
    condition = var.enable_managed_postgres || length(local.postgres_databases) > 0 || (
      var.postgres_scoped_pool_admin == null
      && var.postgres_pooler_auth == null
      && nonsensitive(var.postgres_pooler_auth_password == null)
      && var.postgres_pooler_auth_grants == null
      && var.postgres_extension_template == null
    )
    error_message = "platform_databases is empty and enable_managed_postgres is false, so this stack manages no Postgres tenancy: postgres_scoped_pool_admin, postgres_pooler_auth, postgres_pooler_auth_password, postgres_pooler_auth_grants and postgres_extension_template do nothing here. Apply them where the tenancy is managed, or list this deployment's databases in platform_databases."
  }
}

# The scoped plane's pool admin password, read from the deployment's vault where
# its secrets phase wrote it (variables.tf § postgres_scoped_pool_admin). The
# secrets phase mints it and is its one writer; this stack only sets the role
# to it, as the self-hosted Postgres host door does.
data "azurerm_key_vault_secret" "postgres_pool_admin_password" {
  # Read only where a tenancy uses it: an input that does nothing must not fail
  # the plan over a secret that does not exist.
  count = var.postgres_scoped_pool_admin != null && (var.enable_managed_postgres || length(local.postgres_databases) > 0) ? 1 : 0

  name         = var.postgres_scoped_pool_admin.password_secret_name
  key_vault_id = var.postgres_scoped_pool_admin.password_key_vault_id
}

# The existing server's admin password, read from the Key Vault the creating
# instance wrote it to (variables.tf § existing_postgres_admin_password_key_vault_id)
# — by reference, never typed, never another root's state. The preconditions
# run before the read, so a missing input is named instead of surfacing as an
# Azure 404 or a provider connection error.
data "azurerm_key_vault_secret" "existing_postgres_admin" {
  count = local.pg_consume_runs_sql ? 1 : 0

  name         = var.postgres_admin_password_secret_name
  key_vault_id = var.existing_postgres_admin_password_key_vault_id

  lifecycle {
    precondition {
      condition     = var.existing_postgres_host != "" && var.existing_postgres_admin_login != ""
      error_message = "enable_managed_postgres = false with something to ensure on the existing server (a non-empty platform_databases, or an extension managed_databases claim), so this stack connects to it over SQL — set existing_postgres_host and existing_postgres_admin_login, or pass platform_databases = [] if the tenancy is managed elsewhere."
    }
    precondition {
      condition     = var.existing_postgres_admin_password_key_vault_id != ""
      error_message = "enable_managed_postgres = false with something to ensure on the existing server, so its admin password is read from Key Vault — set existing_postgres_admin_password_key_vault_id to the vault the creating instance wrote it to (secret \"${var.postgres_admin_password_secret_name}\"), or pass platform_databases = [] if the tenancy is managed elsewhere."
    }
  }
}

module "dns" {
  source = "../../../modules/providers/azure/dns"
  count  = var.enable_dns ? 1 : 0

  manage_role_assignments = var.manage_role_assignments

  domain = var.apex_domain
  region = var.region

  # Base records MERGED with the extension-claimed records (extensions.tf).
  records             = merge(var.dns_records, local.ext_dns_records)
  resource_group_name = var.resource_group_name

  # The cert-manager DNS-01 identity, only when that solver is in use.
  dns01_workload_identity = {
    enabled         = var.enable_gateway_tls && local.dns01
    oidc_issuer_url = local.oidc_issuer_url
  }

  tags = local.tags
}

module "blob" {
  source = "../../../modules/providers/azure/object-bucket"
  count  = var.enable_object_storage ? 1 : 0

  name                 = local.blob_account_name
  region               = var.region
  acl                  = "private"
  versioning           = var.blob_versioning
  recovery_window_days = var.blob_recovery_window_days
  cors_rules           = var.blob_cors_rules
  replication          = var.azure_sizing.blob_replication
  containers           = local.blob_containers

  # service_endpoint mode keeps the public endpoint ON (service endpoints need
  # it) and closes it with the network rules: deny, admit only the subnets.
  public_network_access_enabled = local.storage_public_access
  network_rules                 = local.storage_service_endpoint ? local.service_endpoint_network_rules : null
  resource_group_name           = var.resource_group_name
  tags                          = local.tags
}

module "vault_names" {
  source = "../../../modules/providers/azure/vault-names"

  deployment_name     = local.dep
  operator_vault_name = var.operator_vault_name
  boundaries          = { for k, b in(var.enable_secrets_backend ? var.secret_store_boundaries : {}) : k => { vault_name = b.vault_name } }
}

module "secrets_backend" {
  source = "../../../modules/providers/azure/secrets-backend"
  count  = var.enable_secrets_backend ? 1 : 0

  manage_role_assignments = var.manage_role_assignments

  name   = module.vault_names.operator
  region = var.region

  # The seeded secrets, plus the created server's admin password under
  # postgres_admin_password_secret_name (locals.tf) — the one place a consume-
  # mode instance on the same server reads it from.
  secret_names  = setunion(keys(var.key_vault_secrets), local.pg_admin_password_secret_names)
  secret_values = sensitive(merge(var.key_vault_secrets, local.pg_admin_password_secret))

  # The OPERATOR vault: break-glass/infra secrets, never projected into the cluster. No reader
  # identity, no SecretStore, never handed to the external-secrets add-on; only the principal
  # running Terraform gets Secrets Officer (module default).
  purge_protection_enabled      = true
  public_network_access_enabled = local.key_vault_public_access
  network_acls                  = local.key_vault_service_endpoint ? local.service_endpoint_network_rules : null
  resource_group_name           = var.resource_group_name
  tags                          = local.tags

  # Seeding is a data-plane write: it needs the vault's private endpoint (which carries its DNS
  # record), not only the role grant. The endpoint (with its DNS record) is composed below from this vault's id.
  # With key_vault_network_access = "service_endpoint" there is none: the write goes through the
  # caller's subnet service endpoint, so Terraform must run from an admitted subnet.
  seed_prerequisites = module.operator_vault_private_endpoint[*].id
}

# One vault per secret trust boundary: holds that boundary's secrets only and is readable only by
# the identity the add-on creates for it. Seeding is the consumer's own job, with its own role.
module "boundary_vault" {
  source   = "../../../modules/providers/azure/secrets-backend"
  for_each = var.enable_secrets_backend ? var.secret_store_boundaries : {}

  manage_role_assignments = var.manage_role_assignments

  name   = module.vault_names.boundaries[each.key]
  region = var.region

  secret_names                   = []
  secret_values                  = sensitive({})
  grant_deployer_secrets_officer = false

  purge_protection_enabled      = true
  public_network_access_enabled = local.key_vault_public_access
  network_acls                  = local.key_vault_service_endpoint ? local.service_endpoint_network_rules : null
  resource_group_name           = var.resource_group_name
  tags                          = merge(local.tags, { secret-boundary = each.key })
}

module "cache" {
  source = "../../../modules/providers/azure/cache"
  count  = var.enable_cache ? 1 : 0

  name     = local.redis_name
  region   = var.region
  sku      = var.azure_sizing.redis_sku
  capacity = var.azure_sizing.redis_capacity

  public_network_access_enabled = !local.cache_private
  resource_group_name           = var.resource_group_name
  tags                          = local.tags
}

# Optional container registry: Premium, private only, AcrPull for the cluster's
# kubelet identity. The identity that PUSHES images is the consumer's own CI
# principal, granted AcrPush by the consumer — never created here.
module "container_registry" {
  source = "../../../modules/providers/azure/container-registry"
  count  = var.enable_container_registry ? 1 : 0

  manage_role_assignments = var.manage_role_assignments

  name                = local.registry_name
  region              = var.region
  resource_group_name = var.resource_group_name
  tags                = local.tags

  pull_principal_ids = { kubelet = local.kubelet_identity_object_id }
}

# ---------------------------------------------------------------------------
# Private endpoints — one per created backing service when
# backing_services_network_access = "private" (the cache also under
# "service_endpoint"), one per key vault unless key_vault_network_access =
# "service_endpoint", and always one for the registry. Each service module only turns
# its public endpoint off; the network side is composed here, in the network
# the foundation owns.
# ---------------------------------------------------------------------------

locals {
  private_endpoint_targets = {
    blob     = one(module.blob[*].account_id)
    redis    = one(module.cache[*].id)
    postgres = one(module.postgres[*].cluster_id)
    acr      = one(module.container_registry[*].id)
  }
}

# The operator vault's endpoint is its own module (not an entry of `private_endpoint`): the vault's
# seeded secrets wait for it, and a for_each module that both consumes and feeds the vault's module
# is a dependency cycle.
module "operator_vault_private_endpoint" {
  source = "../../../modules/providers/azure/private-endpoint"
  count  = var.network != null && var.enable_secrets_backend && !local.key_vault_service_endpoint ? 1 : 0

  name                = "${local.dep}-vault"
  region              = var.region
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : var.network.resource_group_name
  service             = "vault"
  target_resource_id  = module.secrets_backend[0].key_vault_id
  subnet_id           = var.network.private_endpoint_subnet_id
  private_dns_zone_id = var.network.private_dns_zone_ids["vault"]
  tags                = local.tags
}

# v0.15->v0.16 refactor: keeps a running operator vault's private endpoint; drop at v0.17.
moved {
  from = module.private_endpoint["vault"]
  to   = module.operator_vault_private_endpoint[0]
}

module "boundary_vault_private_endpoint" {
  source   = "../../../modules/providers/azure/private-endpoint"
  for_each = var.network == null || local.key_vault_service_endpoint ? {} : module.boundary_vault

  name                = "${local.dep}-vault-${each.key}"
  region              = var.region
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : var.network.resource_group_name
  service             = "vault"
  target_resource_id  = each.value.key_vault_id
  subnet_id           = var.network.private_endpoint_subnet_id
  private_dns_zone_id = var.network.private_dns_zone_ids["vault"]
  tags                = local.tags
}

module "private_endpoint" {
  source   = "../../../modules/providers/azure/private-endpoint"
  for_each = toset([for s in local.private_endpoint_services : s if s != "vault"])

  name                = "${local.dep}-${each.value}"
  region              = var.region
  resource_group_name = var.resource_group_name != "" ? var.resource_group_name : var.network.resource_group_name
  service             = each.value
  target_resource_id  = local.private_endpoint_targets[each.value]
  subnet_id           = var.network.private_endpoint_subnet_id
  private_dns_zone_id = var.network.private_dns_zone_ids[each.value]
  tags                = local.tags
}

# ---------------------------------------------------------------------------
# In-cluster + identity resources
# ---------------------------------------------------------------------------

# Azure Files CSI is built into AKS, so the provisioner chart is NOT managed —
# only the StorageClass, pointed at file.csi.azure.com with NFS parameters.
module "rwx_storage" {
  source = "../../../modules/cluster-addons/rwx-storage"
  count  = var.enable_rwx_storage ? 1 : 0

  manage_provisioner_chart  = false
  storage_class_name        = var.rwx_storage_class_name
  storage_class_provisioner = "file.csi.azure.com"
  storage_class_parameters  = local.rwx_storage_class_parameters
  is_default_class          = var.rwx_is_default_class
  allow_volume_expansion    = var.rwx_allow_volume_expansion

  # Scheduled snapshots: off unless rwx_recovery_window_days is set. The snapshot label is the one
  # the claims carry from the storage driver; the namespaces must exist before the schedules.
  recovery_window_days           = var.rwx_recovery_window_days
  snapshot_every_hours           = var.rwx_snapshot_every_hours
  snapshot_namespaces            = var.rwx_snapshot_namespaces
  snapshot_claim_labels          = { "xema.io/driver" = "azure_files" }
  namespaces_ready               = one(module.workload_namespaces[*].namespaces)
  snapscheduler_chart_repository = var.snapscheduler_chart_repository
  snapscheduler_chart_version    = var.snapscheduler_chart_version
  snapscheduler_images           = var.snapscheduler_images
}

# Pods resolve through the node's resolvers; on a VNet with custom DNS those
# cannot answer the private endpoints' zones, so CoreDNS forwards them to Azure DNS.
module "coredns_custom" {
  source = "../../../modules/cluster-addons/coredns-custom"
  count  = length(var.cluster_dns_forward_zones) > 0 ? 1 : 0

  zones = var.cluster_dns_forward_zones
}

module "workload_namespaces" {
  source = "../../../modules/cluster-addons/workload-namespaces"
  count  = var.enable_workload_namespaces ? 1 : 0

  namespaces = var.workload_namespaces
  labels     = var.workload_namespace_labels
}

module "deployer_identity" {
  source = "../../../modules/cluster-addons/deployer-identity"
  count  = var.enable_deployer_identity ? 1 : 0

  deployment_name       = local.dep
  namespace             = var.deployer_namespace
  additional_namespaces = var.deployer_additional_namespaces
  service_account_name  = var.deployer_service_account_name
  manage_namespaces     = var.deployer_manage_namespaces
  context_name          = var.deployer_context_name

  cluster_endpoint           = local.kube_host != null ? local.kube_host : ""
  cluster_ca_certificate_b64 = local.kube_ca_b64 != null ? local.kube_ca_b64 : ""
}

module "gateway_tls" {
  source = "../../../modules/cluster-addons/gateway-tls"
  count  = var.enable_gateway_tls ? 1 : 0

  acme_email          = var.acme_email
  acme_server         = var.acme_server
  tls_solver          = var.tls_solver
  cluster_issuer_name = var.cluster_issuer_name

  gateway_implementation             = var.gateway_implementation
  customer_gateway                   = var.customer_gateway
  listeners                          = var.gateway_listeners
  route_namespaces                   = var.workload_namespaces
  max_request_body_mib               = var.max_request_body_mib
  gateway_infrastructure_annotations = var.gateway_infrastructure_annotations
  data_plane_load_balancer_ip        = var.gateway_load_balancer_ip

  ngf_chart_repository          = var.ngf_chart_repository
  ngf_chart_version             = var.ngf_chart_version
  ngf_images                    = var.ngf_images
  cert_manager_chart_repository = var.cert_manager_chart_repository
  cert_manager_chart_version    = var.cert_manager_chart_version
  cert_manager_images           = var.cert_manager_images
  install_cert_manager          = var.install_cert_manager

  dns01_azure = local.dns01 && var.enable_dns ? {
    subscription_id     = module.dns[0].subscription_id
    resource_group_name = module.dns[0].resource_group_name
    hosted_zone_names   = [module.dns[0].domain]
    client_id           = module.dns[0].dns01_client_id
  } : null
}

# Standalone cert-manager: only where gateway_tls is absent, because gateway_tls then owns the one
# instance (it installs it for an issuer or for install_cert_manager). Exactly one in every case.
module "cert_manager_images_plan" {
  source = "../../../modules/cluster-addons/gateway-tls/images-plan"
  count  = local.standalone_cert_manager ? 1 : 0

  cert_manager_images = var.cert_manager_images
}

module "cert_manager" {
  source = "../../../modules/cluster-addons/cert-manager"
  count  = local.standalone_cert_manager ? 1 : 0

  chart_repository = var.cert_manager_chart_repository
  chart_version    = var.cert_manager_chart_version
  images_values    = one(module.cert_manager_images_plan[*].cert_manager_values)
}

# The secret store is installed with the key vault, whatever serves inbound traffic: workloads
# need their secrets from the first one on.
module "external_secrets" {
  source = "../../../modules/cluster-addons/external-secrets"
  count  = var.enable_secrets_backend ? 1 : 0

  manage_role_assignments = var.manage_role_assignments

  # One vault per boundary. The operator vault is deliberately absent: nothing in it is readable
  # from the cluster.
  secret_stores = { for k, b in var.secret_store_boundaries : k => {
    namespaces   = b.namespaces
    key_vault_id = module.boundary_vault[k].key_vault_id
    vault_uri    = module.boundary_vault[k].vault_uri
  } }
  secret_store_name = var.secret_store_name

  chart_repository = var.external_secrets_chart_repository
  chart_version    = var.external_secrets_chart_version
  images           = var.external_secrets_images

  # "<deployment_name>-eso-<boundary>-<namespace>": one identity per boundary namespace.
  identity_name_prefix = "${local.dep}-eso"
  # The SecretStores are installed WITHOUT creating their namespace; a roster owned elsewhere
  # (enable_workload_namespaces = false) is not checked.
  known_namespaces = var.enable_workload_namespaces ? var.workload_namespaces : null

  region              = var.region
  resource_group_name = module.secrets_backend[0].resource_group_name
  oidc_issuer_url     = local.oidc_issuer_url
  tags                = local.tags

  # Only the in-cluster SecretStore releases wait for the namespaces; the Azure identities do not.
  namespaces_ready = one(module.workload_namespaces[*].namespaces)
}

module "identity_realm" {
  source = "../../../modules/identity-realm"
  count  = var.enable_identity_realm ? 1 : 0

  realm_name   = local.realm_name
  display_name = local.realm_display_name

  clients          = var.realm_clients
  realm_roles      = var.realm_roles
  protocol_mappers = var.realm_protocol_mappers
}

# The Azure role definition names this stack's enabled modules assign: the one list a bootstrap's
# RBAC-Administrator ABAC condition needs. The bootstrap calls modules/assigned-roles itself before
# any state exists; the stack exposes the same answer as the `assigned_role_names` output.
module "assigned_roles" {
  source = "../../../modules/assigned-roles"

  enable_cluster            = var.enable_cluster
  enable_container_registry = var.enable_container_registry
  enable_dns                = var.enable_dns
  enable_secrets_backend    = var.enable_secrets_backend
}

# The template's name is the application role's, the one the org database pool
# is configured with (xema-deploy's roster states both): a roster for another
# deployment must not create a template this one's pool never reads.
resource "terraform_data" "postgres_extension_template_name" {
  count = var.postgres_extension_template == null ? 0 : 1

  input = var.postgres_extension_template.name

  lifecycle {
    precondition {
      condition     = var.postgres_extension_template.name == "${local.postgres_app_role}_extension_template"
      error_message = "postgres_extension_template.name must be \"${local.postgres_app_role}_extension_template\" (the application role's template); the roster of another deployment was passed."
    }
  }
}
