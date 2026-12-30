# The inputs shared with stacks/digitalocean/xema-substrate keep the same names
# and meaning: a caller changes the stack source and the size names.

variable "upcloud_token" {
  description = "UpCloud API token. Empty reads the provider's environment variables."
  type        = string
  default     = ""
  sensitive   = true
}

variable "deployment_name" {
  description = "Name of the installation; every resource name is derived from it."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.deployment_name))
    error_message = "deployment_name must be 3-32 lowercase letters, digits or hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "region" {
  description = "UpCloud zone of the network, cluster and database (e.g. \"de-fra1\")."
  type        = string
}

variable "object_storage_region" {
  description = "Object storage region, not always the zone's (a New York zone uses \"us-1\"). Required when buckets are declared."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Labels applied to created resources."
  type        = map(string)
  default     = {}
}

variable "network_cidr" {
  description = "IPv4 range of the private network."
  type        = string
  default     = "10.0.0.0/24"
}

variable "private_nodes" {
  description = "Nodes without public addresses, behind a NAT gateway (billed)."
  type        = bool
  default     = false
}

# ── cluster ────────────────────────────────────────────────────────────────

variable "kubernetes_version" {
  description = "Control-plane minor version (e.g. \"1.34\")."
  type        = string
}

variable "control_plane_plan" {
  description = "Control-plane plan name (`upctl kubernetes plans`); use a production plan."
  type        = string
}

variable "node_pools" {
  description = "Node pools as in the cluster contract (docs/CONTRACTS.md); UpCloud has no node autoscaler."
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
}

variable "running" {
  description = "False sets every node group to 0 nodes. The database, disks and files are never touched."
  type        = bool
  default     = true
}

variable "api_allowed_addresses" {
  description = "Addresses or CIDR ranges allowed to reach the Kubernetes API. Required: UpCloud reads an empty list as no address at all, and this stack refuses it; a range shorter than /8, 0.0.0.0/0 included, is refused, so this API cannot be opened to every address."
  type        = set(string)
}

variable "cluster_endpoint" {
  description = "Kubernetes API server URL, for the deployer kubeconfig. Not a secret; filled after the cluster exists. Empty gives no kubeconfig."
  type        = string
  default     = ""
}

variable "cluster_ca_certificate_b64" {
  description = "Base64 cluster CA certificate, with cluster_endpoint."
  type        = string
  default     = ""
}

# ── database ───────────────────────────────────────────────────────────────

variable "postgres_engine_version" {
  description = "Major Postgres version, 16 or newer."
  type        = string
}

variable "postgres_size" {
  description = "Compute plan of the database."
  type        = string
}

variable "postgres_node_count" {
  description = "Database node count."
  type        = number
  default     = 1
}

variable "postgres_storage_gib" {
  description = "Database storage per node in GiB."
  type        = number
}

variable "postgres_allowed_addresses" {
  description = "Public addresses allowed to reach the database, for the machine that runs the SQL steps. Empty (default) keeps it private, reachable from the private network only; a range shorter than /8, 0.0.0.0/0 included, is refused, so it cannot be opened to every address."
  type        = list(string)
  default     = []
}

variable "postgres_termination_protection" {
  description = "Refuse deletion of the database until turned off. Deleting it erases its backups too."
  type        = bool
  default     = true
}

variable "platform_databases" {
  description = "Logical databases to ensure, by name, used verbatim. REQUIRED, no default."
  type        = set(string)
}

variable "postgres_roles" {
  description = "Login roles to ensure."
  type        = set(string)
  default     = []
}

variable "postgres_database_owners" {
  description = "The role that owns each database, as `database => role`."
  type        = map(string)
  default     = {}
}

variable "postgres_connect_grants" {
  description = "Which roles reach which databases, as `role => set(database)`. Null (default) gives each role the databases it owns."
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

variable "postgres_scoped_pool_admin" {
  description = "The scoped database-pool admin `{ database, connection_limit }` of one of `platform_databases` (modules/postgres-tenancy). Null (default) creates none."
  type = object({
    database         = string
    connection_limit = optional(number, 5)
  })
  default = null
}

variable "postgres_scoped_pool_admin_password" {
  description = "The pool admin's password, generated by the calling root; required with postgres_scoped_pool_admin."
  type        = string
  sensitive   = true
  default     = null
}

variable "postgres_ownership_marker" {
  description = "The installation's ownership marker on every role (`xema-deploy:managed deployment=<name>`), required with roles or databases."
  type        = string
  default     = null
}

variable "postgres_extension_template" {
  description = "Extension template database `{ name, extensions }`. Null creates none."
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null
}

# ── object storage ─────────────────────────────────────────────────────────

variable "buckets" {
  description = "Logical bucket names; each becomes `<deployment_name>-<name>`."
  type        = set(string)
  default     = []
}

# ── in-cluster ─────────────────────────────────────────────────────────────

variable "enable_rwx_storage" {
  description = "Install the ReadWriteMany StorageClass and its provisioner (rwx_backend). With rwx_backend = \"file_storage\", turning this off DELETES the File Storage and every file on it."
  type        = bool
  default     = true
}

variable "rwx_storage_class_name" {
  description = "Name of the ReadWriteMany StorageClass."
  type        = string
  default     = "nfs-rwx-storage"
}

variable "rwx_backend" {
  description = "Where shared files are kept: block_volume (an NFS server pod per claim, on block volumes) or file_storage (UpCloud File Storage, mounted through csi-driver-nfs). Choose at the first install: no change moves a file, and changing away from file_storage DELETES the File Storage with every file."
  type        = string
  default     = "block_volume"

  validation {
    condition     = contains(["block_volume", "file_storage"], var.rwx_backend)
    error_message = "rwx_backend must be block_volume or file_storage."
  }
}

variable "rwx_file_storage_size_gib" {
  description = "Size of the File Storage of rwx_backend = \"file_storage\". It grows in place and never shrinks."
  type        = number
  default     = 250

  validation {
    condition     = var.rwx_file_storage_size_gib >= 250 && var.rwx_file_storage_size_gib <= 25000
    error_message = "rwx_file_storage_size_gib must be 250 to 25000: UpCloud's range."
  }
}

variable "rwx_chart_version" {
  description = "Helm chart version of the NFS provisioner of rwx_backend = \"block_volume\". Empty installs the latest."
  type        = string
  default     = "0.11.0"
}

variable "rwx_file_storage_chart_version" {
  description = "Helm chart version of csi-driver-nfs, for rwx_backend = \"file_storage\"."
  type        = string
  default     = "4.13.6"
  nullable    = false

  # Empty would install the latest, from a branch that moves.
  validation {
    condition     = trimspace(var.rwx_file_storage_chart_version) != ""
    error_message = "rwx_file_storage_chart_version must name a chart version."
  }
}

variable "enable_workload_namespaces" {
  description = "Ensure the workload namespaces exist."
  type        = bool
  default     = true
}

variable "workload_namespaces" {
  description = "Namespaces to ensure, by full name. REQUIRED, no default."
  type        = set(string)
}

variable "enable_deployer_identity" {
  description = "Create the least-privileged ServiceAccount a pipeline deploys with."
  type        = bool
  default     = false
}

variable "deployer_namespace" {
  description = "Namespace of the deployer ServiceAccount. Required with enable_deployer_identity."
  type        = string
  default     = ""
}

variable "deployer_additional_namespaces" {
  description = "Further namespaces the deployer may manage."
  type        = set(string)
  default     = []
}

variable "deployer_service_account_name" {
  description = "Name of the deployer ServiceAccount."
  type        = string
  default     = "github-deployer"
}

variable "deployer_manage_namespaces" {
  description = "Let the deployer create and delete namespaces."
  type        = bool
  default     = false
}

variable "deployer_context_name" {
  description = "Context name in the deployer kubeconfig."
  type        = string
  default     = ""
}

variable "postgres_sql_tls" {
  description = "How the SQL steps check the server: `sslmode` require (default, encrypted, certificate not checked), verify-ca or verify-full; `ca_file` is the path of the CA certificate (PEM) on the applying machine, required for the verify modes. UpCloud publishes it through its database certificate API, not the Terraform provider."
  type = object({
    sslmode = optional(string, "require")
    ca_file = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["require", "verify-ca", "verify-full"], var.postgres_sql_tls.sslmode)
    error_message = "postgres_sql_tls.sslmode must be require, verify-ca or verify-full."
  }
  validation {
    condition     = var.postgres_sql_tls.sslmode == "require" || try(length(trimspace(var.postgres_sql_tls.ca_file)) > 0, false)
    error_message = "postgres_sql_tls: verify-ca and verify-full need ca_file, the path of the database CA certificate (PEM) on the applying machine."
  }
  validation {
    condition     = var.postgres_sql_tls.sslmode != "require" || var.postgres_sql_tls.ca_file == null
    error_message = "postgres_sql_tls: `require` does not promise to check a certificate, so a wrong ca_file goes unnoticed. Set sslmode = \"verify-full\" (or \"verify-ca\") to check the server against it, or remove ca_file."
  }
}
