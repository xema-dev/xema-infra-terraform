variable "databases" {
  description = <<-EOT
    The databases to ensure, by full name. REQUIRED, no default: which databases
    a deployment needs is a fact the consumer derives from what it deploys — this
    module does not know it.

    Each is created if absent and ADOPTED by import if present, so pointing this
    at a server that already carries them is a clean import rather than a
    conflict.
  EOT
  type        = set(string)

  validation {
    condition     = alltrue([for name in var.databases : can(regex("^[a-z_][a-z0-9_]{0,62}$", name))])
    error_message = "Each database name must be lowercase alphanumerics and underscores, starting with a letter or underscore (1-63 chars) — the unquoted-identifier grammar, so nothing here needs quoting downstream."
  }
}

variable "connecting_role" {
  description = <<-EOT
    The role the root's postgresql provider connects as — its `username`. A
    NAME, not a credential. REQUIRED, no default: on PostgreSQL 16+ a
    non-superuser CREATEROLE identity cannot act as a role it created until it
    is granted that role, and this module grants each managed role to exactly
    this one (main.tf § postgresql_grant_role.connecting_role). The provider
    exposes no way to read the connected user back, so the root states it.
  EOT
  type        = string

  validation {
    condition     = length(trimspace(var.connecting_role)) > 0
    error_message = "connecting_role must name the role the postgresql provider connects as."
  }
}

variable "roles" {
  description = <<-EOT
    The login roles to ensure, by full name. Each gets a generated 32-character
    password, exposed through the `role_passwords` output for the consumer to
    route into its own secret store. REQUIRED, no default.

    Passwords are GENERATED rather than accepted: a password supplied as an
    input is a password that has been written somewhere before it reaches state.
  EOT
  type        = set(string)

  validation {
    condition     = alltrue([for name in var.roles : can(regex("^[a-z_][a-z0-9_]{0,62}$", name))])
    error_message = "Each role name must be lowercase alphanumerics and underscores, starting with a letter or underscore (1-63 chars)."
  }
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

variable "connect_grants" {
  description = <<-EOT
    Which roles may reach which databases, as `role => set(database)`. A role
    absent from the map reaches nothing — stated rather than defaulted, because
    "every role may reach every database" is exactly the posture the PUBLIC
    revoke ends.

    A role that OWNS the database it is granted gets `CONNECT, TEMPORARY,
    CREATE`; any other role gets `CONNECT`. That is not a convenience: this
    provider's grant is DECLARATIVE, so granting an owner CONNECT alone REVOKES
    its CREATE and TEMPORARY, and an owner that cannot CREATE on its own
    database cannot run a migration.
  EOT
  type        = map(set(string))
  default     = {}
}

variable "database_owners" {
  description = <<-EOT
    The role that OWNS each database, as `database => role`. A database absent
    from the map is left with whatever owner it has (the connecting admin, for
    one this module creates) — say who owns it when the application connects as
    a role that must run migrations. An owner is granted CREATE and USAGE on the
    database's `public` schema.
  EOT
  type        = map(string)
  default     = {}
}

variable "extensions" {
  description = <<-EOT
    The PostgreSQL extensions each database must carry, as
    `database => set(extension)`.

    THIS IS THE CREATE EXTENSION STEP, AND IT IS WHY THIS MODULE EXISTS. A
    trusted extension (`pg_trgm`, `pgcrypto`) can be created by a database
    owner, so an application's own migration can do it; `vector` is NOT trusted
    on a stock server, so it needs an identity the application does not have and
    must not be given. Declared here, it is created by the credential that
    already administers the server — the one the consumer configured the
    provider with — instead of by somebody with a shell on the box.

    A server that refuses (the extension is not installed on it, or not
    allow-listed by the cloud's own parameter) FAILS THE APPLY, loudly, naming
    the extension. That is the correct outcome and the reason this is not
    wrapped in a try: an application that boots against a database missing its
    extension fails later, further away, as a migration that cannot run.
  EOT
  type        = map(set(string))
  default     = {}

  validation {
    condition = alltrue([
      for _, names in var.extensions : alltrue([
        for name in names : can(regex("^[a-z_][a-z0-9_]{0,62}$", name))
      ])
    ])
    error_message = "Each extension name must be lowercase alphanumerics and underscores (the unquoted-identifier grammar)."
  }
}

variable "revoke_public_connect" {
  description = <<-EOT
    Revoke CONNECT from PUBLIC on every managed database. Default TRUE: a
    database every role on the server can reach is not a tenancy boundary, and
    on a shared server — which is the case this module is for — that is the
    difference between a deployment and a neighbour's data.
  EOT
  type        = bool
  default     = true
}

variable "role_ownership" {
  description = <<-EOT
    Whose roles these are. A closed set:

    - "installation" (default): the roles belong to one Xema installation.
      `ownership_marker`, `sql_connection` and `connecting_password` are
      required, and every role is stamped with the marker.
    - "unowned": the roles belong to no installation (a shared server's tenant
      that is not a Xema deployment, such as a shared Temporal server's role).
      `ownership_marker` must be null (mutually exclusive), no role is stamped,
      and `sql_connection` is not required (without it no `psql` runs, and no
      database session is pinned); setting it requires `connecting_password`.
      The roles stay unmarked, so UNOWNED ROLES ARE NEVER ADOPTED BY ANY
      INSTALLATION: `xema installation import` always refuses them as foreign.
      That is the intended safety, not a gap.

    This is an explicit opt-out, never a fallback: a missing marker under
    "installation" is refused, and no placeholder marker can stand in for it.
  EOT
  type        = string
  default     = "installation"

  validation {
    condition     = contains(["installation", "unowned"], var.role_ownership)
    error_message = "role_ownership must be \"installation\" or \"unowned\"."
  }
}

variable "ownership_marker" {
  description = <<-EOT
    The text stamped on every role this module creates, as
    `COMMENT ON ROLE <role> IS '<ownership_marker>'`. REQUIRED when
    role_ownership = "installation" (no default; null is refused by the
    precondition on terraform_data.ownership_contract), and MUST be null when
    role_ownership = "unowned".

    It is the ownership marker of the Xema installation these roles belong to,
    `xema-deploy:managed deployment=<installation>`. An installer that later
    takes custody of the roles (`xema installation import`) reads it to decide
    that a role is its own rather than a neighbour's: a role without it is
    refused as foreign. The text is the kernel's grammar, so the caller passes
    it in (the deployment engine emits it) and this module never builds it.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.ownership_marker == null ? true : can(regex("^xema-deploy:managed deployment=[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.ownership_marker))
    error_message = "ownership_marker must be `xema-deploy:managed deployment=<installation>` with a lowercase deployment id (letters, digits, hyphens) — the marker the deployment engine emits. It is required: a role created without it is refused as foreign by `xema installation import`."
  }
}

variable "sql_connection" {
  description = <<-EOT
    Where this module's `psql` steps connect: the same server, as the same
    role, that the root's postgresql provider connects to. A NAME and an
    address, not a credential. REQUIRED when role_ownership = "installation";
    optional when "unowned".

    `psql` (which must be on the PATH of the host running the apply) does what
    the postgresql provider cannot, connecting as `connecting_role` with
    `connecting_password`: it writes the ownership marker, and it pins
    `search_path=pg_catalog` for `connecting_role` in every database before the
    provider opens a session there. Set under "unowned" too, it pins; null
    there, nothing is pinned and the plan warns.

    `sslmode` is require (default: encrypted, certificate not checked),
    verify-ca or verify-full; only the verify modes take `sslrootcert`.
  EOT
  type = object({
    host     = string
    port     = optional(number, 5432)
    database = optional(string, "postgres")
    sslmode  = optional(string, "require")
    # CA file (PEM) on the applying machine; psql's PGSSLROOTCERT.
    sslrootcert = optional(string)
  })
  default = null

  validation {
    condition     = var.sql_connection == null ? true : length(trimspace(var.sql_connection.host)) > 0
    error_message = "sql_connection.host must name the server the postgresql provider connects to."
  }
  validation {
    condition     = var.sql_connection == null ? true : contains(["require", "verify-ca", "verify-full"], var.sql_connection.sslmode)
    error_message = "sql_connection.sslmode must be require, verify-ca or verify-full: a weaker mode sends the password without requiring TLS."
  }
  validation {
    condition     = var.sql_connection == null ? true : var.sql_connection.sslmode != "require" || var.sql_connection.sslrootcert == null
    error_message = "sql_connection: `require` does not promise to check a certificate, so a wrong sslrootcert goes unnoticed. Set sslmode = \"verify-full\" (or \"verify-ca\") to check the server against it, or remove sslrootcert."
  }
}

variable "connecting_password" {
  description = <<-EOT
    The password of `connecting_role` — the one the root already configures its
    postgresql provider with. A credential: it reaches `psql` only through the
    PGPASSWORD environment variable of its steps, never their command line,
    and it is not kept in state. REQUIRED when role_ownership = "installation"
    and with sql_connection.
  EOT
  type        = string
  sensitive   = true
  default     = null
}

variable "scoped_pool_admin" {
  description = <<-EOT
    The org-database-pool scoped Postgres plane's pool admin, `<database>_pool_admin`,
    and the fence of its database. Default null: nothing is created.

    - `database`: the deployment's shared biome database (one of `databases`,
      with an owner in `database_owners`) — xema-deploy's
      `secret-inputs.yaml#postgres.sharedBiomeDatabase`.
    - `connection_limit`: the role's CONNECTION LIMIT, default 5 (the pool's
      admin pool of 4 plus the platform's 25% headroom, xema-deploy
      scripts/lib/postgres-connection-cap.mjs POOL_ADMIN_CONNECTION_LIMIT).

    The role is LOGIN CREATEROLE NOSUPERUSER NOCREATEDB NOREPLICATION
    NOBYPASSRLS, holds CONNECT/TEMPORARY/CREATE WITH GRANT OPTION on the
    database, and reads and writes `xema_pooler.credentials`; PUBLIC holds
    nothing on the database. Its password is `scoped_pool_admin_password`.
  EOT
  type = object({
    database         = string
    connection_limit = optional(number, 5)
  })
  default = null

  validation {
    condition     = var.scoped_pool_admin == null ? true : can(regex("^[a-z_][a-z0-9_]{0,51}$", var.scoped_pool_admin.database))
    error_message = "scoped_pool_admin.database must be lowercase alphanumerics and underscores, starting with a letter or underscore, at most 52 characters: `<database>_pool_admin` must fit PostgreSQL's 63."
  }

  validation {
    condition     = var.scoped_pool_admin == null ? true : (var.scoped_pool_admin.connection_limit >= 1 && floor(var.scoped_pool_admin.connection_limit) == var.scoped_pool_admin.connection_limit)
    error_message = "scoped_pool_admin.connection_limit must be a positive integer."
  }
}

variable "scoped_pool_admin_password" {
  description = <<-EOT
    The pool admin's password, as the pool authenticates with it: the value the
    deployment's secrets phase minted (deploy-secrets group postgres-pool-admin,
    key `password`), read by the caller from where that phase wrote it; or,
    under OpenBao custody, one the calling root generates. REQUIRED with
    scoped_pool_admin; set without it, a check warns and nothing is created.
    Never generated here: a second value would lock the pool out. Like every role password
    of this module it is sent to the server by the provider as
    `ALTER ROLE … PASSWORD` and kept in state.
  EOT
  type        = string
  sensitive   = true
  default     = null
}

variable "pooler_auth" {
  description = <<-EOT
    The pooler auth objects of a database this module provisions, the ones the
    self-hosted Postgres host door creates for a sql-bootstrap deployment:
    `<role>_pooler_auth`, its database and NOLOGIN owner, `xema_pooler.credentials`
    and its writers, `pgbouncer.get_auth`. Default null: nothing is created.

    xema-deploy's Terraform roster renders the SQL from the one definition the
    door uses (never a second copy here):

    - `auth_user`: the pooler's auth_user role.
    - `owner`: the NOLOGIN role that owns the auth database; `database_sql`
      runs after `SET ROLE <owner>`.
    - `database`: the auth database, created by `bootstrap_sql`.
    - `connection_limit`: the auth_user's CONNECTION LIMIT.
    - `bootstrap_sql`: run on the `postgres` database, not in one transaction
      (it holds CREATE DATABASE).
    - `database_sql`: run in `database`.

    Both scripts read the auth_user's password from the psql variable
    `pooler_auth_password`, which this module sets from `pooler_auth_password`.
    Both run with search_path=pg_catalog, so they qualify every name outside it.
    Needs role_ownership = "installation" and sql_connection.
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

variable "pooler_auth_password" {
  description = <<-EOT
    The auth_user's password, as the pooler's userlist carries it: minted by the
    deployment's secrets phase or, under OpenBao custody, generated by the
    calling root. REQUIRED with pooler_auth. It reaches
    psql through the step's environment, never argv, and is not generated here.
  EOT
  type        = string
  sensitive   = true
  default     = null
}

variable "pooler_auth_grants" {
  description = <<-EOT
    The grants a deployment behind a pooler gives its own login creators on
    that pooler's auth database (CONNECT, USAGE, EXECUTE). Default null: nothing.

    xema-deploy's Terraform roster renders it (never a second copy here):

    - `owner`: the NOLOGIN role that owns the auth database; `sql` runs after
      `SET ROLE <owner>`, so connecting_role must be a member of it.
    - `database`: the auth database, where `sql` runs. It must be owned by
      `owner`, or the apply fails without connecting to it.
    - `sql`: the GRANTs for this deployment's creators only; it raises a WARNING
      for one that does not exist. It runs with search_path=pg_catalog, so it
      qualifies every name outside it.

    Runs after the roles, the pool admin and pooler_auth, and again when the
    SQL, the server (host or port of sql_connection), `database` or `owner`
    changes, or a role or the pool admin is replaced. When `database` does not
    exist yet, the apply warns and succeeds. The apply of the pooler's owner
    grants these creators later only if this deployment is listed in that
    owner's `secret-inputs.yaml#pgbouncer.tenants`; otherwise it grants nothing
    and revokes the marked roles it does not list. Needs role_ownership =
    "installation" and sql_connection.
  EOT
  type = object({
    owner    = string
    database = string
    sql      = string
  })
  default = null
}

variable "extension_template" {
  description = <<-EOT
    The deployment's EXTENSION TEMPLATE database, the one object the self-hosted
    Postgres host door creates for the org database pool (xema-deploy
    infra-recipes/host-tenancy/postgres/door.sh § 3). Default null: nothing is
    created.

    - `name`: `<application role>_extension_template`, the value of the pool's
      DB_POOL_BOOTSTRAP_EXTENSION_TEMPLATE. The deployment engine states it
      (xema-deploy's Terraform roster); this module never derives it.
    - `extensions`: the extensions the template carries, created in it as
      `connecting_role`. On Azure each must be in `azure.extensions`.

    The template is created from template0, owned by `connecting_role`, marked
    IS_TEMPLATE (a role with CREATEDB that does not own a database can clone it
    only when it is a template, so this is what lets the org provisioner create
    org databases), has CONNECT revoked from PUBLIC, and carries
    `ownership_marker` as its comment (`xema installation import` reads it).
    Needs role_ownership = "installation" and revoke_public_connect = true; the
    comment is written by `psql`, like a role's.
  EOT
  type = object({
    name       = string
    extensions = optional(set(string), [])
  })
  default = null

  validation {
    condition     = var.extension_template == null ? true : can(regex("^[a-z_][a-z0-9_]{0,62}$", var.extension_template.name))
    error_message = "extension_template.name must be lowercase alphanumerics and underscores, starting with a letter or underscore, at most 63 characters."
  }

  validation {
    condition     = var.extension_template == null ? true : alltrue([for name in var.extension_template.extensions : can(regex("^[a-z][a-z0-9_-]*$", name))])
    error_message = "extension_template.extensions must each be a lowercase extension name (letters, digits, underscores, hyphens)."
  }
}
