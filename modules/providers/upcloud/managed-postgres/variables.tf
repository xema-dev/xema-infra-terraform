variable "name" {
  description = "Database service name, also the prefix of its hostname."
  type        = string
}

variable "region" {
  description = "UpCloud zone (e.g. \"de-fra1\")."
  type        = string
}

variable "engine_version" {
  description = "Major Postgres version, 16 or newer."
  type        = string

  validation {
    condition     = can(tonumber(var.engine_version)) ? tonumber(var.engine_version) >= 16 : false
    error_message = "engine_version must be a major version of 16 or newer."
  }
}

variable "size" {
  description = "Compute plan of the database (`plan_compute`, e.g. \"rdb.standard.2CPU-8GB\")."
  type        = string
}

variable "node_count" {
  description = "Node count (1 = single node)."
  type        = number
  default     = 1

  validation {
    condition     = var.node_count >= 1
    error_message = "node_count must be >= 1."
  }
}

variable "storage_gib" {
  description = "Storage per node in GiB."
  type        = number
}

variable "backup_tier" {
  description = "Backup tier of the database plan (`plan_backups`)."
  type        = string
  default     = "regular"
}

variable "vpc_id" {
  description = "Private network uuid the database is attached to. Empty string attaches none."
  type        = string
  default     = ""
}

variable "private_cidrs" {
  description = "IPv4 ranges of the private network allowed to connect (the database's ip_filter applies to private connections too)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.private_cidrs : !can(regex("/0*[0-7]$", trimspace(a)))])
    error_message = "private_cidrs must not contain a range shorter than /8: the same filter admits public connections."
  }
}

variable "public_allowed_addresses" {
  description = "Public addresses or CIDR ranges allowed to connect, for example the machine that runs the SQL steps. Empty keeps the database private."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.public_allowed_addresses : !can(regex("/0*[0-7]$", trimspace(a)))])
    error_message = "public_allowed_addresses must not contain a range shorter than /8: a few such ranges together open the database to the whole internet."
  }
}

variable "termination_protection" {
  description = "Refuse deletion of the service until it is turned off. Deleting an UpCloud database erases its backups too."
  type        = bool
  default     = true
}

variable "databases" {
  description = "Logical databases to ensure exist on the server."
  type        = set(string)
  default     = []
}

variable "roles" {
  description = "Logical login roles to ensure exist on the server (modules/postgres-tenancy). Which database each reaches is `connect_grants`."
  type        = set(string)
  default     = []
}

variable "database_owners" {
  description = "The role that owns each database, as `database => role`."
  type        = map(string)
  default     = {}
}

variable "role_options" {
  description = "Per-role settings keyed by role name (modules/postgres-tenancy)."
  type = map(object({
    create_database  = optional(bool, false)
    create_role      = optional(bool, false)
    connection_limit = optional(number, -1)
  }))
  default = {}
}

variable "connect_grants" {
  description = "Which roles may reach which databases, as `role => set(database)`. A role absent from the map reaches nothing."
  type        = map(set(string))
  default     = {}
}

variable "ownership_marker" {
  description = "The ownership marker every role carries as its comment (modules/postgres-tenancy, required with roles or databases)."
  type        = string
  default     = null
}

variable "extension_template" {
  description = "Extension template database `{ name, extensions }` (modules/postgres-tenancy). Null creates none."
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null
}

variable "tags" {
  description = "Labels applied to the service."
  type        = map(string)
  default     = {}
}

variable "sql_tls" {
  description = "How the SQL steps check the server: `sslmode` require (default, encrypted, certificate not checked), verify-ca or verify-full; `ca_file` is the path of the CA certificate (PEM) on the applying machine, required for the verify modes. UpCloud publishes it through its database certificate API, not the Terraform provider."
  type = object({
    sslmode = optional(string, "require")
    ca_file = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = contains(["require", "verify-ca", "verify-full"], var.sql_tls.sslmode)
    error_message = "sql_tls.sslmode must be require, verify-ca or verify-full."
  }
  validation {
    condition     = var.sql_tls.sslmode == "require" || try(length(trimspace(var.sql_tls.ca_file)) > 0, false)
    error_message = "sql_tls: verify-ca and verify-full need ca_file, the path of the database CA certificate (PEM) on the applying machine."
  }
  validation {
    condition     = var.sql_tls.sslmode != "require" || var.sql_tls.ca_file == null
    error_message = "sql_tls: `require` does not promise to check a certificate, so a wrong ca_file goes unnoticed. Set sslmode = \"verify-full\" (or \"verify-ca\") to check the server against it, or remove ca_file."
  }
}

variable "scoped_pool_admin" {
  description = "The scoped database-pool admin (modules/postgres-tenancy § scoped_pool_admin). Null (default) creates none."
  type = object({
    database         = string
    connection_limit = optional(number, 5)
  })
  default = null
}

variable "scoped_pool_admin_password" {
  description = "The pool admin's password; required with scoped_pool_admin."
  type        = string
  sensitive   = true
  default     = null
}
