variable "name" {
  description = "Flexible Server name (3-63 chars, lowercase letters, digits, hyphens; globally unique as <name>.postgres.database.azure.com). Also the stem of the created resource group (\"<name>-rg\") when none is supplied."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,61}[a-z0-9]$", var.name))
    error_message = "name must be 3-63 chars of lowercase letters, digits and hyphens, starting with a letter and ending alphanumeric."
  }
}

variable "region" {
  description = "Azure location (e.g. \"westeurope\")."
  type        = string
}

variable "engine_version" {
  description = "Major Postgres version (e.g. \"16\"). Maps to azurerm_postgresql_flexible_server.version."
  type        = string
}

variable "size" {
  description = "Flexible Server SKU name (e.g. \"B_Standard_B2s\", \"GP_Standard_D2ds_v5\")."
  type        = string
}

variable "node_count" {
  description = "1 = single zone; 2 = zone-redundant high availability with one standby. Azure has no N-replica flexible server, so nothing else is accepted."
  type        = number
  default     = 1

  validation {
    condition     = contains([1, 2], var.node_count)
    error_message = "node_count must be 1 (single) or 2 (zone-redundant HA)."
  }
}

variable "vpc_id" {
  description = "Virtual network id to link the private DNS zone to (the network the clients live in). Required when network_access = \"private\"; ignored otherwise."
  type        = string
  default     = ""
}

variable "network_access" {
  description = "How the server is reached: \"private\" (VNet-injected via delegated_subnet_id + a private DNS zone; no public endpoint), \"private_endpoint\" (no public endpoint and no VNet injection; reached through a private endpoint composed by the caller, in a subnet that needs no delegation) or \"public\" (public endpoint restricted to public_firewall_rules)."
  type        = string
  default     = "private"

  validation {
    condition     = contains(["private", "private_endpoint", "public"], var.network_access)
    error_message = "network_access must be one of private, private_endpoint, public."
  }
}

variable "delegated_subnet_id" {
  description = "Id of a subnet delegated to Microsoft.DBforPostgreSQL/flexibleServers (providers/azure/cluster exposes one as delegated_subnet_id). Required when network_access = \"private\"."
  type        = string
  default     = ""
}

variable "private_dns_zone_name" {
  description = "Name of the private DNS zone created for a private server. Must end in \".postgres.database.azure.com\". Empty derives \"<name>.private.postgres.database.azure.com\"."
  type        = string
  default     = ""

  validation {
    condition     = var.private_dns_zone_name == "" || endswith(var.private_dns_zone_name, ".postgres.database.azure.com")
    error_message = "private_dns_zone_name must end in .postgres.database.azure.com."
  }
}

variable "private_dns_zone_id" {
  description = "Id of an EXISTING private DNS zone for a private server, owned outside this module (e.g. by an enterprise landing zone's central DNS). Set, this module creates no zone and no VNet link — resolution is the zone owner's. Empty (default) creates the zone and links it to vpc_id."
  type        = string
  default     = ""
}

variable "public_firewall_rules" {
  description = "Firewall rules for a PUBLIC server, keyed by a stable id: { start_ip_address, end_ip_address }. Ignored when network_access is \"private\" or \"private_endpoint\": no rule is created. An empty map on a public server means nobody can connect. A rule may cover no more than a /8 (16777216 addresses), and 0.0.0.0-0.0.0.0, which Azure reads as \"every Azure service of every customer\", is refused. Both are refused on every server, a private one too: the same value would open the database the day the server is made public."
  type = map(object({
    start_ip_address = string
    end_ip_address   = string
  }))
  default = {}

  # The one copy of the rule: the Azure substrate stack's input passes through here.
  validation {
    condition = alltrue([for r in values(var.public_firewall_rules) : try(
      can(cidrnetmask("${r.start_ip_address}/32")) && can(cidrnetmask("${r.end_ip_address}/32")) &&
      sum([for i, octet in split(".", r.end_ip_address) : tonumber(octet) * pow(256, 3 - i)]) -
      sum([for i, octet in split(".", r.start_ip_address) : tonumber(octet) * pow(256, 3 - i)]) >= 0 &&
      sum([for i, octet in split(".", r.end_ip_address) : tonumber(octet) * pow(256, 3 - i)]) -
      sum([for i, octet in split(".", r.start_ip_address) : tonumber(octet) * pow(256, 3 - i)]) < pow(2, 24),
    false)])
    error_message = "public_firewall_rules (the stack input postgres_public_firewall_rules) entries must be IPv4 ranges, the end not below the start, no wider than /8: a few wider ones together open the database to the whole internet."
  }

  validation {
    condition = alltrue([for r in values(var.public_firewall_rules) : try(
    sum([for octet in concat(split(".", r.start_ip_address), split(".", r.end_ip_address)) : tonumber(octet)]) > 0, false)])
    error_message = "public_firewall_rules (the stack input postgres_public_firewall_rules) must not contain 0.0.0.0-0.0.0.0: Azure reads it as \"allow Azure services\", which admits every Azure customer."
  }
}

variable "storage_mb" {
  description = "Storage in MB when the server is CREATED (Azure accepts fixed steps: 32768, 65536, 131072, …). Changing it later does nothing; see README § Storage."
  type        = number
  default     = 32768
}

variable "auto_grow_enabled" {
  description = "Let Azure grow storage automatically when it fills."
  type        = bool
  default     = true
}

variable "backup_retention_days" {
  description = "Backup retention in days (7-35)."
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_days >= 7 && var.backup_retention_days <= 35
    error_message = "backup_retention_days must be between 7 and 35."
  }
}

variable "geo_redundant_backup_enabled" {
  description = "Replicate backups to the paired region. Immutable after create."
  type        = bool
  default     = false
}

variable "zone" {
  description = "Availability zone for the primary (\"1\", \"2\", \"3\"). Empty lets Azure choose; the chosen zone is then ignore_changes'd so it never forces a replacement."
  type        = string
  default     = ""

  validation {
    condition     = contains(["", "1", "2", "3"], var.zone)
    error_message = "zone must be one of 1, 2, 3, or empty."
  }
}

variable "administrator_login" {
  description = "Server administrator login. Not a Postgres superuser on Azure — the postgresql provider must be configured with superuser = false."
  type        = string
  default     = "pgadmin"
}

variable "generate_administrator_password" {
  description = "Generate the administrator password with random_password (exposed as the sensitive administrator_password output and inside uri). Set false to supply administrator_password yourself. A boolean rather than \"empty means generate\" so a caller may pass a password that is itself unknown until apply."
  type        = bool
  default     = true
}

variable "administrator_password" {
  description = "Server administrator password, used when generate_administrator_password = false. Supply via TF_VAR_*, never committed."
  type        = string
  default     = ""
  sensitive   = true
}

variable "databases" {
  description = "Logical databases to ensure exist on the server."
  type        = set(string)
  default     = []
}

variable "database_owners" {
  description = "The role that OWNS each database, as `database => role` (both must be in `databases` / `roles`). The owner is granted CREATE in schema `public`, which no other role gets — so the role an application migrates as must own its database. A database absent from the map is owned by the administrator."
  type        = map(string)
  default     = {}
}

variable "connect_grants" {
  description = "Which roles may reach which databases, as `role => set(database)` (modules/postgres-tenancy § connect_grants): CONNECT, TEMPORARY, CREATE on one a role owns (database_owners), CONNECT on any other. A role absent from the map reaches nothing: BREAKING since v0.36.0, when every role used to get CONNECT on every database. To keep that, pass `{ for role in var.roles : role => var.databases }` (this module's own `roles` and `databases` values)."
  type        = map(set(string))
  default     = {}
}

variable "roles" {
  description = "Logical login roles to ensure exist on the server, created through the cyrilgdn/postgresql provider (modules/postgres-tenancy). Which database each role reaches is `connect_grants`; CONNECT is revoked from PUBLIC on each database."
  type        = set(string)
  default     = []
}

variable "role_options" {
  description = "Optional per-role settings keyed by role name: create_database (CREATEDB), create_role (CREATEROLE), connection_limit (-1 = unlimited). A role absent from this map gets the defaults."
  type = map(object({
    create_database  = optional(bool, false)
    create_role      = optional(bool, false)
    connection_limit = optional(number, -1)
  }))
  default = {}
}

variable "ownership_marker" {
  description = "The ownership marker every role in var.roles carries as its comment (`xema-deploy:managed deployment=<installation>`), passed to modules/postgres-tenancy, which requires it whenever roles or databases are set. Emitted by the deployment engine; never built here."
  type        = string
  default     = null
}

variable "role_ownership" {
  description = "Whose roles var.roles are, passed to modules/postgres-tenancy. \"installation\" (default): the roles belong to one Xema installation and ownership_marker is required. \"unowned\": they belong to no installation (a shared server's non-Xema tenant); ownership_marker must be null and no role is stamped (psql still runs, to pin the provider's sessions in each database). Unowned roles are never adopted by any installation (`xema installation import` refuses them as foreign)."
  type        = string
  default     = "installation"

  validation {
    condition     = contains(["installation", "unowned"], var.role_ownership)
    error_message = "role_ownership must be \"installation\" or \"unowned\"."
  }
}

variable "scoped_pool_admin" {
  description = "The org-database-pool scoped plane's pool admin `<database>_pool_admin` and its database's fence, passed to modules/postgres-tenancy (its README says what is created). `database` must be one of `databases` with an owner in `database_owners`; `connection_limit` defaults to 5. Needs engine_version >= \"16\" (refused at plan below it). Null (default): nothing is created."
  type = object({
    database         = string
    connection_limit = optional(number, 5)
  })
  default = null
}

variable "scoped_pool_admin_password" {
  description = "The pool admin's password, minted by the deployment's secrets phase (deploy-secrets group postgres-pool-admin) or, under OpenBao custody, generated by the calling root. Required with scoped_pool_admin; set without it, a warning and nothing created. Never generated here."
  type        = string
  sensitive   = true
  default     = null
}

variable "pooler_auth" {
  description = "The pooler auth objects of the databases, passed to modules/postgres-tenancy (its variables.tf says what the object carries and what is created). Null (default): nothing is created."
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

variable "pooler_auth_password" {
  description = "The pooler auth_user's password, minted by the deployment's secrets phase or, under OpenBao custody, generated by the calling root. Required with pooler_auth. Never generated here."
  type        = string
  sensitive   = true
  default     = null
}

variable "pooler_auth_grants" {
  description = "The grants of the deployment's own login creators on the pooler auth database, passed to modules/postgres-tenancy (its variables.tf says what the object carries). Null (default): nothing."
  type = object({
    owner    = string
    database = string
    sql      = string
  })
  default = null
}

variable "extension_template" {
  description = "The org database pool's extension template database, passed to modules/postgres-tenancy (its README says what is created): `{ name, extensions }`, the name being `<application role>_extension_template`. Null (default): nothing is created."
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null
}

variable "sql_host" {
  description = "The host the postgresql provider of the root connects to, which modules/postgres-tenancy's psql steps connect to as administrator_login. Empty means the server's FQDN."
  type        = string
  default     = ""
}

variable "extensions" {
  description = "PostgreSQL extensions to allow-list on the server (the azure.extensions server parameter, which CREATE EXTENSION is refused without). Lowercase identifiers; the parameter is written as the sorted, distinct, comma-joined list. Empty (default) writes no parameter and leaves Azure's own default untouched."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.extensions : can(regex("^[a-z][a-z0-9_-]*$", e))])
    error_message = "extensions entries must be lowercase identifiers matching ^[a-z][a-z0-9_-]*$ (e.g. \"pg_trgm\", \"uuid-ossp\")."
  }
}

variable "parameters" {
  description = "PostgreSQL server parameters to set, name to value (e.g. { max_connections = \"429\" }). Empty (default) sets none and keeps Azure's defaults. A static parameter such as max_connections restarts the server when it changes. azure.extensions is refused here: var.extensions owns it."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for name in keys(var.parameters) : can(regex("^[a-z][a-z0-9_.]*$", name))])
    error_message = "parameters names must be lowercase server parameter names matching ^[a-z][a-z0-9_.]*$."
  }

  validation {
    condition     = !contains(keys(var.parameters), "azure.extensions")
    error_message = "azure.extensions is set through extensions, not parameters."
  }
}

variable "resource_group_name" {
  description = "Existing resource group to create the server in. Empty string creates a dedicated resource group named \"<name>-rg\"."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to every created resource."
  type        = map(string)
  default     = {}
}
