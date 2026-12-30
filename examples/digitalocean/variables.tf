# Pass-through variables for the DigitalOcean substrate example root. Each maps
# directly onto a stack input; see ../../stacks/digitalocean/xema-substrate for
# the full descriptions.
#
# Defaults mirror the stack's defaults so this root works in BOTH modes:
#   - greenfield (terraform.tfvars.example): create cluster + DB + DNS + addons + realm.
#   - consume    (consume.tfvars.example):   disable cloud infra, consume an existing
#                                            cluster by name + an existing DB cluster id.

# --- enable / disable toggles (all default true = greenfield) ---

variable "enable_cluster" {
  description = "Create the DOKS cluster. false ⇒ consume an existing one (read by cluster_name)."
  type        = bool
  default     = true
}

variable "enable_managed_postgres" {
  description = "Create the managed Postgres cluster. false ⇒ extension DBs target existing_database_cluster_id."
  type        = bool
  default     = true
}

variable "enable_dns" {
  description = "Manage the DNS zone + records. false ⇒ DNS owned elsewhere."
  type        = bool
  default     = true
}

variable "enable_rwx_storage" {
  description = "Install the RWX StorageClass + NFS provisioner on the (created or consumed) cluster."
  type        = bool
  default     = true
}

variable "enable_workload_namespaces" {
  description = "Ensure the workload namespaces exist on the (created or consumed) cluster."
  type        = bool
  default     = true
}

variable "enable_identity_realm" {
  description = "Manage the Keycloak realm (realm + clients + roles + mappers)."
  type        = bool
  default     = true
}

variable "existing_database_cluster_id" {
  description = "Provider id of an existing managed-Postgres cluster to host extension databases when enable_managed_postgres = false."
  type        = string
  default     = ""
}

variable "do_token" {
  description = "DigitalOcean API token."
  type        = string
  sensitive   = true
}

variable "do_spaces_access_id" {
  description = "DigitalOcean Spaces access key id (S3-compatible)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "do_spaces_secret_key" {
  description = "DigitalOcean Spaces secret key (S3-compatible)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "keycloak_url" {
  description = "Base URL of the Keycloak server. Required only when enable_identity_realm."
  type        = string
  default     = ""
}

variable "keycloak_client_id" {
  description = "Keycloak admin client id for the client-credentials grant. Required only when enable_identity_realm."
  type        = string
  default     = ""
}

variable "keycloak_client_secret" {
  description = "Keycloak admin client secret for the client-credentials grant. Required only when enable_identity_realm."
  type        = string
  sensitive   = true
  default     = ""
}

variable "keycloak_admin_realm" {
  description = "Realm the admin client authenticates against."
  type        = string
  default     = "master"
}

variable "region" {
  description = "DigitalOcean region slug."
  type        = string
}

variable "tags" {
  description = "Tags applied to the cluster and database."
  type        = map(string)
  default     = {}
}

variable "cluster_name" {
  description = "DOKS cluster name. Used to CREATE (enable_cluster) or READ an existing cluster (consume mode)."
  type        = string
  default     = ""
}

variable "kubernetes_version" {
  description = "DOKS control-plane version slug prefix (e.g. \"1.36.\"). Used only when creating the cluster."
  type        = string
  default     = "1.36."
}

variable "node_pools" {
  description = "Node pools keyed by a stable pool id."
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
  description = "Existing VPC uuid for the cluster and database. Empty lets DO pick the region default VPC."
  type        = string
  default     = ""
}

variable "postgres_name" {
  description = "Managed Postgres cluster name (created cluster only)."
  type        = string
  default     = ""
}

variable "postgres_engine_version" {
  description = "Major Postgres version (e.g. \"16\") (created cluster only)."
  type        = string
  default     = ""
}

variable "postgres_size" {
  description = "DO managed-database size slug (created cluster only)."
  type        = string
  default     = ""
}

variable "api_allowed_addresses" {
  description = "Your own public address and your pipeline runner's, as CIDR ranges, that may reach the Kubernetes API. Required, so that nothing is open unless you write it: DigitalOcean reads an empty list as no firewall, and the API then accepts connections from every address (a credential is still needed; the plan warns). A range shorter than /8, 0.0.0.0/0 included, is refused, so [] is how you write \"open\"."
  type        = set(string)
}

variable "postgres_allowed_addresses" {
  description = "Your own public address and your pipeline runner's that may reach the database, next to the cluster; [] admits the cluster only. Required, so that nothing is open unless you write it: DigitalOcean reads a database without a firewall as open to every address, and null is how you write that (the plan warns). A range shorter than /8, 0.0.0.0/0 included, is refused. DigitalOcean takes no IPv6 address as a database source. null also where this root creates no database (enable_managed_postgres = false)."
  type        = list(string)
}

variable "platform_databases" {
  description = "Logical databases to ensure on the created cluster, verbatim. Required — derive it from what you deploy; [] when consuming a shared cluster."
  type        = set(string)
}

variable "workload_namespaces" {
  description = "Namespaces to ensure exist, by full name. Required — derive it from what you deploy."
  type        = set(string)
}

variable "postgres_roles" {
  description = "Base set of logical roles to ensure exist."
  type        = set(string)
  default     = []
}

variable "dns_domain" {
  description = "Managed DNS zone apex (used only when enable_dns)."
  type        = string
  default     = ""
}

variable "dns_records" {
  description = "Base DNS records keyed by a stable id."
  type = map(object({
    name  = string
    type  = optional(string, "A")
    value = string
    ttl   = optional(number, 300)
  }))
  default = {}
}

variable "realm_name" {
  description = "The single Keycloak realm this deployment owns. Never \"master\". Required when enable_identity_realm."
  type        = string
  default     = ""

  validation {
    condition     = var.realm_name != "master"
    error_message = "realm_name must not be \"master\"."
  }
}

variable "realm_display_name" {
  description = "Human-readable realm display name."
  type        = string
  default     = ""
}

variable "realm_clients" {
  description = "OpenID clients to create in the realm, keyed by a stable id."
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
  description = "Per-client user-attribute → token-claim protocol mappers, keyed by a stable id."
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

variable "extensions" {
  description = "Dedicated out-of-cluster substrate claimed by extensions, keyed by extension id. See docs/extensions.md."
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
}

# --- object storage and SQL tenancy (all off by default) ---

variable "deployment_name" {
  description = "Name of the installation. When set, cluster_name and postgres_name default from it; required for create_vpc and buckets."
  type        = string
  default     = ""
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

variable "postgres_sql_tenancy" {
  description = "Create databases and roles over SQL (modules/postgres-tenancy, needs psql) instead of through the DigitalOcean API. On an existing cluster this DELETES its databases and users unless they are first taken out of state: see the stack README."
  type        = bool
  default     = false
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

variable "postgres_ownership_marker" {
  description = "The installation's ownership marker on every role, required with postgres_sql_tenancy."
  type        = string
  default     = null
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

variable "postgres_extension_template" {
  description = "Extension template database `{ name, extensions }`; null creates none."
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null
}

# --- shared storage ---

variable "rwx_storage_class_name" {
  description = "Name of the ReadWriteMany StorageClass to create. The consumer references this name in its workloads; read it back from the substrate output rather than restating it."
  type        = string
  default     = "nfs-rwx-storage"
}

variable "rwx_is_default_class" {
  description = "Mark the RWX StorageClass as the cluster default."
  type        = bool
  default     = false
}
