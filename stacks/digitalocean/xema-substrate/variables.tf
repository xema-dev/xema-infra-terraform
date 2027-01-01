# ---------------------------------------------------------------------------
# Enable / disable toggles
# ---------------------------------------------------------------------------
# Each area of the substrate can be independently enabled or disabled. This lets
# one deployment manage ONLY its in-cluster and identity resources (namespaces,
# RWX storage, identity realm, extension claims) while a SEPARATE "cloud
# substrate" Terraform owns the shared cloud infra (cluster, managed database,
# DNS zone).
# When a cloud module is disabled, the stack CONSUMES the existing resource
# instead of creating it (e.g. it reads the cluster by name for the kubernetes
# provider, and creates extension databases against existing_database_cluster_id).

variable "enable_cluster" {
  description = "Create the DOKS cluster. Set false to consume an existing cluster (read by var.cluster_name) — cloud infra owned by a separate Terraform."
  type        = bool
  default     = true
}

variable "enable_managed_postgres" {
  description = "Create the managed Postgres cluster. Set false to consume an existing one (extension databases target var.existing_database_cluster_id)."
  type        = bool
  default     = true
}

variable "enable_dns" {
  description = "Manage the DNS zone + records in this cloud. Set false when DNS is managed elsewhere."
  type        = bool
  default     = true
}

variable "enable_rwx_storage" {
  description = "Install the ReadWriteMany StorageClass + NFS provisioner on the (created or existing) cluster."
  type        = bool
  default     = true
}

variable "enable_workload_namespaces" {
  description = "Ensure the workload namespaces exist on the (created or existing) cluster."
  type        = bool
  default     = true
}

variable "enable_identity_realm" {
  description = "Manage the Keycloak realm (realm + clients + roles + mappers)."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# Provider credentials
# ---------------------------------------------------------------------------

variable "do_token" {
  description = "DigitalOcean API token used to manage/read the cluster, database, DNS, and Spaces buckets."
  type        = string
  sensitive   = true
}

variable "do_spaces_access_id" {
  description = "DigitalOcean Spaces access key id (S3-compatible). Required only when provisioning object buckets; empty leaves it unset."
  type        = string
  default     = ""
  sensitive   = true
}

variable "do_spaces_secret_key" {
  description = "DigitalOcean Spaces secret key (S3-compatible). Required only when provisioning object buckets; empty leaves it unset."
  type        = string
  default     = ""
  sensitive   = true
}

variable "keycloak_url" {
  description = "Base URL of the Keycloak server (e.g. \"https://id.example.com\"). Required only when enable_identity_realm = true."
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
  description = "Realm the admin client authenticates against (typically \"master\"). The managed realm itself is set via var.realm_name."
  type        = string
  default     = "master"
}

# ---------------------------------------------------------------------------
# Inputs shared with stacks/upcloud/xema-substrate. All optional here, and each
# default keeps the behaviour of a root that does not set it.
# ---------------------------------------------------------------------------

variable "deployment_name" {
  description = "Name of the installation. When set, cluster_name and postgres_name default from it; required for create_vpc and buckets."
  type        = string
  default     = ""
}

variable "running" {
  description = "False sets every node pool to 0 nodes. The database, disks and files are never touched."
  type        = bool
  default     = true
}

# @deprecated the empty default keeps a root planning that moves to a new tag
# without setting the input; the next major version requires it and drops the default.
variable "api_allowed_addresses" {
  description = "Addresses or CIDR ranges allowed to reach the Kubernetes API. Empty sets no firewall, leaving the API open to the internet, and the plan warns; a range shorter than /8 is refused."
  type        = set(string)
  default     = []
}

variable "cluster_ha" {
  description = "Highly available control plane; null leaves it unset. Once on it cannot be turned off."
  type        = bool
  default     = null
}

variable "create_vpc" {
  description = "Create a VPC named deployment_name for the cluster and database instead of the region default."
  type        = bool
  default     = false
}

variable "network_cidr" {
  description = "IPv4 range of the created VPC; empty lets DigitalOcean choose."
  type        = string
  default     = ""
}

variable "postgres_storage_gib" {
  description = "Database storage in GiB; null keeps the storage of the size."
  type        = number
  default     = null
}

# @deprecated the null default keeps a root planning that moves to a new tag
# without setting the input; the next major version requires it and drops the default.
variable "postgres_allowed_addresses" {
  description = "Null (default): no database firewall, so the database accepts connections from every address and the plan warns. A list restricts the database to the cluster (created, or consumed: set cluster_name, deployment_name alone admits none unless an in-cluster area is on) plus these addresses ([] = cluster only); with addresses, the SQL steps use the public host. DigitalOcean takes no IPv6 address as a database source."
  type        = list(string)
  default     = null
}

variable "postgres_sql_tenancy" {
  description = "Create databases and roles over SQL (modules/postgres-tenancy, needs psql) instead of through the DigitalOcean API. On an existing cluster the plan is refused for its databases, and its users are DELETED unless they are first taken out of state: see the stack README."
  type        = bool
  default     = false
}

variable "postgres_database_owners" {
  description = "The role that owns each database, as `database => role` (with postgres_sql_tenancy)."
  type        = map(string)
  default     = {}
}

variable "postgres_connect_grants" {
  description = "Which roles reach which databases; null gives each role the databases it owns."
  type        = map(set(string))
  default     = null
}

variable "postgres_role_options" {
  description = "Per-role settings keyed by role name (modules/postgres-tenancy)."
  type = map(object({
    create_database  = optional(bool, false)
    create_role      = optional(bool, false)
    connection_limit = optional(number, -1)
  }))
  default = {}
}

variable "postgres_ownership_marker" {
  description = "The installation's ownership marker on every role, required with postgres_sql_tenancy."
  type        = string
  default     = null
}

variable "postgres_extension_template" {
  description = "Extension template database `{ name, extensions }`; null creates none."
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null
}

variable "buckets" {
  description = "Logical bucket names; each becomes `<deployment_name>-<name>`. Creating them needs the Spaces credentials."
  type        = set(string)
  default     = []
}

variable "object_storage_region" {
  description = "Spaces region of the buckets; empty uses region."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# Global placement
# ---------------------------------------------------------------------------

variable "region" {
  description = "DigitalOcean region slug shared by the cluster, database, and buckets (e.g. \"fra1\")."
  type        = string
}

variable "tags" {
  description = "Tags applied to created cloud resources (cluster, database), keyed by tag name."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# Cluster (modules/providers/digitalocean/cluster) — created when
# enable_cluster, otherwise read by name for the kubernetes/helm providers.
# ---------------------------------------------------------------------------

variable "cluster_name" {
  description = "DOKS cluster name. Used to CREATE the cluster (enable_cluster) or to READ an existing one (for the in-cluster addons). Required whenever the cluster is created or any in-cluster module is enabled."
  type        = string
  default     = ""
}

variable "kubernetes_version" {
  description = "DOKS control-plane version slug prefix (e.g. \"1.36.\"). Used only when creating the cluster."
  type        = string
  default     = "1.36."
}

variable "node_pools" {
  description = <<-EOT
    Node pools keyed by a stable pool id (used only when enable_cluster). Each:
      - size       : DO droplet slug (e.g. "s-4vcpu-8gb")
      - node_count : fixed node count when autoscaling is off
      - min_nodes  : enable autoscaling when set (with max_nodes)
      - max_nodes  : autoscaling upper bound
      - labels     : kubernetes node labels
      - taints     : node taints { key, value, effect }
  EOT
  type = map(object({
    size       = string
    node_count = number
    min_nodes  = optional(number)
    max_nodes  = optional(number)
    labels     = optional(map(string), {})
    taints = optional(list(object({
      key    = string
      value  = string
      effect = string
    })), [])
  }))
  default = {}
}

variable "default_pool_id" {
  description = "Which key in node_pools is the DOKS default pool (used only when enable_cluster)."
  type        = string
  default     = ""
}

variable "vpc_id" {
  description = "Existing VPC uuid for a created cluster/database. Empty lets DO pick the region default VPC."
  type        = string
  default     = ""
}

variable "cluster_auto_upgrade" {
  description = "Enable DOKS patch auto-upgrade (created cluster only)."
  type        = bool
  default     = false
}

variable "cluster_surge_upgrade" {
  description = "Enable DOKS surge upgrades (created cluster only)."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# Managed Postgres (modules/providers/digitalocean/managed-postgres) — created
# only when enable_managed_postgres.
# ---------------------------------------------------------------------------

variable "postgres_name" {
  description = "Managed Postgres cluster name (created cluster only)."
  type        = string
  default     = ""
}

variable "postgres_engine_version" {
  description = "Major Postgres version, e.g. \"16\" (created cluster only)."
  type        = string
  default     = ""
}

variable "postgres_size" {
  description = "DO managed-database size slug, e.g. \"db-s-1vcpu-2gb\" (created cluster only)."
  type        = string
  default     = ""
}

variable "postgres_node_count" {
  description = "Postgres node count (1 = single node, 2+ = primary plus standby replicas)."
  type        = number
  default     = 1

  validation {
    condition     = var.postgres_node_count >= 1
    error_message = "postgres_node_count must be >= 1."
  }
}

variable "platform_databases" {
  description = <<-EOT
    The logical databases to ensure on the CREATED cluster, by name, used
    verbatim. REQUIRED, no default: which databases exist is a fact about what
    the consumer deploys, derived from its own distribution — the substrate
    does not know it. Pass [] when consuming a shared cluster
    (enable_managed_postgres = false): managing a subset there would plan to
    drop the rest, so a consumed cluster's databases are not managed here.
  EOT
  type        = set(string)
}

variable "postgres_roles" {
  description = "Base logical roles on the CREATED cluster. Leave empty when consuming a shared cluster."
  type        = set(string)
  default     = []
}

variable "existing_database_cluster_id" {
  description = "Provider id of an existing managed-Postgres cluster to host extension-claimed dedicated databases when enable_managed_postgres = false. Its CA is read for the postgres_ca_certificate output: do_token needs the database:read scope, and the id must be known at plan."
  type        = string
  default     = ""
}

# ---------------------------------------------------------------------------
# DNS (modules/providers/digitalocean/dns) — managed only when enable_dns.
# ---------------------------------------------------------------------------

variable "dns_domain" {
  description = "Managed DNS zone apex, e.g. \"example.com\" (used only when enable_dns)."
  type        = string
  default     = ""
}

variable "dns_records" {
  description = <<-EOT
    Base DNS records keyed by a stable id (used only when enable_dns). Extension
    records are merged on top automatically. Each record:
      - name  : record name relative to the zone apex ("@" for the apex)
      - type  : record type (default "A")
      - value : record value (CNAME values need a trailing dot)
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
# RWX storage addon (modules/cluster-addons/rwx-storage)
# ---------------------------------------------------------------------------

variable "rwx_storage_class_name" {
  description = "Name of the ReadWriteMany StorageClass to create. The consumer references this name in its workloads; read it back from the substrate output rather than restating it."
  type        = string
  default     = "nfs-rwx-storage"
}

variable "rwx_chart_version" {
  description = "Pinned Helm chart version for the NFS provisioner. Empty installs the latest available."
  type        = string
  default     = "0.11.0"
}

variable "rwx_is_default_class" {
  description = "Mark the RWX StorageClass as the cluster default."
  type        = bool
  default     = false
}

variable "rwx_manage_provisioner_chart" {
  description = "Install/manage the NFS provisioner Helm release. Set false to consume a pre-installed provisioner and manage only the StorageClass (clean StorageClass-only import)."
  type        = bool
  default     = true
}

variable "rwx_storage_provisioner" {
  description = "The provisioner field on the RWX StorageClass (must match the installed provisioner)."
  type        = string
  default     = "openebs.io/nfsrwx"
}

variable "rwx_allow_volume_expansion" {
  description = "Whether PVCs bound to the RWX StorageClass may be expanded (match the live class when importing)."
  type        = bool
  default     = true
}

variable "rwx_recovery_window_days" {
  description = "Scheduled snapshots of the RWX claims are not available on DigitalOcean: setting this to anything but null is refused at plan, naming why. It exists so the same tfvars key is understood on every cloud and a deployment can never believe it is protected here."
  type        = number
  default     = null
}

# ---------------------------------------------------------------------------
# Workload namespaces (modules/cluster-addons/workload-namespaces)
# ---------------------------------------------------------------------------

variable "workload_namespaces" {
  description = <<-EOT
    The roster of namespaces to ensure exist on the (created or consumed)
    cluster, by full name. REQUIRED, no default: which namespaces a deployment
    runs in is a fact the consumer derives from what it deploys — the substrate
    does not know it. Each name is a DNS-1123 label. Ignored when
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
# enable_identity_realm.
# ---------------------------------------------------------------------------

variable "realm_name" {
  description = "The single Keycloak realm this stack owns (e.g. \"acme-prod\"). Never \"master\". Required when enable_identity_realm."
  type        = string
  default     = ""

  validation {
    condition     = var.realm_name != "master"
    error_message = "realm_name must not be \"master\"."
  }
}

variable "realm_display_name" {
  description = "Human-readable realm display name shown on login screens."
  type        = string
  default     = ""
}

variable "realm_clients" {
  description = <<-EOT
    OpenID clients to create in the realm, keyed by a stable id. Each client:
      - client_id                : the OIDC client_id
      - access_type              : one of CONFIDENTIAL | PUBLIC | BEARER-ONLY
      - standard_flow_enabled    : enable the authorization-code flow
      - service_accounts_enabled : enable the client-credentials grant (CONFIDENTIAL only)
      - valid_redirect_uris      : allowed redirect URIs
      - web_origins              : allowed CORS web origins
      - name                     : optional human-readable name
  EOT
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
  description = <<-EOT
    Per-client user-attribute → token-claim protocol mappers, keyed by a stable
    id. Each mapper references a key in var.realm_clients via its `client` field.
  EOT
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
      - object_buckets   : map(stable id => { name, acl?, versioning?, recovery_window_days?, cors_rules? })
      - managed_databases: map(stable id => { database, owner? })  (on the resolved cluster)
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
        for r in values(e.dns_records) :
        contains(["A", "AAAA", "CNAME", "TXT", "MX", "NS", "SRV", "CAA", "SOA"], r.type)
      ])
    ])
    error_message = "Each extension dns_records type must be one of A, AAAA, CNAME, TXT, MX, NS, SRV, CAA, SOA."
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

variable "deployer_deployment_name" {
  description = <<-EOT
    The deployment this identity belongs to. It names the cluster-scoped objects
    (unique per deployment on a shared cluster) and labels the namespaces.
    Required when enable_deployer_identity = true. This stack names every
    resource explicitly rather than deriving them all from one deployment name,
    so the deployer carries its own.
  EOT
  type        = string
  default     = ""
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

variable "postgres_sslmode" {
  description = "How the SQL steps check the database server: require (default, certificate not checked), verify-ca or verify-full (the CA is read from DigitalOcean)."
  type        = string
  default     = "require"
  nullable    = false

  validation {
    condition     = contains(["require", "verify-ca", "verify-full"], var.postgres_sslmode)
    error_message = "postgres_sslmode must be require, verify-ca or verify-full."
  }
}
