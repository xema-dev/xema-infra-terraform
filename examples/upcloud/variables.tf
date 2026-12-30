# Pass-through variables of the UpCloud substrate example root; every other stack
# input keeps its default (stacks/upcloud/xema-substrate/variables.tf).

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
  description = "Your own public address and your pipeline runner's, as CIDR ranges, that may reach the Kubernetes API. Required and never empty: the stack refuses an empty list and a range shorter than /8, 0.0.0.0/0 included."
  type        = set(string)
}

variable "postgres_allowed_addresses" {
  description = "Your own public address and your runner's, when the machine that applies is outside the private network (the SQL steps connect from it). Required: [] keeps the database private. A range shorter than /8, 0.0.0.0/0 included, is refused."
  type        = list(string)
}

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

variable "postgres_ownership_marker" {
  description = "The installation's ownership marker on every role (`xema-deploy:managed deployment=<name>`), required with roles or databases."
  type        = string
  default     = null
}

variable "buckets" {
  description = "Logical bucket names; each becomes `<deployment_name>-<name>`."
  type        = set(string)
  default     = []
}

variable "enable_rwx_storage" {
  description = "Install the ReadWriteMany StorageClass and its provisioner (rwx_backend). With rwx_backend = \"file_storage\", turning this off DELETES the File Storage and every file on it."
  type        = bool
  default     = true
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

variable "workload_namespaces" {
  description = "Namespaces to ensure, by full name. REQUIRED, no default."
  type        = set(string)
}
