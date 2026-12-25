# ---------------------------------------------------------------------------
# Deployment identity — everything else is DERIVED from these (see locals.tf)
# ---------------------------------------------------------------------------

variable "deployment_name" {
  description = <<-EOT
    The one name every resource, namespace, database and role derives from
    (e.g. "acme-dev"). 3-20 chars: lowercase letters, digits, single hyphens,
    starting with a letter and ending alphanumeric. The bound is what keeps
    every derived Azure name inside its limit (storage account "<compact>blob"
    <= 24, Key Vault "<name>-kv" <= 24). The four globally-unique derived
    names each take an optional override (operator_vault_name, storage_account_name,
    postgres_server_name, redis_cache_name). The ONE deterministic rewrite applied
    downstream is documented in locals.tf: Postgres identifiers replace "-"
    with "_" because an unquoted identifier cannot hold a hyphen.
  EOT
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,18}[a-z0-9]$", var.deployment_name)) && !can(regex("--", var.deployment_name))
    error_message = "deployment_name must be 3-20 chars of lowercase letters, digits and single hyphens, starting with a letter and ending alphanumeric."
  }
}

variable "environment" {
  description = "Deployment environment: one of \"dev\", \"prod\". Decides the backup retention (35 days prod, 7 dev); Key Vault purge protection is always on and lands on every resource as a tag."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be one of dev, prod."
  }
}

variable "region" {
  description = "Azure location shared by every created resource (e.g. \"westeurope\")."
  type        = string
}

variable "apex_domain" {
  description = "Public DNS zone apex the deployment's hostnames live under (e.g. \"example.com\"). Required when enable_dns; also the hosted zone for a dns01-azure solver."
  type        = string
  default     = ""

  validation {
    condition     = var.apex_domain == "" || can(regex("^([a-z0-9-]+\\.)+[a-z]{2,}$", var.apex_domain))
    error_message = "apex_domain must be a bare domain name (e.g. example.com) or empty."
  }
}

variable "tags" {
  description = "Extra tags applied to every created cloud resource, merged over the derived { deployment, environment, managed-by } set."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# Overrides for the GLOBALLY-UNIQUE derived names.
#
# Four Azure names are unique across every tenant, not just this one, because
# each is a public DNS label: the Key Vault (<name>.vault.azure.net), the
# storage account (<name>.blob.core.windows.net), the Flexible Server
# (<name>.postgres.database.azure.com) and the cache
# (<name>.redis.cache.windows.net). A name derived from deployment_name can
# therefore collide with a vault or account SOMEBODY ELSE owns — and Azure
# refuses the create, after the plan looked fine. Each has an optional override
# that defaults to the derived name; the rule validated here is the SAME rule
# the provider module validates, so a bad override is refused at the stack
# boundary rather than one module deeper. Resource-group-scoped names (the AKS
# cluster) need no override for this reason and already have one for another.
# ---------------------------------------------------------------------------

variable "operator_vault_name" {
  description = "Operator vault name. Empty derives \"<deployment_name>-kv\". Globally unique across Azure (3-24 letters, digits and single hyphens, starting with a letter, ending alphanumeric); required explicitly when the derived name would exceed 24 characters. Validated by providers/azure/vault-names, which also refuses a boundary vault with the same name. The vault's dedicated resource group is \"<name>-rg\"."
  type        = string
  default     = ""
}

variable "storage_account_name" {
  description = "Storage account name the platform's blob adapter targets. Empty derives \"<deployment_name without hyphens>blob\". Globally unique across Azure (3-24 lowercase letters or digits)."
  type        = string
  default     = ""

  validation {
    condition     = var.storage_account_name == "" || can(regex("^[a-z0-9]{3,24}$", var.storage_account_name))
    error_message = "storage_account_name must be empty (derive it) or 3-24 lowercase letters or digits (an Azure storage account name)."
  }
}

variable "postgres_server_name" {
  description = "PostgreSQL Flexible Server name (created server only). Empty derives \"<deployment_name>-pg\". Globally unique across Azure as <name>.postgres.database.azure.com (3-63 lowercase letters, digits and hyphens, starting with a letter, ending alphanumeric). The private DNS zone and the derived host follow it."
  type        = string
  default     = ""

  validation {
    condition     = var.postgres_server_name == "" || can(regex("^[a-z][a-z0-9-]{1,61}[a-z0-9]$", var.postgres_server_name))
    error_message = "postgres_server_name must be empty (derive it) or 3-63 chars of lowercase letters, digits and hyphens, starting with a letter and ending alphanumeric."
  }
}

variable "redis_cache_name" {
  description = "Azure Cache for Redis name (enable_cache only). Empty derives \"<deployment_name>-redis\". Globally unique across Azure as <name>.redis.cache.windows.net (1-63 letters, digits and hyphens, starting and ending alphanumeric)."
  type        = string
  default     = ""

  validation {
    condition     = var.redis_cache_name == "" || can(regex("^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$", var.redis_cache_name))
    error_message = "redis_cache_name must be empty (derive it) or 1-63 letters, digits or hyphens, starting and ending alphanumeric."
  }
}

# ---------------------------------------------------------------------------
# Enable / disable toggles
# ---------------------------------------------------------------------------
# Each area of the substrate can be independently enabled or disabled. This lets
# one deployment manage ONLY its in-cluster and identity resources (namespaces,
# RWX storage, identity realm, extension claims) while a SEPARATE "cloud
# substrate" Terraform owns the shared cloud infra. When a cloud module is disabled, the
# stack CONSUMES the existing resource instead of creating it.

variable "enable_cluster" {
  description = "Create the AKS cluster (in var.network). Set false to consume an existing cluster, read by var.cluster_name / var.cluster_resource_group_name."
  type        = bool
  default     = true
}

variable "enable_managed_postgres" {
  description = "Create the PostgreSQL Flexible Server. Set false to consume an existing one (extension databases target var.existing_postgres_server_id)."
  type        = bool
  default     = true
}

variable "enable_dns" {
  description = "Manage the apex_domain DNS zone + records in Azure DNS. Set false when DNS is managed elsewhere."
  type        = bool
  default     = true
}

variable "enable_object_storage" {
  description = "Create the blob storage account the platform's blob-storage adapter targets."
  type        = bool
  default     = true
}

variable "enable_secrets_backend" {
  description = "Create the operator vault, a vault per secret_store_boundaries boundary, and the External Secrets Operator with one identity and namespaced SecretStores per boundary (cluster-addons/external-secrets) — independent of enable_gateway_tls."
  type        = bool
  default     = true
}

variable "enable_cache" {
  description = "Create a managed Azure Cache for Redis. Off by default: the platform runs valkey in-cluster via Helm."
  type        = bool
  default     = false
}

variable "enable_container_registry" {
  description = "Create an Azure Container Registry (Premium, admin user off, public endpoint off) behind a private endpoint in var.network, with AcrPull granted to the cluster's kubelet identity. Off by default: images come from a registry the deployment already has. Needs the foundation's private_link_services to include \"acr\". The CI identity that pushes images is NOT created: the consumer grants AcrPush to its own CI principal on the container_registry_id output."
  type        = bool
  default     = false
}

variable "container_registry_name" {
  description = "Container registry name (enable_container_registry only). Empty derives \"<deployment_name without hyphens>acr\". Globally unique across Azure as <name>.azurecr.io (5-50 lowercase letters and digits)."
  type        = string
  default     = ""

  validation {
    condition     = var.container_registry_name == "" || can(regex("^[a-z0-9]{5,50}$", var.container_registry_name))
    error_message = "container_registry_name must be empty (derive it) or 5-50 lowercase letters and digits."
  }
}

variable "enable_rwx_storage" {
  description = "Create the ReadWriteMany StorageClass (Azure Files CSI, NFS) on the (created or existing) cluster."
  type        = bool
  default     = true
}

variable "enable_workload_namespaces" {
  description = "Ensure the derived workload namespaces exist on the (created or existing) cluster."
  type        = bool
  default     = true
}

variable "enable_gateway_tls" {
  description = "Install the Gateway API edge (NGINX Gateway Fabric + Gateway, or a customer-managed Gateway) and cert-manager + ClusterIssuer on the (created or existing) cluster."
  type        = bool
  default     = true
}

variable "enable_identity_realm" {
  description = "Manage the Keycloak realm (realm + clients + roles + mappers). Requires a reachable Keycloak (var.keycloak_url) — i.e. after the Helm bring-up."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# Provider credentials
# ---------------------------------------------------------------------------

variable "azure_subscription_id" {
  description = "Azure subscription to deploy into. Empty defers to the ARM_SUBSCRIPTION_ID environment variable. Authentication itself always comes from the azurerm provider chain (az login / ARM_* / managed identity / OIDC)."
  type        = string
  default     = ""
}

variable "keycloak_url" {
  description = "Base URL of the Keycloak server (e.g. \"https://id.example.com\"). Required only when enable_identity_realm = true; echoed in the substrate output."
  type        = string
  default     = ""
}

variable "keycloak_client_id" {
  description = "Keycloak admin client id for the client-credentials grant. Required only when enable_identity_realm = true."
  type        = string
  default     = ""
}

variable "keycloak_client_secret" {
  description = "Keycloak admin client secret for the client-credentials grant. Required only when enable_identity_realm = true."
  type        = string
  default     = ""
  sensitive   = true
}

variable "keycloak_admin_realm" {
  description = "Realm the admin client authenticates against (typically \"master\"). The managed realm itself is derived from deployment_name."
  type        = string
  default     = "master"
}

# ---------------------------------------------------------------------------
# Sizing
# ---------------------------------------------------------------------------

variable "azure_sizing" {
  description = <<-EOT
    Azure SKU choices, all optional with small defaults:
      - aks_sku_tier          : "Free" | "Standard" | "Premium"
      - postgres_sku_name     : Flexible Server SKU (e.g. "B_Standard_B2s", "GP_Standard_D2ds_v5")
      - postgres_storage_mb   : provisioned storage in MB
      - postgres_ha           : zone-redundant HA (node_count 2)
      - blob_replication      : "LRS" | "ZRS" | "GRS" | "GZRS"
      - redis_sku             : "Basic" | "Standard" | "Premium" (enable_cache)
      - redis_capacity        : size step within the Redis SKU
  EOT
  type = object({
    aks_sku_tier        = optional(string, "Free")
    postgres_sku_name   = optional(string, "B_Standard_B2s")
    postgres_storage_mb = optional(number, 32768)
    postgres_ha         = optional(bool, false)
    blob_replication    = optional(string, "LRS")
    redis_sku           = optional(string, "Basic")
    redis_capacity      = optional(number, 1)
  })
  default = {}

  validation {
    condition     = contains(["Free", "Standard", "Premium"], var.azure_sizing.aks_sku_tier)
    error_message = "azure_sizing.aks_sku_tier must be one of Free, Standard, Premium."
  }

  validation {
    condition     = contains(["LRS", "ZRS", "GRS", "GZRS"], var.azure_sizing.blob_replication)
    error_message = "azure_sizing.blob_replication must be one of LRS, ZRS, GRS, GZRS."
  }

  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.azure_sizing.redis_sku)
    error_message = "azure_sizing.redis_sku must be one of Basic, Standard, Premium."
  }
}

# ---------------------------------------------------------------------------
# Cluster (modules/providers/azure/cluster) — created when enable_cluster,
# otherwise read by name for the kubernetes/helm providers.
# ---------------------------------------------------------------------------

variable "cluster_name" {
  description = "AKS cluster name. Empty derives \"<deployment_name>-aks\". Used to CREATE the cluster (enable_cluster) or to READ an existing one (consume mode)."
  type        = string
  default     = ""
}

variable "resource_group_name" {
  description = "An EXISTING resource group every Azure resource this stack creates is placed in — the cluster, PostgreSQL, storage, key vault, cache and DNS zone alike. Empty (default) keeps each area in its own resource group (\"<name>-rg\", created by its module) and the cluster in the network's. A landing zone that grants a deployment exactly one resource group sets it."
  type        = string
  default     = ""
}

variable "cluster_resource_group_name" {
  description = "Resource group of the cluster. Empty uses var.resource_group_name, else var.network's resource group (the foundation's), else \"<deployment_name>-rg\"; it must already exist."
  type        = string
  default     = ""
}

variable "kubernetes_version" {
  description = "AKS control-plane version: a minor alias (e.g. \"1.31\") or a full version. Changing it upgrades the cluster; patches follow cluster_automatic_upgrade_channel."
  type        = string
  default     = "1.31"
}

variable "cluster_automatic_upgrade_channel" {
  description = "AKS automatic upgrade channel: one of \"patch\", \"rapid\", \"stable\", \"node-image\", or null (default) to leave it to Azure (no automatic upgrade)."
  type        = string
  default     = null
}

variable "cluster_node_os_upgrade_channel" {
  description = "AKS node OS upgrade channel: one of \"NodeImage\", \"SecurityPatch\", \"Unmanaged\", \"None\", or null (default) for Azure's own default (NodeImage). SecurityPatch needs node egress to the OS package mirrors."
  type        = string
  default     = null
}

variable "cluster_maintenance_window_auto_upgrade" {
  description = <<-EOT
    Maintenance window of the cluster (control-plane) automatic upgrades.
    null (default) sets no window and Azure may run it at any time. Fields follow azurerm: frequency
    (Daily, Weekly, AbsoluteMonthly, RelativeMonthly), interval, duration (hours, 4-24), day_of_week
    (Weekly, RelativeMonthly), day_of_month (AbsoluteMonthly), week_index (RelativeMonthly: First,
    Second, Third, Fourth, Last), start_time (HH:mm), utc_offset (+HH:mm), start_date (RFC 3339) and
    not_allowed (blackout periods, RFC 3339 start/end).
  EOT
  type = object({
    frequency    = string
    interval     = number
    duration     = number
    day_of_week  = optional(string)
    day_of_month = optional(number)
    week_index   = optional(string)
    start_time   = optional(string)
    utc_offset   = optional(string)
    start_date   = optional(string)
    not_allowed = optional(list(object({
      start = string
      end   = string
    })), [])
  })
  default = null
}

variable "cluster_maintenance_window_node_os" {
  description = <<-EOT
    Maintenance window of the node OS upgrades.
    null (default) sets no window and Azure may run it at any time. Fields follow azurerm: frequency
    (Daily, Weekly, AbsoluteMonthly, RelativeMonthly), interval, duration (hours, 4-24), day_of_week
    (Weekly, RelativeMonthly), day_of_month (AbsoluteMonthly), week_index (RelativeMonthly: First,
    Second, Third, Fourth, Last), start_time (HH:mm), utc_offset (+HH:mm), start_date (RFC 3339) and
    not_allowed (blackout periods, RFC 3339 start/end).
  EOT
  type = object({
    frequency    = string
    interval     = number
    duration     = number
    day_of_week  = optional(string)
    day_of_month = optional(number)
    week_index   = optional(string)
    start_time   = optional(string)
    utc_offset   = optional(string)
    start_date   = optional(string)
    not_allowed = optional(list(object({
      start = string
      end   = string
    })), [])
  })
  default = null
}

variable "node_pools" {
  description = <<-EOT
    Node pools keyed by a stable pool id — the key is also the AKS agent pool
    name (^[a-z][a-z0-9]{0,11}$). Used only when enable_cluster. Each:
      - size       : Azure VM size (e.g. "Standard_D4s_v5")
      - node_count : fixed node count when autoscaling is off
      - min_nodes  : enable autoscaling when set (with max_nodes)
      - max_nodes  : autoscaling upper bound
      - labels     : kubernetes node labels
      - zones      : availability zones to pin the pool to (each "1", "2" or "3"); unset leaves it to Azure
      - os_disk_size_gb : OS disk size in GB; unset keeps the VM size's default.
                     REQUIRED when os_disk_type is "Ephemeral" (the disk must fit the VM cache).
      - os_disk_type : "Managed" or "Ephemeral"; unset keeps the provider default (Managed).
      - taints     : node taints { key, value, effect } (not on the default pool)
  EOT
  type = map(object({
    size            = string
    node_count      = number
    min_nodes       = optional(number)
    max_nodes       = optional(number)
    labels          = optional(map(string), {})
    zones           = optional(list(string))
    os_disk_size_gb = optional(number)
    os_disk_type    = optional(string)
    taints = optional(list(object({
      key    = string
      value  = string
      effect = string
    })), [])
  }))
  default = {
    generic = {
      size       = "Standard_D4s_v5"
      node_count = 3
    }
  }
}

variable "default_pool_id" {
  description = "Which key in node_pools is the AKS default (system) pool (used only when enable_cluster)."
  type        = string
  default     = "generic"
}

variable "cluster_auto_scaler_profile" {
  description = "AKS cluster-autoscaler profile for autoscaled node pools (min_nodes/max_nodes): { expander, scale_down_unneeded, scale_down_delay_after_add, scale_down_utilization_threshold, balance_similar_node_groups }, each optional. null (default) keeps Azure's defaults and changes no plan. expander: least-waste, most-pods, priority or random; durations like \"10m\". Validated in the cluster module."
  type = object({
    expander                         = optional(string)
    scale_down_unneeded              = optional(string)
    scale_down_delay_after_add       = optional(string)
    scale_down_utilization_threshold = optional(string)
    balance_similar_node_groups      = optional(bool)
  })
  default = null
}

variable "cluster_authorized_ip_ranges" {
  description = "CIDRs allowed to reach the Kubernetes API server (created cluster only). Empty leaves it open to every address, with a warning; a range shorter than /8 is refused."
  type        = list(string)
  default     = []
}

variable "cluster_network_policy_engine" {
  description = "The NetworkPolicy engine enforcing every Kubernetes NetworkPolicy on the AKS cluster: \"cilium\" (default) or \"calico\". There is no \"none\". The closed list is validated once, by modules/providers/azure/network-policy-engine, so an invalid value is refused at plan. Changing it on an EXISTING cluster changes its network dataplane and forces cluster recreation."
  type        = string
  default     = "cilium"
  nullable    = false
}

variable "cluster_outbound_type" {
  description = "AKS egress for the created cluster: \"loadBalancer\" (default — AKS's own public egress), \"userDefinedRouting\" (the node subnet's existing route decides, e.g. 0.0.0.0/0 to the network owner's firewall; needs network.route_table_id), \"managedNATGateway\" or \"userAssignedNATGateway\"."
  type        = string
  default     = "loadBalancer"
}

variable "cluster_custom_ca_trust_certificates" {
  description = "PEM CA certificates the created cluster's nodes trust (one per entry, at most 10). Empty (default) adds none. Passed to modules/providers/azure/cluster's custom_ca_trust_certificates, which validates them."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "cluster_private" {
  description = <<-EOT
    Kubernetes API reachability for the created cluster. null (default) keeps a
    public API endpoint (narrowed by cluster_authorized_ip_ranges). Set, the API
    is only on a private address inside the network:
      - public_fqdn : also publish that private address under a public DNS name,
                      for resolvers that cannot see Azure private DNS zones (a
                      network on custom DNS). The endpoint stays private.
      - private_dns_zone : the API's private DNS zone: unset keeps the AKS
                      default ("System"); "None" makes the nodes use the API's
                      public name (needs public_fqdn = true) and is the fix for a
                      network on custom DNS whose resolvers answer NXDOMAIN for
                      the privatelink zone (node bootstrap fails with
                      VMExtensionError_K8SAPIServerDNSLookupFail); or the
                      resource id of your own private DNS zone. Validated by
                      modules/providers/azure/private-dns-zone. Changing it on
                      an EXISTING cluster REPLACES the cluster.
    A private API is reached from inside the network — the management runner.
  EOT
  type = object({
    public_fqdn      = optional(bool, false)
    private_dns_zone = optional(string)
  })
  default = null
}

variable "cluster_dns_forward_zones" {
  description = "DNS zones the cluster's CoreDNS forwards to Azure DNS (168.63.129.16), through a coredns-custom ConfigMap in kube-system, so pods resolve private endpoints when the network uses custom DNS (e.g. privatelink.vaultcore.azure.net, privatelink.postgres.database.azure.com, privatelink.blob.core.windows.net). Each zone must be linked to the cluster's network. Empty (default) creates nothing. Validated by modules/cluster-addons/coredns-custom."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "cluster_entra_rbac" {
  description = <<-EOT
    Microsoft Entra ID authentication with Azure RBAC for the created cluster.
    null (default) keeps AKS certificate (local) accounts. With
    local_account_disabled = true the kubernetes/helm providers of this stack
    authenticate through kubelogin with the Azure CLI identity of whoever runs it
    (`az login`, or azure/login in CI) — which then needs an AKS RBAC role.
      - tenant_id              : "" uses the subscription's tenant
      - admin_group_object_ids : Entra groups granted cluster-admin
      - local_account_disabled : default true
  EOT
  type = object({
    tenant_id              = optional(string, "")
    admin_group_object_ids = optional(list(string), [])
    local_account_disabled = optional(bool, true)
  })
  default = null
}

variable "cluster_address_ranges" {
  description = "Kubernetes-internal address ranges of the created cluster (Azure CNI overlay). They must overlap neither the VNet nor ANY network it is peered or routed to — on an enterprise landing zone, ask for ranges unused in the corporate address plan. null keeps the cluster module's defaults."
  type = object({
    service_cidr   = string
    dns_service_ip = string
    pod_cidr       = string
  })
  default = null
}

variable "cluster_enable_log_analytics" {
  description = "Wire the created cluster's monitoring add-on to a Log Analytics workspace."
  type        = bool
  default     = false
}

variable "network" {
  description = <<-EOT
    The network this deployment lives in, CONSUMED from the foundation stack
    (stacks/azure/xema-foundation) — never created here, because it must exist
    before this stack runs: the management runner inside it is where this
    stack's data-plane resources (PostgreSQL roles, Key Vault secrets) are
    applied from. Pass the foundation's `network` output through unchanged.
    Required whenever this stack creates the cluster, a private PostgreSQL
    server, or any private backing service; null otherwise.
  EOT
  type = object({
    resource_group_name        = string
    vnet_id                    = string
    aks_subnet_id              = string
    postgres_subnet_id         = string
    private_endpoint_subnet_id = string
    private_dns_zone_ids       = map(string)
    # The route table on aks_subnet_id — needed with cluster_outbound_type =
    # "userDefinedRouting". Consumed, never managed.
    route_table_id = optional(string, "")
  })
  default = null
}

variable "backing_services_network_access" {
  description = <<-EOT
    How the created cache and storage account are reached (the key vaults
    follow key_vault_network_access instead). One of:
      - "private" (default): public endpoint OFF, one private endpoint each in
        var.network.
      - "public": public endpoint, TLS + key.
      - "service_endpoint": the storage account gets NO private endpoint; its
        network rules deny by default and admit only service_endpoint_subnet_ids
        (VNet service endpoints, no bypass). public_network_access_enabled must
        be (and is set) true for that: the ACL, not the switch, closes the
        account. The cache has no VNet service endpoint, so it keeps its
        private endpoint in this mode.
    The default is private; "public" and "service_endpoint" are opt-in only.
  EOT
  type        = string
  default     = "private"

  validation {
    condition     = contains(["private", "public", "service_endpoint"], var.backing_services_network_access)
    error_message = "backing_services_network_access must be one of private, public, service_endpoint."
  }
}

variable "key_vault_network_access" {
  description = <<-EOT
    How the operator vault and every secret_store_boundaries vault are reached.
    One of:
      - "private" (default): public network access OFF, one private endpoint
        per vault in var.network (privatelink.vaultcore.azure.net).
      - "service_endpoint": NO private endpoint; each vault's network ACL is
        default_action Deny, bypass None, admitting only
        service_endpoint_subnet_ids. public_network_access_enabled must be (and
        is set) true for that: Key Vault evaluates service-endpoint rules on its
        public endpoint, and the ACL, not the switch, closes it.
    There is no "public" value: a vault is never left open.
  EOT
  type        = string
  default     = "private"

  validation {
    condition     = contains(["private", "service_endpoint"], var.key_vault_network_access)
    error_message = "key_vault_network_access must be one of private, service_endpoint."
  }
}

variable "service_endpoint_subnet_ids" {
  description = <<-EOT
    The subnets admitted by the network ACL of every service in
    "service_endpoint" mode (key_vault_network_access,
    backing_services_network_access) — typically the cluster subnet and the
    management (runner) subnet, as full subnet resource ids. Required
    (non-empty) when either mode is "service_endpoint"; ignored otherwise.
    This stack does NOT manage these subnets: the caller must enable the
    matching service endpoints on each of them before applying —
    Microsoft.KeyVault for the vaults, Microsoft.Storage for the storage
    account — or Azure rejects the ACL.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.service_endpoint_subnet_ids : can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft.Network/virtualNetworks/[^/]+/subnets/[^/]+$", id))])
    error_message = "Each service_endpoint_subnet_ids entry must be a subnet resource id: /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<vnet>/subnets/<subnet>."
  }
}

# ---------------------------------------------------------------------------
# Managed Postgres (modules/providers/azure/managed-postgres) — created only
# when enable_managed_postgres. Databases and roles are DERIVED (locals.tf),
# and ensured on an EXISTING server too (module.postgres_tenancy) when consumed.
# ---------------------------------------------------------------------------

variable "postgres_engine_version" {
  description = "Major Postgres version (created server only)."
  type        = string
  default     = "16"
}

variable "postgres_network_access" {
  description = "How the created server is reached: \"private\" (VNet-injected through network.postgres_subnet_id, which must be delegated to PostgreSQL), \"private_endpoint\" (no public access; a private endpoint in network.private_endpoint_subnet_id — no subnet delegation needed) or \"public\" (public endpoint restricted to postgres_public_firewall_rules)."
  type        = string
  default     = "private"

  validation {
    condition     = contains(["private", "private_endpoint", "public"], var.postgres_network_access)
    error_message = "postgres_network_access must be one of private, private_endpoint, public."
  }
}

variable "postgres_extensions" {
  description = "PostgreSQL extensions to allow-list on the CREATED server (its azure.extensions parameter), lowercase identifiers such as \"pg_trgm\". Empty (default) leaves Azure's default allow-list untouched. Not the `extensions` input, which is the platform's extension claims; ignored when enable_managed_postgres = false (a consumed server's parameters are its owner's)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.postgres_extensions : can(regex("^[a-z][a-z0-9_-]*$", e))])
    error_message = "postgres_extensions entries must be lowercase identifiers matching ^[a-z][a-z0-9_-]*$."
  }
}

variable "postgres_parameters" {
  description = "PostgreSQL server parameters to set on the CREATED server, name to value (e.g. { max_connections = \"429\" }). Empty (default) sets none. A static parameter restarts the server when it changes. azure.extensions is refused: postgres_extensions owns it."
  type        = map(string)
  default     = {}
}

variable "postgres_required_connections" {
  description = "The connections the deployment needs the CREATED Postgres server to allow (database-capacity's count, reserve and roll surge included), from xema-deploy's `postgres-tfvars` command. Null (default) checks nothing. When set and postgres_parameters sets max_connections, a plan whose max_connections is below it is refused. The stack knows no SKU's default max_connections, so with no explicit max_connections nothing is checked."
  type        = number
  default     = null

  validation {
    condition     = var.postgres_required_connections == null || (floor(coalesce(var.postgres_required_connections, 0)) == coalesce(var.postgres_required_connections, 0) && coalesce(var.postgres_required_connections, 0) > 0)
    error_message = "postgres_required_connections must be null or a positive whole number."
  }
}

variable "postgres_zone" {
  description = "Availability zone for the managed PostgreSQL server; null keeps the regional placement. Set it before the first apply: changing it later replaces the server."
  type        = string
  default     = null

  validation {
    condition     = var.postgres_zone == null || contains(["1", "2", "3"], coalesce(var.postgres_zone, "x"))
    error_message = "postgres_zone must be null, \"1\", \"2\" or \"3\"."
  }
}

variable "postgres_public_firewall_rules" {
  description = "Firewall rules for a PUBLIC server, keyed by a stable id: { start_ip_address, end_ip_address }. Ignored when private. A rule may cover no more than a /8 (16777216 addresses), and 0.0.0.0-0.0.0.0, which Azure reads as \"every Azure service of every customer\", is refused."
  type = map(object({
    start_ip_address = string
    end_ip_address   = string
  }))
  default = {}

  validation {
    condition = alltrue([for r in values(var.postgres_public_firewall_rules) : try(
      can(cidrnetmask("${r.start_ip_address}/32")) && can(cidrnetmask("${r.end_ip_address}/32")) &&
      sum([for i, octet in split(".", r.end_ip_address) : tonumber(octet) * pow(256, 3 - i)]) -
      sum([for i, octet in split(".", r.start_ip_address) : tonumber(octet) * pow(256, 3 - i)]) < pow(2, 24),
    false)])
    error_message = "postgres_public_firewall_rules entries must be IPv4 ranges no wider than /8: a few wider ones together open the database to the whole internet."
  }

  validation {
    condition     = alltrue([for r in values(var.postgres_public_firewall_rules) : !(r.start_ip_address == "0.0.0.0" && r.end_ip_address == "0.0.0.0")])
    error_message = "postgres_public_firewall_rules must not contain 0.0.0.0-0.0.0.0: Azure reads it as \"allow Azure services\", which admits every Azure customer."
  }
}

variable "postgres_administrator_password" {
  description = "Server administrator password. Empty generates one (kept in state, exposed as a sensitive output)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "platform_databases" {
  description = <<-EOT
    The logical databases to ensure on the CREATED server, by UNPREFIXED name
    (e.g. "identity", "billing", "temporal"). REQUIRED, no default: which
    databases exist is a fact about what the consumer deploys, derived from its
    own distribution — the substrate does not know it. Every name gets the ONE
    Postgres rewrite this stack applies (locals.tf): it is prefixed with the
    deployment name in identifier form, "<deployment_name with - as _>_<name>".
    Each name: lowercase letters, digits and underscores, starting with a
    letter. With enable_managed_postgres = false the SAME names (and the
    derived roles) are ensured on the EXISTING server through
    modules/postgres-tenancy — one stack instance per environment, each owning
    only its own prefixed set; pass [] there when the tenancy is managed
    elsewhere.
  EOT
  type        = set(string)

  validation {
    condition     = alltrue([for d in var.platform_databases : can(regex("^[a-z][a-z0-9_]{0,42}$", d))])
    error_message = "Each platform_databases entry must be 1-43 chars of lowercase letters, digits and underscores, starting with a letter (unprefixed; the stack prefixes the deployment name)."
  }
}

variable "postgres_ownership_marker" {
  description = <<-EOT
    The ownership marker of the Xema installation this stack's Postgres roles
    belong to, `xema-deploy:managed deployment=<installation>`, written as the
    comment of every role the stack creates (modules/postgres-tenancy) so that
    `xema installation import` recognises them as the installation's own.
    Emitted by the deployment engine in the roster it hands this stack
    (`generate-postgres-database-bootstrap.mjs --terraform-roster`); never
    typed, never built here. Required only when this stack creates a role
    (enable_managed_postgres, or a non-empty platform_databases): the plan
    then fails by name without it (main.tf § terraform_data.postgres_ownership_marker).
    Null otherwise — a stack whose deployment emits no roster creates no role.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.postgres_ownership_marker == null || can(regex("^xema-deploy:managed deployment=[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.postgres_ownership_marker))
    error_message = "postgres_ownership_marker must be `xema-deploy:managed deployment=<installation>` (a lowercase deployment id): the marker every Postgres role carries so `xema installation import` recognises it. Take it from the deployment engine's roster (generate-postgres-database-bootstrap.mjs --terraform-roster), never type it."
  }
}

variable "postgres_role_ownership" {
  description = "Whose Postgres roles this stack creates. \"installation\" (default, the v0.25.0 behaviour): they belong to one Xema installation and postgres_ownership_marker is required when a role is created. \"unowned\": they belong to no installation (a shared server's non-Xema tenant, e.g. a shared Temporal server's role); postgres_ownership_marker must be null, no role is stamped (psql still runs, to pin the provider's sessions in each database), and `role_ownership_markers` is empty. Unowned roles are never adopted by any installation: `xema installation import` always refuses them as foreign."
  type        = string
  default     = "installation"

  validation {
    condition     = contains(["installation", "unowned"], var.postgres_role_ownership)
    error_message = "postgres_role_ownership must be \"installation\" or \"unowned\"."
  }
}

variable "postgres_scoped_pool_admin" {
  description = <<-EOT
    The org-database-pool scoped Postgres plane (a deployment that sets
    seedFacts.orgDatabasePoolScopedPlane): creates `<deployment>_<database>_pool_admin`
    LOGIN CREATEROLE on the shared biome database and fences that database
    (modules/postgres-tenancy § scoped_pool_admin). Null (default): nothing.

    - `database`: the LOGICAL name, one of platform_databases (e.g. "biomes");
      the full name `<deployment>_<database>` must be the deployment's
      secret-inputs.yaml#postgres.sharedBiomeDatabase.
    - `password_key_vault_id`, `password_secret_name`: where the deployment's
      secrets phase wrote the pool admin password it minted — the deployment's
      own vault, and xema-deploy's vaultObjectName for
      `<ns>/postgres-pool-admin-credentials#password`. The secrets phase is the
      one writer of that password; this stack reads it and sets the role to it,
      so the secrets phase must have run before this apply.
  EOT
  type = object({
    database              = string
    password_key_vault_id = string
    password_secret_name  = string
  })
  default = null

  validation {
    condition     = var.postgres_scoped_pool_admin == null ? true : (length(trimspace(var.postgres_scoped_pool_admin.password_key_vault_id)) > 0 && length(trimspace(var.postgres_scoped_pool_admin.password_secret_name)) > 0)
    error_message = "postgres_scoped_pool_admin needs password_key_vault_id and password_secret_name: where the secrets phase wrote the minted pool admin password."
  }
}

variable "postgres_role_options" {
  description = <<-EOT
    Per-role Postgres settings keyed by full role name (`<deployment>`,
    `<deployment>_provisioner`, `<deployment>_org_provisioner`): create_database,
    create_role, connection_limit (-1 = unlimited). The deployment states it
    (xema-deploy's substrate roster). Merged over the stack's own options per
    role and per attribute; null (default) keeps them as they are.
  EOT
  type = map(object({
    create_database  = optional(bool)
    create_role      = optional(bool)
    connection_limit = optional(number)
  }))
  default = null
}

variable "postgres_pooler_auth" {
  description = <<-EOT
    The pooler auth objects of a Terraform-provisioned database
    (modules/postgres-tenancy § pooler_auth): the `postgres_pooler_auth` of
    xema-deploy's Terraform roster (`terraform-roster.auto.tfvars.json`), passed
    as it is. Null (default): nothing. Needs postgres_role_ownership =
    "installation" and postgres_pooler_auth_password.
  EOT
  type = object({
    auth_user        = string
    owner            = string
    database         = string
    connection_limit = number
    bootstrap_sql    = string
    database_sql     = string
  })
  default = null
}

variable "postgres_pooler_auth_password" {
  description = "The pooler auth_user's password, the value the deployment's secrets phase minted (the roster's `pooler_auth_password`). Required with postgres_pooler_auth."
  type        = string
  sensitive   = true
  default     = null
}

variable "postgres_pooler_auth_grants" {
  description = <<-EOT
    The grants of this deployment's own login creators on the pooler auth
    database (modules/postgres-tenancy § pooler_auth_grants): the
    `postgres_pooler_auth_grants` of xema-deploy's Terraform roster, passed as
    it is. Null (default): nothing. Needs postgres_role_ownership =
    "installation".
  EOT
  type = object({
    owner    = string
    database = string
    sql      = string
  })
  default = null
}

variable "postgres_extension_template" {
  description = <<-EOT
    The org database pool's extension template database
    (modules/postgres-tenancy § extension_template): `{ name, extensions }`.
    `name` is `<deployment>_extension_template` (the pool's
    DB_POOL_BOOTSTRAP_EXTENSION_TEMPLATE), `extensions` what the template carries
    (each in the server's `azure.extensions`). From the deployment engine's
    roster (xema-deploy's `postgres_extension_template`); never typed. Null
    (default): nothing. Needs `postgres_role_ownership = "installation"`.
  EOT
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null
}

variable "postgres_provisioner_role" {
  description = "Whether to create the second Postgres role, `<deployment>_provisioner`, with CREATEDB (for a consumer that provisions databases at runtime). \"enabled\" (default, the historical behaviour) creates it; \"disabled\" creates only the app role, and the `postgres_provisioner_role` entry of the `substrate` output is null and the role is absent from `postgres_roles` and `postgres_role_passwords`."
  type        = string
  default     = "enabled"

  validation {
    condition     = contains(["enabled", "disabled"], var.postgres_provisioner_role)
    error_message = "postgres_provisioner_role must be \"enabled\" or \"disabled\"."
  }
}

variable "postgres_org_provisioner_role" {
  description = "Whether to create the org-database-pool's provisioner, `<deployment>_org_provisioner`: LOGIN CREATEDB CREATEROLE NOSUPERUSER, the role the deployment's `secret-inputs.yaml#postgres.orgProvisionerRole` names, carrying the installation's ownership marker. \"disabled\" (default) creates nothing. \"enabled\" creates it with a generated password, listed in `postgres_role_passwords` (route it to the deploy-secrets group `postgres-org-provisioner`, key `password`) and in `postgres_roles`."
  type        = string
  default     = "disabled"

  validation {
    condition     = contains(["enabled", "disabled"], var.postgres_org_provisioner_role)
    error_message = "postgres_org_provisioner_role must be \"enabled\" or \"disabled\"."
  }
}

variable "existing_postgres_server_id" {
  description = "Resource id of an existing Flexible Server to host extension-claimed databases when enable_managed_postgres = false."
  type        = string
  default     = ""
}

variable "existing_postgres_host" {
  description = "FQDN of that existing server, for the postgresql provider when enable_managed_postgres = false (platform_databases tenancy, extension owner roles). Terraform connects to it DIRECTLY over SQL, so it must resolve and be reachable from where Terraform runs — for a private server, an in-VNet runner whose VNet is linked to the server's privatelink zone (README § Consume mode)."
  type        = string
  default     = ""
}

variable "existing_postgres_admin_login" {
  description = "Administrator login of the existing server (consume mode)."
  type        = string
  default     = ""
}

variable "existing_postgres_admin_password_key_vault_id" {
  description = <<-EOT
    Resource id of the Key Vault holding the EXISTING server's administrator
    password (consume mode), read by an azurerm_key_vault_secret data source
    under postgres_admin_password_secret_name. The stack instance that CREATED
    the server writes it there (enable_managed_postgres = true with
    enable_secrets_backend = true), so for a server this stack created
    elsewhere this is THAT instance's vault:
    `az keyvault show -n <its operator_vault_name> --query id -o tsv`.

    There is deliberately no password input: a password typed into a tfvars
    file or an environment variable has been written somewhere before it
    reaches state, and a remote_state read would couple this root to another
    root's state backend. Read only when this instance runs SQL against the
    existing server — a non-empty platform_databases or an extension
    managed_databases claim — and required then; otherwise nothing is read.
    The principal running Terraform needs "Key Vault Secrets User" on it.
  EOT
  type        = string
  default     = ""

  validation {
    condition     = var.existing_postgres_admin_password_key_vault_id == "" || can(regex("^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.KeyVault/vaults/[^/]+$", var.existing_postgres_admin_password_key_vault_id))
    error_message = "existing_postgres_admin_password_key_vault_id must be a Key Vault resource id: /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.KeyVault/vaults/<name>."
  }
}

variable "postgres_admin_password_secret_name" {
  description = <<-EOT
    The Key Vault secret name that carries the PostgreSQL server administrator
    password — one name for both directions. With enable_managed_postgres =
    true AND enable_secrets_backend = true this stack WRITES the admin password
    of the server it creates into its own vault under this name; with
    enable_managed_postgres = false it READS the existing server's admin
    password from existing_postgres_admin_password_key_vault_id under it. Left
    at the default on both sides, the two match without coordination. Must not
    also be a key of key_vault_secrets.
  EOT
  type        = string
  default     = "postgres-admin-password"

  validation {
    condition     = can(regex("^[a-zA-Z0-9-]{1,127}$", var.postgres_admin_password_secret_name))
    error_message = "postgres_admin_password_secret_name must be 1-127 letters, digits or hyphens (a Key Vault secret name)."
  }
}

# ---------------------------------------------------------------------------
# DNS (modules/providers/azure/dns) — managed only when enable_dns.
# ---------------------------------------------------------------------------

variable "dns_records" {
  description = <<-EOT
    Base DNS records keyed by a stable id (used only when enable_dns). Extension
    records are merged on top automatically. Each record:
      - name  : record name relative to the zone apex ("@" for the apex, "*" wildcard)
      - type  : one of A, AAAA, CNAME, TXT (default "A")
      - value : record value
      - ttl   : time-to-live in seconds (default 300)
  EOT
  type = map(object({
    name  = string
    type  = optional(string, "A")
    value = string
    ttl   = optional(number, 300)
  }))
  default = {}
}

# ---------------------------------------------------------------------------
# Object storage (modules/providers/azure/object-bucket)
# ---------------------------------------------------------------------------

variable "blob_container_prefix" {
  description = "The BLOB_CONTAINER_PREFIX the platform composes container names from (\"<prefix>-<logical>\"). Empty derives deployment_name. Echoed in the substrate output for the Helm layer."
  type        = string
  default     = ""
}

variable "blob_containers" {
  description = "LOGICAL container names to pre-create as \"<blob_container_prefix>-<logical>\". Optional: the platform ensures its own containers at boot."
  type        = set(string)
  default     = []
}

variable "blob_versioning" {
  description = "Enable blob versioning on the storage account."
  type        = bool
  default     = false
}

variable "blob_recovery_window_days" {
  description = "Days a deleted or overwritten blob and a deleted container can be recovered on the platform storage account (soft delete); gone after it, so also the erasure delay. Whole number 1-365; null (default) keeps nothing deleted. Refused together with blob_versioning = true. Does not protect against losing the account itself."
  type        = number
  default     = null
}

variable "blob_cors_rules" {
  description = "Browser CORS rules on the platform storage account (see modules/providers/azure/object-bucket cors_rules; allowed_headers and exposed_headers must be non-empty on Azure). Default [] sets none."
  type = list(object({
    allowed_origins = list(string)
    allowed_methods = list(string)
    allowed_headers = optional(list(string), [])
    exposed_headers = optional(list(string), [])
    max_age         = optional(number, 0)
  }))
  default = []
}

# ---------------------------------------------------------------------------
# Secrets backend (modules/providers/azure/secrets-backend)
# ---------------------------------------------------------------------------

variable "key_vault_secrets" {
  description = <<-EOT
    Secrets to SEED into the Key Vault, keyed by secret name. An empty map seeds
    nothing (the default is an empty set, not a secret value). Supply real
    values via TF_VAR_key_vault_secrets / a decrypted tfvars, never a committed
    file.
  EOT
  type        = map(string)
  default     = {}
  # NOTE: not marked `sensitive` at the variable level — Terraform forbids
  # for_each over a sensitive value, and the secret NAMES must drive one. The
  # values are protected where it matters: they are passed to the module's
  # sensitive `secret_values` input, and azurerm_key_vault_secret.value is
  # sensitive in the provider schema, so they are redacted in plan output.
  # Same posture as cluster-addons/secrets.
}

# ---------------------------------------------------------------------------
# Gateway + TLS (modules/cluster-addons/gateway-tls); the secret store is cluster-addons/external-secrets
# ---------------------------------------------------------------------------

variable "acme_email" {
  description = "ACME account contact e-mail. Required exactly when the gateway installs an issuer (some gateway_listeners entry managed, or a customer-managed Gateway); refused when every listener is customer_supplied."
  type        = string
  default     = null
}

variable "acme_server" {
  description = "ACME directory URL (Let's Encrypt production by default; use the staging directory while testing)."
  type        = string
  default     = "https://acme-v02.api.letsencrypt.org/directory"
}

variable "tls_solver" {
  description = "ACME challenge solver: \"http01\" or \"dns01-azure\" (needs enable_dns; required for managed wildcards). Required exactly when the gateway installs an issuer; refused when every listener is customer_supplied."
  type        = string
  default     = null

  validation {
    condition     = var.tls_solver == null || contains(["http01", "dns01-azure"], coalesce(var.tls_solver, "-"))
    error_message = "tls_solver must be one of http01, dns01-azure."
  }
}

variable "gateway_implementation" {
  description = "\"nginx-gateway-fabric\" (the stack installs the Gateway API CRDs, NGINX Gateway Fabric and the Gateway) or \"customer-managed\" (the customer provides the Gateway; set customer_gateway)."
  type        = string
  default     = "nginx-gateway-fabric"

  validation {
    condition     = contains(["nginx-gateway-fabric", "customer-managed"], var.gateway_implementation)
    error_message = "gateway_implementation must be one of nginx-gateway-fabric, customer-managed."
  }
}

variable "customer_gateway" {
  description = "The customer's existing Gateway ({ name, namespace, http_section_name, https_section_names }) when gateway_implementation = \"customer-managed\"; null otherwise. https_section_names are its HTTPS listeners routes may attach to."
  type = object({
    name                = string
    namespace           = string
    http_section_name   = string
    https_section_names = set(string)
  })
  default = null
}

variable "gateway_listeners" {
  description = <<-EOT
    The Gateway's HTTPS listeners with nginx-gateway-fabric (leave empty with customer-managed),
    keyed by listener name (the HTTPRoute parentRef sectionName): one hostname and one certificate
    each, any number of hosts and apex domains.
      - hostname         : exact or wildcard ("*.example.com")
      - certificate_mode : "managed" (issued by the ClusterIssuer; a wildcard needs dns01-azure,
                           and with dns01-azure the hostname must sit in the DNS zone) or
                           "customer_supplied" (the customer's kubernetes.io/tls Secret in the
                           Gateway's namespace; nothing is issued)
      - secret_name      : that Secret; required with customer_supplied, refused with managed
    Validated by modules/cluster-addons/gateway-tls/tls-plan.
  EOT
  type = map(object({
    hostname         = string
    certificate_mode = string
    secret_name      = optional(string)
  }))
  default = {}
}

variable "max_request_body_mib" {
  description = "Request-body ceiling in MiB for every route on the Gateway (a finite default; configuration tightens it)."
  type        = number
  default     = 256
}

variable "gateway_infrastructure_annotations" {
  description = "Annotations on the Gateway's data-plane LoadBalancer Service (e.g. \"service.beta.kubernetes.io/azure-dns-label-name\")."
  type        = map(string)
  default     = {}
}

variable "gateway_load_balancer_ip" {
  description = "Pin the Gateway's LoadBalancer to a pre-allocated static IP. Empty lets Azure assign one."
  type        = string
  default     = ""
}

# The two in-cluster resource NAMES a consumer's manifests reference — the
# cert-manager.io/cluster-issuer annotation and every ExternalSecret's
# secretStoreRef. Exposed as stack outputs (and in the substrate map) so a
# consumer reads them from the stack instead of restating today's defaults.

variable "cluster_issuer_name" {
  description = "Name of the ACME ClusterIssuer the addon creates (what the Gateway references in cert-manager.io/cluster-issuer). A DNS-1123 subdomain name."
  type        = string
  default     = "letsencrypt"

  validation {
    condition     = length(var.cluster_issuer_name) <= 253 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$", var.cluster_issuer_name))
    error_message = "cluster_issuer_name must be a DNS-1123 subdomain name: lowercase letters, digits, hyphens and dots, starting and ending alphanumeric, at most 253 chars."
  }
}

variable "secret_store_boundaries" {
  description = <<-EOT
    The secret trust boundaries, keyed by boundary name of the caller's choosing. Each boundary
    gets its OWN Key Vault (RBAC, purge protection on, public access off) with a private endpoint,
    and through cluster-addons/external-secrets its own identity (Secrets User on that vault only)
    and a namespaced SecretStore in each of its namespaces. Entry:
      - namespaces : the namespaces whose workloads may read the boundary's vault (must exist; see
                     workload_namespaces). A namespace belongs to one boundary only.
      - vault_name : optional explicit vault name. Empty derives "<deployment_name>-<boundary>-kv",
                     which is REFUSED (never truncated) when it is not a valid Key Vault name
                     (3-24 letters, digits, single hyphens, starting with a letter); set vault_name then.
    The operator vault is separate and is never one of these. Only used when enable_secrets_backend.
  EOT
  type = map(object({
    namespaces = list(string)
    vault_name = optional(string, "")
  }))
  default = {}
}

variable "secret_store_name" {
  description = "Name of the SecretStore created in each boundary namespace (what ExternalSecret resources reference in secretStoreRef, kind SecretStore). A DNS-1123 subdomain name. Only created when enable_secrets_backend."
  type        = string
  default     = "platform"

  validation {
    condition     = length(var.secret_store_name) <= 253 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$", var.secret_store_name))
    error_message = "secret_store_name must be a DNS-1123 subdomain name: lowercase letters, digits, hyphens and dots, starting and ending alphanumeric, at most 253 chars."
  }
}

# ---------------------------------------------------------------------------
# RWX storage addon (modules/cluster-addons/rwx-storage) — Azure Files CSI
# ---------------------------------------------------------------------------

variable "rwx_storage_class_name" {
  description = "Name of the ReadWriteMany StorageClass to create. Kept equal to the DigitalOcean default so the Helm app bring-up references one name on every cloud."
  type        = string
  default     = "nfs-rwx-storage"
}

variable "rwx_storage_class_parameters" {
  description = "Parameters for the Azure Files CSI provisioner (file.csi.azure.com). The default provisions Premium NFS shares, the RWX profile with POSIX semantics."
  type        = map(string)
  default = {
    skuName  = "Premium_LRS"
    protocol = "nfs"
  }
}

variable "rwx_is_default_class" {
  description = "Mark the RWX StorageClass as the cluster default."
  type        = bool
  default     = false
}

variable "rwx_allow_volume_expansion" {
  description = "Whether PVCs bound to the RWX StorageClass may be expanded."
  type        = bool
  default     = true
}

variable "rwx_recovery_window_days" {
  description = <<-EOT
    Days a snapshot of the shared-storage (RWX) claims is kept; null (the default) takes none. Whole number, 1 to 190.
    It is also the erasure delay: a file deleted from the live share is gone from every snapshot at the latest after
    this many days (a whole share deleted is the one exception, see the rwx-storage README). Needs enable_rwx_storage
    and rwx_snapshot_namespaces. The snapshots are in the same storage account: they cover a deleted or damaged file, not
    losing the account or region.
  EOT
  type        = number
  default     = null

  validation {
    condition     = var.rwx_recovery_window_days == null ? true : (floor(var.rwx_recovery_window_days) == var.rwx_recovery_window_days && var.rwx_recovery_window_days >= 1 && var.rwx_recovery_window_days <= 190)
    error_message = "rwx_recovery_window_days must be null (off) or a whole number of days from 1 to 190."
  }
}

variable "rwx_snapshot_every_hours" {
  description = "Hours between snapshots when rwx_recovery_window_days is set: one of 1, 2, 3, 4, 6, 8, 12, 24. The window in days * 24 / this must not exceed 190 (Azure keeps at most 200 snapshots per share)."
  type        = number
  default     = 24

  validation {
    condition     = contains([1, 2, 3, 4, 6, 8, 12, 24], var.rwx_snapshot_every_hours)
    error_message = "rwx_snapshot_every_hours must be one of 1, 2, 3, 4, 6, 8, 12, 24."
  }
}

variable "rwx_snapshot_namespaces" {
  description = "Namespaces whose RWX claims are snapshotted (one schedule each). Required when rwx_recovery_window_days is set; each must be in workload_namespaces when this stack creates them. Claims elsewhere are not protected."
  type        = list(string)
  default     = []
}

variable "snapscheduler_chart_repository" {
  description = "Helm repository of the snapscheduler chart (HTTPS or oci://), used only when rwx_recovery_window_days is set. Null keeps upstream (https://backube.github.io/helm-charts/). Set to the in-network registry when the cluster cannot reach the internet; the copy must be unmodified."
  type        = string
  default     = null
}

variable "snapscheduler_chart_version" {
  description = "Pinned snapscheduler chart version. Null keeps the module default (3.5.0). Any other version also needs snapscheduler_images for both controller and rbac_proxy, each with a digest; the plan is refused without them."
  type        = string
  default     = null
}

variable "snapscheduler_images" {
  description = "Image overrides for snapscheduler, keyed by component (controller, rbac_proxy); each entry is { repository, tag, digest } and the digest (sha256:<64 hex>) is required, validated by the module. Empty keeps the module's own digest-pinned images for chart 3.5.0."
  type = map(object({
    repository = string
    tag        = string
    digest     = string
  }))
  default = {}
}

# ---------------------------------------------------------------------------
# Workload namespaces (modules/cluster-addons/workload-namespaces)
# ---------------------------------------------------------------------------

variable "workload_namespaces" {
  description = <<-EOT
    The roster of namespaces to ensure exist on the (created or consumed)
    cluster, by full name. REQUIRED, no default: which namespaces a deployment
    runs in is a fact the consumer derives from what it deploys — the substrate
    does not know it. Nothing here is derived from deployment_name; pass the
    names you want (a consumer that spells them "<deployment_name>-<role>" does
    that derivation itself). Each name is a DNS-1123 label. Ignored when
    enable_workload_namespaces = false.
  EOT
  type        = set(string)

  validation {
    condition     = alltrue([for ns in var.workload_namespaces : can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", ns))])
    error_message = "Each workload_namespaces entry must be a DNS-1123 label (1-63 lowercase alphanumerics or hyphens, starting and ending alphanumeric)."
  }
}

variable "workload_namespace_labels" {
  description = "Optional per-namespace labels, keyed by namespace name."
  type        = map(map(string))
  default     = {}
}

# ---------------------------------------------------------------------------
# Identity realm (modules/identity-realm) — managed only when
# enable_identity_realm. The realm NAME is derived (deployment_name).
# ---------------------------------------------------------------------------

variable "realm_display_name" {
  description = "Human-readable realm display name shown on login screens. Empty uses deployment_name verbatim; the consumer names its product, the substrate does not."
  type        = string
  default     = ""
}

variable "realm_clients" {
  description = "OpenID clients to create in the realm, keyed by a stable id. See modules/identity-realm."
  type = map(object({
    client_id                = string
    access_type              = string
    standard_flow_enabled    = optional(bool, true)
    service_accounts_enabled = optional(bool, false)
    valid_redirect_uris      = optional(list(string), [])
    web_origins              = optional(list(string), [])
    name                     = optional(string, "")
  }))
  default = {}
}

variable "realm_roles" {
  description = "Realm-level roles to create."
  type        = set(string)
  default     = []
}

variable "realm_protocol_mappers" {
  description = "Per-client user-attribute → token-claim protocol mappers, keyed by a stable id. Each references a key in var.realm_clients via `client`."
  type = map(object({
    client              = string
    user_attribute      = string
    claim_name          = string
    claim_value_type    = optional(string, "String")
    name                = optional(string, "")
    add_to_id_token     = optional(bool, true)
    add_to_access_token = optional(bool, true)
    add_to_userinfo     = optional(bool, true)
    multivalued         = optional(bool, false)
  }))
  default = {}
}

# ---------------------------------------------------------------------------
# Extension substrate claims (see docs/extensions.md, extensions.tf)
# ---------------------------------------------------------------------------

variable "extensions" {
  description = <<-EOT
    Dedicated substrate claimed by extensions — consumers of this substrate that
    need a cloud resource of their own — keyed by a stable extension id the
    consumer chooses. Each value carries any subset of a CLOSED set of three
    claim kinds:
      - object_buckets   : map(stable id => { name, acl?, versioning?, recovery_window_days?, cors_rules? })  (name = a storage account name)
      - managed_databases: map(stable id => { database, owner? })  (on the resolved server)
      - dns_records      : map(stable id => { name, type?, value, ttl? })  (requires enable_dns)
    Declare an extension here only when it needs a DEDICATED out-of-cluster
    resource that nothing running in the cluster can create. What the consumer
    provisions for itself at runtime (schemas on a shared database, in-cluster
    objects) needs NO entry.
  EOT
  type = map(object({
    object_buckets = optional(map(object({
      name       = string
      acl        = optional(string, "private")
      versioning = optional(bool, false)
      # Days a deleted or overwritten object can be recovered; also the erasure delay. null = off.
      recovery_window_days = optional(number)
      cors_rules = optional(list(object({
        allowed_origins = list(string)
        allowed_methods = list(string)
        allowed_headers = optional(list(string), [])
        exposed_headers = optional(list(string), [])
        max_age         = optional(number, 0)
      })), [])
    })), {})
    managed_databases = optional(map(object({
      database = string
      owner    = optional(string)
    })), {})
    dns_records = optional(map(object({
      name  = string
      type  = optional(string, "A")
      value = string
      ttl   = optional(number, 300)
    })), {})
  }))
  default = {}

  validation {
    condition = alltrue([
      for e in values(var.extensions) : alltrue([
        for b in values(e.object_buckets) : contains(["private", "public-read"], b.acl)
      ])
    ])
    error_message = "Each extension object_buckets acl must be one of private, public-read."
  }

  validation {
    condition = alltrue([
      for e in values(var.extensions) : alltrue([
        for r in values(e.dns_records) : contains(["A", "AAAA", "CNAME", "TXT"], r.type)
      ])
    ])
    error_message = "Each extension dns_records type must be one of A, AAAA, CNAME, TXT."
  }
}

# ---------------------------------------------------------------------------
# Deployer identity — the namespaces a deployment owns and the least-privileged
# ServiceAccount its pipeline deploys as. Default OFF: a consumer adopting a new
# module version must not silently gain a ServiceAccount and a token it did not
# ask for. Turning it on is one flag plus the namespace the deployment declares.
# ---------------------------------------------------------------------------

variable "enable_deployer_identity" {
  description = "Manage the deployment's namespaces, its least-privileged deployer ServiceAccount, that account's token, and the cluster-identity facts a pipeline verifies before it writes."
  type        = bool
  default     = false
}

variable "deployer_namespace" {
  description = <<-EOT
    The namespace the deployment's workloads run in — the one its own descriptor
    DECLARES. Required when enable_deployer_identity = true, and deliberately not
    derived from deployment_name or from any directory: a namespace inferred from
    a folder is how a deployment declaring `xema-prod` came to be asked for a
    namespace named after the directory holding its files.
  EOT
  type        = string
  default     = ""
}

variable "deployer_additional_namespaces" {
  description = "Every OTHER namespace the same identity deploys into — typically the deployment's infrastructure namespace. No implicit suffix is derived."
  type        = list(string)
  default     = []
}

variable "deployer_service_account_name" {
  description = "Name of the deployer ServiceAccount, its Role and its RoleBindings. The token Secret is \"<name>-token\"."
  type        = string
  default     = "github-deployer"
}

variable "deployer_manage_namespaces" {
  description = "Create the deployer's namespaces here. False when they already exist and are owned elsewhere; the grants are still created inside them."
  type        = bool
  default     = true
}

variable "deployer_context_name" {
  description = "The alias written into the emitted kubeconfig's context/cluster/user. An alias identifies no cluster — the identity is the `cluster_identity` output — but a consumer that still compares one needs it to match."
  type        = string
  default     = "default"
}

variable "external_secrets_chart_repository" {
  description = "Helm repository of the External Secrets Operator chart (HTTPS or oci://). Null keeps the module default (https://charts.external-secrets.io). Set to the in-network registry when the cluster cannot reach the internet."
  type        = string
  default     = null
}

variable "external_secrets_chart_version" {
  description = "Pinned External Secrets Operator chart version. Null keeps the module default."
  type        = string
  default     = null
}

variable "external_secrets_images" {
  description = "Image overrides for External Secrets Operator, keyed by component (controller, webhook, cert_controller); each entry is { repository, tag, digest } and the digest (sha256:<64 hex>) is required, validated by the module. Empty keeps the chart's images."
  type = map(object({
    repository = string
    tag        = string
    digest     = string
  }))
  default = {}
}

variable "ngf_chart_repository" {
  description = "Helm repository of the NGINX Gateway Fabric chart (HTTPS or oci://). Null keeps the module default (oci://ghcr.io/nginx/charts). Set to the in-network registry when the cluster cannot reach the internet."
  type        = string
  default     = null
}

variable "ngf_chart_version" {
  description = "Pinned NGINX Gateway Fabric chart version. Null keeps the module default."
  type        = string
  default     = null
}

variable "ngf_images" {
  description = "Image overrides for NGINX Gateway Fabric, keyed by component (controller, nginx); each entry is { repository, tag, digest } and the digest (sha256:<64 hex>) is required, validated by the module. Empty keeps the chart's images."
  type = map(object({
    repository = string
    tag        = string
    digest     = string
  }))
  default = {}
}

variable "cert_manager_chart_repository" {
  description = "Helm repository of the cert-manager chart (HTTPS or oci://). Null keeps the module default (https://charts.jetstack.io). Set to the in-network registry when the cluster cannot reach the internet."
  type        = string
  default     = null
}

variable "cert_manager_chart_version" {
  description = "Pinned cert-manager chart version. Null keeps the module default."
  type        = string
  default     = null
}

variable "cert_manager_images" {
  description = "Image overrides for cert-manager, keyed by component (controller, webhook, cainjector, acmesolver, startupapicheck); each entry is { repository, tag, digest } and the digest (sha256:<64 hex>) is required, validated by the module. Empty keeps the chart's images."
  type = map(object({
    repository = string
    tag        = string
    digest     = string
  }))
  default = {}
}

variable "install_cert_manager" {
  description = "Install cert-manager (CRDs included, Gateway API support off, no ClusterIssuer, no Gateway) even when no gateway TLS issuer needs it: for a workload that creates cert-manager Issuer and Certificate objects of its own, such as the Xema Temporal chart. A substrate with enable_gateway_tls and an issuer installs cert-manager anyway (Gateway API support on) and this changes nothing: there is always exactly one instance, never two. Needs a cluster to install into."
  type        = bool
  default     = false
}

variable "manage_role_assignments" {
  description = "Externally managed RBAC mode when false: no role assignment is created; grant the required_role_assignments output elsewhere."
  type        = bool
  default     = true
}
