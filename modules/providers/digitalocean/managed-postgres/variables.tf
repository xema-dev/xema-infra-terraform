variable "name" {
  description = "Database cluster name."
  type        = string
}

variable "region" {
  description = "DigitalOcean region slug (e.g. \"fra1\")."
  type        = string
}

variable "engine_version" {
  description = "Major Postgres version (e.g. \"16\"). Maps to digitalocean_database_cluster.version."
  type        = string
}

variable "size" {
  description = "DO managed-database size slug (e.g. \"db-s-1vcpu-2gb\")."
  type        = string
}

variable "node_count" {
  description = "Node count (1 = single node, 2+ = primary plus standby replicas)."
  type        = number
  default     = 1

  validation {
    condition     = var.node_count >= 1
    error_message = "node_count must be >= 1."
  }
}

variable "vpc_id" {
  description = "Existing VPC uuid to attach the cluster to for private networking. Empty string lets DO pick the region default VPC."
  type        = string
  default     = ""
}

variable "databases" {
  description = "Logical databases to ensure exist on the cluster."
  type        = set(string)
  default     = []
}

variable "roles" {
  description = "Logical roles/users to ensure exist on the cluster."
  type        = set(string)
  default     = []
}

variable "storage_size_mib" {
  description = "Storage in MiB. Null (default) keeps the storage of the size."
  type        = number
  default     = null
}

variable "trusted_sources" {
  description = "Sources allowed to connect (`digitalocean_database_firewall` rules; type ip_addr, k8s, droplet, tag or app). Empty (default) creates no firewall. Once a firewall exists, every source that must connect has to be listed."
  type = list(object({
    type  = string
    value = string
  }))
  default = []

  validation {
    condition     = alltrue([for r in var.trusted_sources : !can(regex("/0*[0-7]$", trimspace(r.value)))])
    error_message = "trusted_sources must not contain a range shorter than /8: a few such ranges together open the database to the whole internet."
  }

  validation {
    condition     = alltrue([for r in var.trusted_sources : r.type != "ip_addr" || !strcontains(r.value, ":")])
    error_message = "trusted_sources: DigitalOcean takes no IPv6 address as a database source (the stack input is postgres_allowed_addresses)."
  }
}

variable "tenancy" {
  description = <<-EOT
    Null (default): databases and roles are created through the DigitalOcean API.
    Set: they are created over SQL by modules/postgres-tenancy instead, with
    ownership, grants and an extension template. The root then configures the
    cyrilgdn/postgresql provider (outputs sql_host, sql_port,
    administrator_login, administrator_password; database "defaultdb"), and the
    machine that applies needs `psql` and a route to `sql_host`.
    Setting it on an existing cluster is refused while its databases are in state; with only those out, it DELETES its users unless you
    first take them out of state: see the module README.
  EOT
  type = object({
    ownership_marker = optional(string)
    database_owners  = optional(map(string), {})
    connect_grants   = optional(map(set(string)), {})
    role_options = optional(map(object({
      create_database  = optional(bool, false)
      create_role      = optional(bool, false)
      connection_limit = optional(number, -1)
    })), {})
    extension_template = optional(object({
      name       = string
      extensions = optional(set(string), [])
    }))
    public_sql = optional(bool, false)
  })
  default = null
}

variable "tags" {
  description = "Tags applied to the cluster. Rendered to DO's flat tag list as \"key:value\"."
  type        = map(string)
  default     = {}
}

variable "sql_sslmode" {
  description = "How the SQL steps check the server: require (default, encrypted, certificate not checked), verify-ca or verify-full. The verify modes read the cluster's CA and write it under the root's .terraform directory."
  type        = string
  default     = "require"
  nullable    = false

  validation {
    condition     = contains(["require", "verify-ca", "verify-full"], var.sql_sslmode)
    error_message = "sql_sslmode must be require, verify-ca or verify-full."
  }
}
