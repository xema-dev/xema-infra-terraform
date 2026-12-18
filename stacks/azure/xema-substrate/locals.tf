locals {
  # ---------------------------------------------------------------------------
  # Derived names. ONE input, every name a function of it.
  #
  # Two spellings, each forced by a namespace that cannot hold the other:
  #   dep     "acme-dev"  — DNS labels: Kubernetes namespaces, Azure resource
  #                         names, the Keycloak realm, the blob container prefix.
  #   pg      "acme_dev"  — Postgres identifiers (databases, roles): an unquoted
  #                         identifier cannot hold a hyphen, so "-" -> "_".
  #   compact "acmedev"   — storage account names: lowercase alphanumerics only.
  # The rewrites are total and injective on the validated input alphabet
  # (single hyphens, never leading/trailing), so no two deployment names
  # collide after either mapping.
  # ---------------------------------------------------------------------------
  dep     = var.deployment_name
  pg      = replace(var.deployment_name, "-", "_")
  compact = replace(var.deployment_name, "-", "")

  # The explicit server max_connections, when postgres_parameters sets a numeric one;
  # null otherwise (the stack knows no SKU default, by decision). Guards postgres_required_connections.
  postgres_max_connections = try(tonumber(var.postgres_parameters["max_connections"]), null)

  cluster_name = var.cluster_name != "" ? var.cluster_name : "${local.dep}-aks"
  cluster_resource_group_name = (var.cluster_resource_group_name != "" ? var.cluster_resource_group_name
    : var.resource_group_name != "" ? var.resource_group_name
  : (var.network != null ? var.network.resource_group_name : "${local.dep}-rg"))
  # The GLOBALLY-unique names: derived unless overridden (variables.tf).
  postgres_name         = var.postgres_server_name != "" ? var.postgres_server_name : "${local.dep}-pg"
  blob_account_name     = var.storage_account_name != "" ? var.storage_account_name : "${local.compact}blob"
  redis_name            = var.redis_cache_name != "" ? var.redis_cache_name : "${local.dep}-redis"
  registry_name         = var.container_registry_name != "" ? var.container_registry_name : "${local.compact}acr"
  realm_name            = local.dep
  realm_display_name    = var.realm_display_name != "" ? var.realm_display_name : local.dep
  blob_container_prefix = var.blob_container_prefix != "" ? var.blob_container_prefix : local.dep

  tags = merge(
    {
      deployment  = local.dep
      environment = var.environment
      managed-by  = "terraform"
    },
    var.tags,
  )

  # The roster of workload namespaces is an INPUT (var.workload_namespaces):
  # which namespaces a deployment runs in is a fact the consumer derives from
  # what it deploys, never something the substrate knows. The same holds for the
  # databases: var.platform_databases carries the logical names, and the ONE
  # rewrite this stack applies is the Postgres-identifier prefix below.
  postgres_databases = toset([for d in var.platform_databases : "${local.pg}_${d}"])

  # The application role, and (var.postgres_provisioner_role = "enabled", the
  # default) a provisioner role that may CREATE databases at runtime (for a
  # consumer that provisions per-tenant databases). "disabled" creates only the
  # app role; postgres_provisioner_role is then null everywhere it is exposed.
  postgres_provisioner_enabled = var.postgres_provisioner_role == "enabled"
  postgres_app_role            = local.pg
  postgres_provisioner_role    = local.postgres_provisioner_enabled ? "${local.pg}_provisioner" : null

  # The org-database-pool's own provisioner (var.postgres_org_provisioner_role =
  # "enabled"; default "disabled"): `<deployment>_org_provisioner`, LOGIN
  # CREATEDB CREATEROLE, the role xema-deploy's secret-inputs.yaml#postgres.
  # orgProvisionerRole names. Its generated password is in postgres_role_passwords.
  # The connection limit is xema-deploy's ORG_PROVISIONER_CONNECTION_LIMIT
  # (scripts/lib/postgres-connection-cap.mjs).
  postgres_org_provisioner_enabled = var.postgres_org_provisioner_role == "enabled"
  postgres_org_provisioner_role    = local.postgres_org_provisioner_enabled ? "${local.pg}_org_provisioner" : null

  postgres_roles = compact([local.postgres_app_role, local.postgres_provisioner_role, local.postgres_org_provisioner_role])
  postgres_default_role_options = merge(
    local.postgres_provisioner_enabled ? { (local.postgres_provisioner_role) = { create_database = true } } : {},
    local.postgres_org_provisioner_enabled ? { (local.postgres_org_provisioner_role) = { create_database = true, create_role = true, connection_limit = 7 } } : {},
  )
  # var.postgres_role_options is merged over the defaults per role and per
  # attribute: a role or attribute it leaves unset (null) keeps its default.
  postgres_stated_role_options = var.postgres_role_options == null ? {} : var.postgres_role_options
  postgres_role_options = {
    for role in toset(concat(keys(local.postgres_default_role_options), keys(local.postgres_stated_role_options))) : role => merge(
      try(local.postgres_default_role_options[role], {}),
      { for attr, value in try(local.postgres_stated_role_options[role], {}) : attr => value if value != null },
    )
  }
  # The org provisioner reaches no platform database: the pool connects to the
  # maintenance database as it, creates the org databases it then owns.
  postgres_connect_grants = {
    for r in compact([local.postgres_app_role, local.postgres_provisioner_role]) : r => local.postgres_databases
  }
  # ONE ownership rule, for a created server and a consumed one alike: the app
  # role OWNS every database it is given, so a migration running as it can
  # CREATE in schema `public` (postgres-tenancy grants the owner that). The
  # provisioner reaches them with CONNECT.
  postgres_database_owners = { for db in local.postgres_databases : db => local.postgres_app_role }

  # The scoped plane's pool admin, on the full name of its shared biome database;
  # its password is the one the secrets phase minted (main.tf § pool_admin_password).
  postgres_scoped_pool_admin = var.postgres_scoped_pool_admin == null ? null : { database = "${local.pg}_${var.postgres_scoped_pool_admin.database}" }
  postgres_pool_admin_password = (var.postgres_scoped_pool_admin == null ? null
  : one(data.azurerm_key_vault_secret.postgres_pool_admin_password[*].value))

  blob_containers = [for c in var.blob_containers : "${local.blob_container_prefix}-${c}"]

  dns01 = var.tls_solver == "dns01-azure"

  standalone_cert_manager = var.install_cert_manager && !var.enable_gateway_tls

  # Irreversible / cost-bearing safety knobs follow the environment.
  postgres_backup_retention = var.environment == "prod" ? 35 : 7

  # ---------------------------------------------------------------------------
  # Cluster facts: from the created cluster, else the existing one read by name.
  # ---------------------------------------------------------------------------
  needs_kube          = var.enable_rwx_storage || var.enable_workload_namespaces || var.enable_gateway_tls || var.install_cert_manager || var.enable_deployer_identity || var.enable_secrets_backend
  needs_cluster_facts = local.needs_kube || var.enable_secrets_backend || var.enable_container_registry || (var.enable_dns && local.dns01)

  kube_host = var.enable_cluster ? one(module.cluster[*].endpoint) : try(one(data.azurerm_kubernetes_cluster.existing[*].kube_config[0].host), null)
  kube_client_cert_b64 = (var.enable_cluster
    ? one(module.cluster[*].client_certificate)
  : try(one(data.azurerm_kubernetes_cluster.existing[*].kube_config[0].client_certificate), null))
  kube_client_key_b64 = (var.enable_cluster
    ? one(module.cluster[*].client_key)
  : try(one(data.azurerm_kubernetes_cluster.existing[*].kube_config[0].client_key), null))
  kube_ca_b64 = (var.enable_cluster
    ? one(module.cluster[*].cluster_ca_certificate)
  : try(one(data.azurerm_kubernetes_cluster.existing[*].kube_config[0].cluster_ca_certificate), null))

  # The kubelet identity's OBJECT id (what a role assignment's principal_id
  # takes), from the created cluster, else the existing one; null when no
  # cluster facts were needed.
  kubelet_identity_object_id = (var.enable_cluster
    ? one(module.cluster[*].kubelet_identity_id)
  : try(one(data.azurerm_kubernetes_cluster.existing[*].kubelet_identity[0].object_id), null))

  # Never null: "" when no cluster facts are needed, so the modules that take it
  # can be given it unconditionally (coalesce(null, "") is an error, not "").
  oidc_issuer_url = (var.enable_cluster
    ? one(module.cluster[*].oidc_issuer_url)
  : (local.needs_cluster_facts ? data.azurerm_kubernetes_cluster.existing[0].oidc_issuer_url : ""))

  # The network is the foundation's, whether or not this stack creates the cluster.
  vpc_id              = var.network == null ? "" : var.network.vnet_id
  delegated_subnet_id = var.network == null ? "" : var.network.postgres_subnet_id

  # Local (certificate) accounts off: the kubernetes/helm providers can no
  # longer present the cluster's client certificate and authenticate through
  # kubelogin with the caller's Azure CLI identity instead (providers.tf).
  kube_entra_auth = var.cluster_entra_rbac != null ? var.cluster_entra_rbac.local_account_disabled : false

  private_backing_services = var.backing_services_network_access == "private"
  # Opt-in VNet service endpoints (never the default): the service keeps its
  # public endpoint switched on, and its network ACL admits only
  # service_endpoint_subnet_ids. The cache has no service endpoint, so in that
  # mode it stays private (its endpoint below), never public.
  storage_service_endpoint   = var.backing_services_network_access == "service_endpoint"
  cache_private              = var.backing_services_network_access != "public"
  key_vault_service_endpoint = var.key_vault_network_access == "service_endpoint"
  # null without subnets: the input guard then fails the plan, and no service
  # is switched to public access without its ACL in the meantime.
  service_endpoint_network_rules = length(var.service_endpoint_subnet_ids) == 0 ? null : {
    virtual_network_subnet_ids = var.service_endpoint_subnet_ids
  }
  key_vault_public_access = local.key_vault_service_endpoint && local.service_endpoint_network_rules != null
  storage_public_access = (var.backing_services_network_access == "public"
  || (local.storage_service_endpoint && local.service_endpoint_network_rules != null))
  # Which private endpoints this stack needs: one per CREATED backing service.
  # WANTED is what the input guard checks; BUILT is the same list only once a
  # network exists, so a root that omits `network` gets the guard's message
  # instead of a null-attribute error.
  private_endpoint_services_wanted = compact(concat([
    local.private_backing_services && var.enable_object_storage ? "blob" : "",
    local.cache_private && var.enable_cache ? "redis" : "",
    # The key vaults follow key_vault_network_access, not
    # backing_services_network_access.
    !local.key_vault_service_endpoint && var.enable_secrets_backend ? "vault" : "",
    # The registry has no public endpoint at all, so its endpoint does not
    # follow backing_services_network_access.
    var.enable_container_registry ? "acr" : "",
    var.enable_managed_postgres && var.postgres_network_access == "private_endpoint" ? "postgres" : "",
  ]))
  private_endpoint_services = var.network == null ? [] : local.private_endpoint_services_wanted

  # ---------------------------------------------------------------------------
  # Postgres facts for the postgresql provider and extension claims.
  #
  # The postgresql provider is configured from values the STACK decides — never
  # from module.postgres outputs. The roles and grants live inside that module
  # (the contract puts them there), so a provider fed by its outputs would
  # depend on the module that depends on the provider: a cycle. Host is
  # therefore DERIVED the way Azure derives it — "<server>.<private zone>" for
  # a VNet-injected server, "<server>.postgres.database.azure.com" for a public
  # one — and the admin credentials are minted here and passed IN.
  # ---------------------------------------------------------------------------
  postgres_private_dns_zone_name = "${local.postgres_name}.private.postgres.database.azure.com"
  # A private-endpoint server keeps its public NAME: Azure answers it with a
  # CNAME into privatelink.postgres.database.azure.com, which resolves to the
  # endpoint's private address wherever that zone is resolvable.
  postgres_created_host = (var.postgres_network_access == "private"
    ? local.postgres_private_dns_zone_name
  : "${local.postgres_name}.postgres.database.azure.com")

  pg_host        = var.enable_managed_postgres ? local.postgres_created_host : var.existing_postgres_host
  pg_admin_login = var.enable_managed_postgres ? "pgadmin" : var.existing_postgres_admin_login
  pg_admin_password = (var.enable_managed_postgres
    ? (var.postgres_administrator_password != "" ? var.postgres_administrator_password : one(random_password.postgres_admin[*].result))
  : one(data.azurerm_key_vault_secret.existing_postgres_admin[*].value))

  # Consume mode runs SQL against the existing server only when it has
  # something to ensure there: this deployment's platform_databases tenancy, or
  # an extension managed_databases claim (extensions.tf). Only then is the
  # admin password read — absent both, nothing is read and nothing connects.
  pg_consume_runs_sql = !var.enable_managed_postgres && (length(local.postgres_databases) > 0 || length(local.ext_databases) > 0)

  # The created server's admin password is written into this stack's own vault
  # (module.secrets_backend) under postgres_admin_password_secret_name, which is
  # where a consume-mode instance on the same server reads it from.
  # The NAME is derived apart from the value: it drives a for_each, and a set
  # read off a map whose value is a credential must never pick up its marks.
  pg_admin_password_secret_names = (var.enable_managed_postgres && var.enable_secrets_backend
  ? [var.postgres_admin_password_secret_name] : [])
  pg_admin_password_secret = { for name in local.pg_admin_password_secret_names : name => local.pg_admin_password }
  ext_db_server_id         = var.enable_managed_postgres ? one(module.postgres[*].cluster_id) : var.existing_postgres_server_id

  # ---------------------------------------------------------------------------
  # Extension claim flattening, keyed by "<extension>/<claim>" so adding/removing
  # an extension only adds/removes its own resources.
  # ---------------------------------------------------------------------------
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

  ext_dns_records = {
    for k, v in local.ext_dns : k => {
      name  = v.name
      type  = v.type
      value = v.value
      ttl   = v.ttl
    }
  }
}

locals {
  # Azure Files NFS adds a Microsoft.Storage service endpoint to the subnets it is given; with no
  # subnet named it tries every subnet of the vnet (AzureBastionSubnet refuses). Name the node
  # subnet, from the id of the subnet the cluster uses:
  # /subscriptions/<s>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<vnet>/subnets/<subnet>.
  # The caller's rwx_storage_class_parameters win, so an override stays possible. StorageClass
  # parameters are immutable: a change replaces the class (same name; bound claims are unaffected).
  rwx_node_subnet_parts = var.network == null ? [] : split("/", var.network.aks_subnet_id)
  rwx_node_subnet_parameters = length(local.rwx_node_subnet_parts) == 11 ? {
    vnetResourceGroup = local.rwx_node_subnet_parts[4]
    vnetName          = local.rwx_node_subnet_parts[8]
    subnetName        = local.rwx_node_subnet_parts[10]
  } : {}
  rwx_storage_class_parameters = merge(local.rwx_node_subnet_parameters, var.rwx_storage_class_parameters)
}
