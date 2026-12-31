# Databases, login roles, grants and EXTENSIONS inside a PostgreSQL server this
# module does not own.
#
# WHY IT IS SEPARATE FROM THE managed-postgres MODULES
#
#   `providers/<cloud>/managed-postgres` CREATES a server and does its tenancy
#   through the cloud's control plane (an `azurerm_postgresql_flexible_server_
#   database`, a `digitalocean_database_db`). A server the consumer already has
#   — a box's Postgres, a Flexible Server another team's Terraform owns, a
#   cluster shared with other products — has no control plane to reach, so its
#   tenancy is done INSIDE the server, over SQL, by the postgresql provider.
#
#   That is the case this fleet is mostly in, and it is the case that had no
#   module: the databases were created by a generated SQL file somebody ran by
#   hand with a superuser door, and the one extension a database owner cannot
#   create was created with a shell on the host.
#
# WHAT IT DELIBERATELY DOES NOT DO
#
#   No server. No firewall, no parameter, no backup policy, no sizing — those
#   belong to whoever owns the server, and a module that set them would be
#   claiming an ownership it does not have. It takes the connection as the
#   provider configuration the ROOT supplies (CONVENTIONS.md) and touches
#   nothing outside the objects named in its inputs.

locals {
  # `role => set(database)` flattened to one entry per grant, each carrying the
  # privilege set that grant must hold.
  #
  # THE OWNER'S SET IS NOT `CONNECT`, AND ASSUMING IT WAS IS A MEASURED DEFECT.
  # This provider's `postgresql_grant` is DECLARATIVE: it sets exactly the
  # privileges listed and revokes the rest. So granting an owner CONNECT alone
  # takes CREATE and TEMPORARY away from it — and an owner that cannot CREATE on
  # its own database cannot create a schema or a table, which is every migration
  # this platform runs. Proven against PostgreSQL 18.6: the incumbent bootstrap
  # SQL leaves `<role>=CTc/<role>`, this module left `<role>=c/<role>`.
  connect_grants = merge([
    for role, databases in var.connect_grants : {
      for database in databases : "${role}/${database}" => {
        role     = role
        database = database
        privileges = (
          try(var.database_owners[database], null) == role
          ? ["CONNECT", "TEMPORARY", "CREATE"]
          : ["CONNECT"]
        )
      }
    }
  ]...)

  # `database => set(extension)` flattened the same way.
  extensions = merge([
    for database, names in var.extensions : {
      for name in names : "${database}/${name}" => { database = database, name = name }
    }
  ]...)
}

# Cross-input guards. A `validation` block sees one variable, so every
# requirement that spans two fails here, naming the input, before a single
# object is created — an apply that creates three of five databases and then
# refuses is the half-applied state this repository's migrations rule is about.
resource "terraform_data" "input_guards" {
  lifecycle {
    precondition {
      condition     = alltrue([for database in keys(var.extensions) : contains(var.databases, database)])
      error_message = "extensions names a database this module does not manage. Add it to `databases`, or declare the extension where that database IS managed — creating an extension in somebody else's database is a write outside this module's stated reach."
    }
    precondition {
      condition     = alltrue([for database in keys(var.database_owners) : contains(var.databases, database)])
      error_message = "database_owners names a database this module does not manage."
    }
    precondition {
      condition     = alltrue([for role in values(var.database_owners) : contains(var.roles, role)])
      error_message = "database_owners names a role this module does not manage. A database owned by a role nothing here creates is a database nothing can migrate."
    }
    precondition {
      condition     = alltrue([for role in keys(var.connect_grants) : contains(var.roles, role)])
      error_message = "connect_grants names a role this module does not manage."
    }
    precondition {
      condition = alltrue([
        for _, databases in var.connect_grants : alltrue([
          for database in databases : contains(var.databases, database)
        ])
      ])
      error_message = "connect_grants names a database this module does not manage."
    }
  }
}

resource "random_password" "role" {
  for_each = var.roles

  length  = 32
  special = false
}

resource "postgresql_role" "this" {
  for_each = var.roles

  name             = each.value
  login            = true
  password         = random_password.role[each.value].result
  create_database  = try(var.role_options[each.value].create_database, false)
  create_role      = try(var.role_options[each.value].create_role, false)
  connection_limit = try(var.role_options[each.value].connection_limit, -1)

  # The module creates the role and never manages its memberships:
  # org-database-pool grants the tenant role the per-database roles it creates
  # at run time, and the provider reads them back as `roles`. Without the
  # ignore a plan sets `roles` to the empty config value and revokes them
  # (2BP01 while objects depend on them). Password and connection limit stay
  # managed: the module sets both.
  lifecycle {
    ignore_changes = [roles]
  }
}

# THE CONNECTING ROLE IS GRANTED EVERY MANAGED ROLE, AND ON POSTGRESQL 16+
# NOTHING WORKS WITHOUT IT.
#
# This module runs as a NON-superuser that holds CREATEROLE — the Azure Flexible
# Server admin, and the posture every shared server should have. From
# PostgreSQL 16 such a role receives, for each role it creates, only an
# ADMIN OPTION membership with SET and INHERIT both false
# (`createrole_self_grant` defaults to ''). That membership lets it grant the
# role; it does not let it act AS the role. Two things then go wrong, both
# measured against postgres:16 with a CREATEROLE + CREATEDB login:
#
#   - with cyrilgdn/postgresql 1.22 / 1.23, `CREATE DATABASE … OWNER <role>`
#     refuses: `pq: must be able to SET ROLE "<role>"`;
#   - with 1.24 – 1.27, which work around that by granting and revoking the
#     owner role around the CREATE, the database is created and owned — and
#     then every database-level grant below is SILENTLY A NO-OP. GRANT and
#     REVOKE run as this role, which holds no privilege on a database another
#     role owns, so PostgreSQL emits a warning and changes nothing: PUBLIC
#     keeps `Tc`, the provisioner never receives CONNECT, the apply is green,
#     and every plan after it shows the same in-place drift forever. A tenancy
#     boundary that is reported applied and is not there.
#
# A plain `GRANT <role> TO <connecting role>` — SET defaults to TRUE, and
# INHERIT to the connecting role's own INHERIT attribute (TRUE by default) —
# fixes both: the CREATE may name the owner,
# and a GRANT issued by a member of the owning role is recorded as granted by
# the owner. It widens nothing real — a CREATEROLE role holding ADMIN OPTION on
# a role can already grant it to itself; this states that it does.
#
# `with_admin_option` is false and IGNORED after create, and both are forced:
# the provider reads the membership back as admin = true (it sees the
# bootstrap ADMIN-OPTION row as well), so without the ignore every plan
# replaces this grant; and asking for true is refused outright — "ADMIN option
# cannot be granted back to your own grantor".
resource "postgresql_grant_role" "connecting_role" {
  for_each = var.roles

  role              = var.connecting_role
  grant_role        = postgresql_role.this[each.value].name
  with_admin_option = false

  lifecycle {
    ignore_changes = [with_admin_option]
  }
}

# How every psql step of this module signs in. The sessions are connecting_role's,
# and a database's owner can set a search_path on it. So each starts with
# search_path=pg_catalog: no function or operator the owner created can run in it
# under a built-in's name. SQL these steps run names its schema.
locals {
  psql_session = merge({
    PGSSLMODE  = try(var.sql_connection.sslmode, "require")
    PGUSER     = var.connecting_role
    PGPASSWORD = var.connecting_password == null ? "" : var.connecting_password
    PGOPTIONS  = "-c search_path=pg_catalog"
    },
    # Unset leaves libpq's own lookup (the caller's PGSSLROOTCERT, ~/.postgresql).
    { for name, value in { PGSSLROOTCERT = try(var.sql_connection.sslrootcert, null) } : name => value if value != null },
  )
}

# EVERY ROLE CARRIES ITS INSTALLATION'S OWNERSHIP MARKER, AS ITS COMMENT.
#
# `xema installation import` takes custody of an installation's roles only when
# each carries `xema-deploy:managed deployment=<installation>` as its comment;
# an unmarked role is a neighbour's, and it refuses it. So a role this module
# creates without the marker is a role no installer can ever adopt.
#
# WHY local-exec AND NOT THE PROVIDER: cyrilgdn/postgresql (through
# 1.27) has no comment argument on `postgresql_role` and no resource that runs
# SQL. So the statement is run by `psql` as `connecting_role` — the identity
# that created the role, so it holds the ADMIN OPTION that PostgreSQL 16+ asks
# of whoever comments on a role. The password reaches psql as PGPASSWORD in the
# provisioner's environment: never on a command line, never in state (a
# provisioner's environment is not recorded; `input` below holds no secret).
#
# role_ownership = "unowned" creates none of these and needs no psql: the roles
# stay unmarked and no installation can ever adopt them.
#
# IDEMPOTENT: `COMMENT ON ROLE` overwrites. It re-runs when the role or the
# marker changes, and whenever the role itself is replaced or updated.
# The cross-variable contract of role_ownership (a precondition rather than a
# validation: cross-variable validation needs Terraform 1.9 / OpenTofu 1.8 and
# this module supports 1.6).
resource "terraform_data" "ownership_contract" {
  input = var.role_ownership

  lifecycle {
    precondition {
      condition     = var.sql_connection == null || try(length(var.connecting_password) > 0, false)
      error_message = "sql_connection is set but connecting_password is null or empty: psql signs in as connecting_role with that password to pin search_path in every database. Pass the password the root's postgresql provider uses."
    }
    precondition {
      condition     = var.role_ownership != "installation" || (var.ownership_marker != null && var.sql_connection != null && var.connecting_password != null)
      error_message = "role_ownership = \"installation\" requires ownership_marker, sql_connection and connecting_password: every role is stamped with the installation's marker. For a tenant that belongs to no installation, set role_ownership = \"unowned\" explicitly."
    }
    precondition {
      condition     = var.role_ownership != "unowned" || var.ownership_marker == null
      error_message = "role_ownership = \"unowned\" and ownership_marker are mutually exclusive: an unowned role is never stamped, so no installation can adopt it. Unset ownership_marker, or use role_ownership = \"installation\"."
    }
  }
}

resource "terraform_data" "role_marker" {
  # Only an installation's roles are stamped; "unowned" roles stay unmarked.
  for_each = var.role_ownership == "installation" ? var.roles : toset([])

  input = {
    role    = postgresql_role.this[each.value].name
    comment = var.ownership_marker
    # The statement, for a reader of the plan. Both parts are validated to a
    # grammar with no quote character (variables.tf), so neither can end the
    # literal or the identifier it sits in.
    sql = "COMMENT ON ROLE \"${postgresql_role.this[each.value].name}\" IS '${var.ownership_marker}'"
  }

  # A change to `input` alone runs nothing: a new marker or server is here too.
  triggers_replace = {
    host     = try(var.sql_connection.host, "")
    port     = try(var.sql_connection.port, 5432)
    database = try(var.sql_connection.database, "postgres")
    sql      = "COMMENT ON ROLE \"${postgresql_role.this[each.value].name}\" IS '${var.ownership_marker}'"
  }

  provisioner "local-exec" {
    command = "command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it writes the ownership marker of every role' >&2; exit 127; }; psql -X -q -v ON_ERROR_STOP=1 -c \"$XEMA_ROLE_MARKER_SQL\""
    environment = merge(local.psql_session, {
      PGHOST               = try(var.sql_connection.host, "")
      PGPORT               = tostring(try(var.sql_connection.port, 5432))
      PGDATABASE           = try(var.sql_connection.database, "postgres")
      XEMA_ROLE_MARKER_SQL = self.input.sql
    })
  }

  lifecycle {
    replace_triggered_by = [postgresql_role.this[each.key]]
  }

  depends_on = [postgresql_grant_role.connecting_role, terraform_data.ownership_contract]
}

resource "postgresql_database" "this" {
  for_each = var.databases

  name  = each.value
  owner = try(postgresql_role.this[var.database_owners[each.value]].name, null)

  # Naming an owner needs SET on it (above). This is also what orders destroy:
  # a database is dropped while its owner is still reachable.
  depends_on = [postgresql_grant_role.connecting_role]

  # The server's own defaults decide encoding and collation. A module that
  # pinned them would refuse to ADOPT any existing database whose locale
  # differs — and adoption is most of what this module is for.
  lifecycle {
    ignore_changes = [encoding, lc_collate, lc_ctype, template]

    # A name that leaves var.databases by mistake (a roster file missing, `[]`,
    # moved) must never drop its data: see README § Removing a database.
    prevent_destroy = true
  }
}

# THE PROVIDER'S OWN SESSIONS IN A DATABASE. postgresql_grant and
# postgresql_extension sign in to the database itself, as connecting_role, and
# call built-ins by unqualified name. The database's owner can set a search_path
# on it, so a function it created could run in that session. The provider has no
# search_path argument, so psql pins it on the server, before any grant or
# extension in the database: a setting of a role in a database outranks the
# role's and the database's own, and the owner cannot change it. It goes with
# the database when that is dropped.
#
# UNDER THE PIN, CREATE EXTENSION WITHOUT A SCHEMA LANDS IN pg_catalog, and the
# provider's resources state none (stating one now would plan a change on
# existing installs). So this step creates the declared extensions first, in
# `public` unless the control file names a schema, and the resources find them
# there. An extension is created after those it requires.
locals {
  session_databases = merge(
    {
      for name in var.databases : name => {
        database    = postgresql_database.this[name].name
        database_id = postgresql_database.this[name].id
        extensions  = join(",", sort(try(var.extensions[name], [])))
      }
    },
    {
      for template in postgresql_database.extension_template : local.extension_template_name => {
        database    = template.name
        database_id = template.id
        extensions  = join(",", sort(var.extension_template.extensions))
      }
    },
  )

  session_pin_sql = "ALTER ROLE :\"role\" IN DATABASE :\"database\" SET search_path = pg_catalog;"

  session_extensions_query = <<-EOT
    WITH RECURSIVE available AS (
      SELECT a.name::text AS name, v.schema::text AS schema, v.requires::text[] AS requires
      FROM pg_available_extensions a
      JOIN pg_available_extension_versions v ON v.name = a.name AND v.version = a.default_version
    ), needs(name, requirement) AS (
      SELECT name, unnest(requires) FROM available
      UNION
      SELECT n.name, unnest(a.requires) FROM needs n JOIN available a ON a.name = n.requirement
    )
    SELECT format('CREATE EXTENSION IF NOT EXISTS %I%s', w.name, CASE WHEN a.schema IS NULL THEN ' SCHEMA public' ELSE '' END)
    FROM unnest(string_to_array(:'extensions', ',')) AS w(name)
    LEFT JOIN available a ON a.name = w.name
    ORDER BY (SELECT count(*) FROM needs n WHERE n.name = w.name), w.name
    \gexec
  EOT
}

# Without sql_connection there is no psql to pin with.
check "database_sessions_pinned" {
  assert {
    condition     = var.sql_connection != null || length(var.databases) == 0
    error_message = "sql_connection is not set: the postgresql provider's sessions in these databases keep the search_path a database's owner sets, so a function the owner created can run as connecting_role. Set sql_connection (and connecting_password)."
  }
}

resource "terraform_data" "database_session" {
  for_each = { for name, session in local.session_databases : name => session if var.sql_connection != null }

  input = merge(each.value, {
    host                 = try(var.sql_connection.host, "")
    port                 = try(var.sql_connection.port, 5432)
    maintenance_database = try(var.sql_connection.database, "postgres")
    role                 = var.connecting_role
    sql                  = local.session_pin_sql
    extensions_query     = local.session_extensions_query
  })

  # A change to `input` alone runs nothing, so whatever the step sends is here
  # too: a corrected statement reaches databases that already have a pin. A
  # replaced database has an unknown id in the plan, which replaces this step.
  triggers_replace = merge(each.value, {
    host                 = try(var.sql_connection.host, "")
    port                 = try(var.sql_connection.port, 5432)
    maintenance_database = try(var.sql_connection.database, "postgres")
    role                 = var.connecting_role
    statements           = sha256(join("\n", [local.session_pin_sql, local.session_extensions_query]))
  })

  provisioner "local-exec" {
    command = <<-EOT
      command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it pins the search_path of the sessions in each database' >&2; exit 127; }
      printf '%s\n' "$XEMA_DATABASE_SESSION_SQL" | PGDATABASE="$XEMA_SESSION_MAINTENANCE_DATABASE" psql -X -q -v ON_ERROR_STOP=1 -v role="$XEMA_SESSION_ROLE" -v database="$XEMA_SESSION_DATABASE" -f - || exit
      if [ -n "$XEMA_SESSION_EXTENSIONS" ]; then
        printf '%s\n' "$XEMA_SESSION_EXTENSIONS_QUERY" | PGDATABASE="$XEMA_SESSION_DATABASE" psql -X -q -v ON_ERROR_STOP=1 -v extensions="$XEMA_SESSION_EXTENSIONS" -f -
      fi
    EOT
    environment = merge(local.psql_session, {
      PGHOST                            = self.input.host
      PGPORT                            = tostring(self.input.port)
      XEMA_DATABASE_SESSION_SQL         = self.input.sql
      XEMA_SESSION_MAINTENANCE_DATABASE = self.input.maintenance_database
      XEMA_SESSION_ROLE                 = self.input.role
      XEMA_SESSION_DATABASE             = self.input.database
      XEMA_SESSION_EXTENSIONS           = self.input.extensions
      XEMA_SESSION_EXTENSIONS_QUERY     = self.input.extensions_query
    })
  }

  depends_on = [postgresql_grant_role.connecting_role, terraform_data.ownership_contract]
}

# An empty privilege set on the `public` pseudo-role is this provider's spelling
# of REVOKE ALL. It is what makes a database on a shared server a boundary
# rather than a name.
#
# It is ordered AFTER the role grants, not before, and the reason is destroy:
# this provider opens a transaction INSIDE the database to delete a grant. If
# the owner's own grant were removed first, nobody could connect any more —
# PUBLIC is already revoked — and destroy would stop on `permission denied for
# database`, measured. Ordered this way, the PUBLIC revoke is undone while the
# owner still holds CONNECT.
resource "postgresql_grant" "revoke_public" {
  for_each = var.revoke_public_connect ? var.databases : toset([])

  database    = postgresql_database.this[each.value].name
  role        = "public"
  object_type = "database"
  privileges  = []

  depends_on = [postgresql_grant.connect]
}

resource "postgresql_grant" "connect" {
  for_each = local.connect_grants

  database    = postgresql_database.this[each.value.database].name
  role        = postgresql_role.this[each.value.role].name
  object_type = "database"
  privileges  = each.value.privileges

  depends_on = [terraform_data.database_session]
}

# THE OWNER OF A DATABASE DOES NOT NECESSARILY OWN ITS `public` SCHEMA.
#
# On stock PostgreSQL 15+ `public` belongs to `pg_database_owner`, so the
# database owner can CREATE in it with no grant. Azure Flexible Server gives it
# to `azure_pg_admin` instead, leaving PUBLIC with USAGE alone, so the same
# owner's first CREATE TABLE fails with 42501. This grant states the rule every
# server should give: the owner migrates into `public`. The connecting role
# issues it through its membership of the schema's owner: `azure_pg_admin` on
# Azure, the database owner (hence `pg_database_owner`) elsewhere.
resource "postgresql_grant" "owner_public_schema" {
  for_each = var.database_owners

  database    = postgresql_database.this[each.key].name
  role        = postgresql_role.this[each.value].name
  schema      = "public"
  object_type = "schema"
  privileges  = ["CREATE", "USAGE"]

  # Destroyed before the CONNECT grant, for the reason on revoke_public above.
  depends_on = [postgresql_grant.connect, terraform_data.database_session]
}

# The step that used to be a superuser and a shell. `vector` is not a trusted
# extension, so a database owner cannot create it; this runs as the credential
# the root configured the provider with.
resource "postgresql_extension" "this" {
  for_each = local.extensions

  name     = each.value.name
  database = postgresql_database.this[each.value.database].name

  # Dropping an extension takes the objects that depend on it — an index, a
  # column type. Removing a name from `extensions` therefore leaves the
  # extension in place and reports the drift rather than destroying data; a
  # deliberate removal is an explicit operator action against the server.
  drop_cascade = false

  depends_on = [terraform_data.database_session]
}

# ---------------------------------------------------------------------------
# THE SCOPED POSTGRES PLANE'S POOL ADMIN, AND THE FENCE OF ITS DATABASE.
#
# org-database-pool-api mints, rotates and departs one Postgres role per member
# binding on the deployment's shared biome database, as `<database>_pool_admin`:
# LOGIN CREATEROLE and nothing more. On PostgreSQL 16+ a CREATEROLE role holds
# ADMIN only on the roles it created, so the pool reaches its bindings' roles
# and nothing else on the server. The self-hosted Postgres host door creates the
# same objects (xema-deploy infra-recipes/host-tenancy/postgres/door.sh § 6,
# from scripts/generate-scoped-postgres-bootstrap.mjs renderAdminSql and
# renderOwnerSql); this is that contract for a server this module administers.
#
# THE PASSWORD IS NOT GENERATED HERE. The deployment supplies it and the pool
# authenticates with that value: its secrets phase mints it (deploy-secrets
# group postgres-pool-admin), and the caller reads it from where that phase
# wrote it; or, where Terraform is the author (OpenBao custody), the calling
# root generates it and the deployment reads the same value. A password this
# module generated would be a second value for one fact, and the pool would
# fail to authenticate.
#
# THE MODULE GRANTS THE POOL ADMIN NO ROLE, AND KEEPS WHAT IT GAINS. PostgreSQL
# 16 gives a CREATEROLE role ADMIN membership of every role it creates, and the
# pool creates one per binding at run time, so the live role holds hundreds of
# memberships this configuration never lists. The provider's `roles` is
# declarative and its update revokes every membership and re-grants the listed
# ones, whatever attribute changed. So the resource ignores `roles`, `password`
# and `connection_limit` after create and never updates; the fence step below
# sets the password and the connection limit instead.
#
# Never grant pg_signal_backend (it could signal every tenant's sessions on a
# shared server) and never the pooler's auth_user: neither is granted here. The
# module cannot name the pooler's auth_user, so the check below warns about
# pg_signal_backend only.
# ---------------------------------------------------------------------------

locals {
  pool_admin_enabled  = var.scoped_pool_admin != null
  pool_admin_database = try(var.scoped_pool_admin.database, null)
  pool_admin_role     = local.pool_admin_enabled ? "${local.pool_admin_database}_pool_admin" : null
  pool_admin_owner    = try(var.database_owners[local.pool_admin_database], null)

  # The fence, as the door's owner half runs it, plus the admin half's comment
  # and timezone. Every statement converges, so a re-run is a no-op. psql
  # --single-transaction sends it as ONE transaction, so the advisory lock (the same key the
  # pool takes for this database, XEMA-11385) holds to the end. The comment and
  # the role's timezone run as connecting_role, which created the role and so
  # holds its ADMIN OPTION; the rest runs as the database's owner.
  # The password is read from the step's environment by psql itself (a backtick
  # `\set`), so it is never in argv, in the SQL text or in the logs; psql
  # quotes it as a literal.
  pool_admin_sql = local.pool_admin_enabled ? join("\n", [
    "\\set pool_admin_password `printf '%s' \"$XEMA_POOL_ADMIN_PASSWORD\"`",
    "ALTER ROLE \"${local.pool_admin_role}\" PASSWORD :'pool_admin_password' CONNECTION LIMIT ${var.scoped_pool_admin.connection_limit};",
    "COMMENT ON ROLE \"${local.pool_admin_role}\" IS '${var.ownership_marker == null ? "" : var.ownership_marker}';",
    "ALTER ROLE \"${local.pool_admin_role}\" SET timezone TO 'UTC';",
    "SET ROLE \"${local.pool_admin_owner == null ? "" : local.pool_admin_owner}\";",
    "SELECT pg_advisory_xact_lock(hashtext('xema-scoped-database:${local.pool_admin_database}'));",
    "ALTER DATABASE \"${local.pool_admin_database}\" SET timezone TO 'UTC';",
    "REVOKE CREATE ON SCHEMA public FROM PUBLIC;",
    "CREATE SCHEMA IF NOT EXISTS xema_pooler;",
    "REVOKE ALL ON SCHEMA xema_pooler FROM PUBLIC;",
    "GRANT USAGE ON SCHEMA xema_pooler TO \"${local.pool_admin_role}\";",
    "CREATE TABLE IF NOT EXISTS xema_pooler.credentials (usename text PRIMARY KEY, passwd text NOT NULL CHECK (passwd LIKE 'SCRAM-SHA-256$%'), valid_until timestamptz NOT NULL, updated_at timestamptz NOT NULL DEFAULT now());",
    "REVOKE ALL ON xema_pooler.credentials FROM PUBLIC;",
    "GRANT SELECT, INSERT, UPDATE, DELETE ON xema_pooler.credentials TO \"${local.pool_admin_role}\";",
  ]) : null
}

resource "terraform_data" "pool_admin_contract" {
  count = local.pool_admin_enabled ? 1 : 0

  input = local.pool_admin_role

  lifecycle {
    precondition {
      condition     = contains(var.databases, local.pool_admin_database)
      error_message = "scoped_pool_admin.database must be one of `databases`: the pool admin is fenced into the shared biome database this module manages."
    }
    precondition {
      condition     = local.pool_admin_owner != null
      error_message = "scoped_pool_admin.database needs an owner in `database_owners`: the fence (no PUBLIC, xema_pooler.credentials) is written as that owner."
    }
    precondition {
      condition     = var.role_ownership == "installation"
      error_message = "scoped_pool_admin needs role_ownership = \"installation\": the pool admin carries the installation's marker and its fence is written by psql."
    }
    precondition {
      condition     = var.revoke_public_connect
      error_message = "scoped_pool_admin needs revoke_public_connect = true: without it every role on the server can connect to the database the pool's bindings live in."
    }
    precondition {
      condition     = !contains(var.roles, local.pool_admin_role)
      error_message = "scoped_pool_admin names a role that is also in `roles`: the pool admin is a role of its own, with the password the deployment supplies."
    }
    precondition {
      condition     = nonsensitive(var.scoped_pool_admin_password != null)
      error_message = "scoped_pool_admin needs scoped_pool_admin_password: the password the deployment's secrets phase minted (deploy-secrets group postgres-pool-admin), or, under OpenBao custody, one the calling root generates."
    }
  }
}

# A password with no pool admin to set it on is ignored; say so.
check "pool_admin_password_without_pool_admin" {
  assert {
    condition     = var.scoped_pool_admin != null || nonsensitive(var.scoped_pool_admin_password == null)
    error_message = "scoped_pool_admin_password is set without scoped_pool_admin: no pool admin is created and the password is unused."
  }
}

# PostgreSQL 16 OR LATER, CHECKED ON THE SERVER BEFORE THE ROLE EXISTS. Below 16
# CREATEROLE is cluster-wide: the pool admin could alter or grant itself any
# non-superuser role on the server (the door's admin half refuses the same).
# This module cannot read the version at plan, so the apply fails here, as
# connecting_role, before postgresql_role.pool_admin is created.
locals {
  pool_admin_version_sql = "DO $$ BEGIN IF current_setting('server_version_num')::int < 160000 THEN RAISE EXCEPTION 'scoped_pool_admin needs PostgreSQL 16 or later: before 16 CREATEROLE is cluster-wide, so the pool admin could alter or grant itself any non-superuser role on this server'; END IF; END $$;"
}

resource "terraform_data" "pool_admin_server_version" {
  count = local.pool_admin_enabled ? 1 : 0

  input = {
    host     = try(var.sql_connection.host, "")
    port     = try(var.sql_connection.port, 5432)
    database = try(var.sql_connection.database, "postgres")
    sql      = local.pool_admin_version_sql
  }

  # A step runs only on create and a change to `input` alone creates nothing, so
  # the target and the SQL are here too: another server is checked before the
  # role is created, and a changed check runs again.
  triggers_replace = {
    host     = try(var.sql_connection.host, "")
    port     = try(var.sql_connection.port, 5432)
    database = try(var.sql_connection.database, "postgres")
    sql      = local.pool_admin_version_sql
  }

  provisioner "local-exec" {
    command = "command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it checks the server version before the pool admin is created' >&2; exit 127; }; psql -X -q -v ON_ERROR_STOP=1 -c \"$XEMA_POOL_ADMIN_VERSION_SQL\""
    environment = merge(local.psql_session, {
      PGHOST                      = self.input.host
      PGPORT                      = tostring(self.input.port)
      PGDATABASE                  = self.input.database
      XEMA_POOL_ADMIN_VERSION_SQL = self.input.sql
    })
  }

  depends_on = [terraform_data.pool_admin_contract]
}

resource "postgresql_role" "pool_admin" {
  count = local.pool_admin_enabled ? 1 : 0

  name                      = local.pool_admin_role
  login                     = true
  create_role               = true
  superuser                 = false
  create_database           = false
  replication               = false
  bypass_row_level_security = false
  connection_limit          = var.scoped_pool_admin.connection_limit
  password                  = var.scoped_pool_admin_password

  # Created once, never updated: an update would revoke the ADMIN memberships
  # the role gains at run time. Password and connection limit are set by the
  # fence step, which reruns when either changes. Any other attribute change
  # would plan an update and revoke the memberships: keep this list whole.
  lifecycle {
    ignore_changes = [roles, password, connection_limit]
  }

  depends_on = [terraform_data.pool_admin_contract, terraform_data.pool_admin_server_version]
}

# pg_signal_backend would let the pool signal every tenant's sessions. The
# module never grants it; this warns when the live role holds it anyway.
check "pool_admin_not_pg_signal_backend" {
  assert {
    condition     = !contains(coalesce(try(postgresql_role.pool_admin[0].roles, null), []), "pg_signal_backend")
    error_message = "the pool admin is a member of pg_signal_backend: it could signal every tenant's sessions on this server. Revoke it on the server; this module never grants it. The pooler's auth_user is not checked here."
  }
}

# CONNECT, TEMPORARY, CREATE WITH GRANT OPTION: the pool grants CONNECT on this
# database to each binding role it mints. Issued by connecting_role through its
# membership of the owner (postgresql_grant_role.connecting_role), so it is
# recorded as granted by the owner, as the door's owner half grants it.
resource "postgresql_grant" "pool_admin_database" {
  count = local.pool_admin_enabled ? 1 : 0

  database          = postgresql_database.this[local.pool_admin_database].name
  role              = postgresql_role.pool_admin[0].name
  object_type       = "database"
  privileges        = ["CONNECT", "CREATE", "TEMPORARY"]
  with_grant_option = true

  depends_on = [postgresql_grant.connect]
}

resource "terraform_data" "pool_admin_fence" {
  count = local.pool_admin_enabled ? 1 : 0

  input = {
    host     = try(var.sql_connection.host, "")
    port     = try(var.sql_connection.port, 5432)
    role     = postgresql_role.pool_admin[0].name
    database = postgresql_database.this[local.pool_admin_database].name
    owner    = local.pool_admin_owner
    sql      = local.pool_admin_sql
  }

  # The role never updates, so a rotated password or a new limit replaces this
  # step (a change to `input` alone is an in-place update that runs nothing), and
  # so does whatever else it sends, and where.
  triggers_replace = {
    host             = try(var.sql_connection.host, "")
    port             = try(var.sql_connection.port, 5432)
    database         = postgresql_database.this[local.pool_admin_database].name
    sql_sha256       = sha256(local.pool_admin_sql)
    password_sha256  = sha256(var.scoped_pool_admin_password)
    connection_limit = var.scoped_pool_admin.connection_limit
  }

  provisioner "local-exec" {
    command = "command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it writes the pool admin fence' >&2; exit 127; }; printf '%s\\n' \"$XEMA_POOL_ADMIN_SQL\" | psql -X -q -v ON_ERROR_STOP=1 --single-transaction -f -"
    environment = merge(local.psql_session, {
      PGHOST                   = self.input.host
      PGPORT                   = tostring(self.input.port)
      PGDATABASE               = self.input.database
      XEMA_POOL_ADMIN_SQL      = self.input.sql
      XEMA_POOL_ADMIN_PASSWORD = var.scoped_pool_admin_password
    })
  }

  lifecycle {
    replace_triggered_by = [postgresql_role.pool_admin[0], postgresql_database.this]
  }

  depends_on = [
    postgresql_grant.pool_admin_database,
    postgresql_grant.revoke_public,
    postgresql_grant_role.connecting_role,
  ]
}

# ---------------------------------------------------------------------------
# THE EXTENSION TEMPLATE the org database pool clones.
#
# The org provisioner (CREATEDB, no superuser, no ownership of anything here)
# creates each org database as `CREATE DATABASE … TEMPLATE <template>`, which is
# how a NOSUPERUSER role gets an untrusted extension into a new database. A role
# that is neither superuser nor the owner can clone a database only when its
# datistemplate is true, so IS_TEMPLATE is what makes the clone work; the
# template's owner is `connecting_role` (a member of azure_pg_admin on Azure
# Flexible Server), which may set it on a database it owns. PUBLIC has no
# CONNECT: the template is cloned, never connected to. The extensions are
# created in it by `connecting_role`, so only the server's allowlist
# (`azure.extensions`) decides what a clone carries, and a clone's own
# `CREATE EXTENSION IF NOT EXISTS` is a no-op.
# ---------------------------------------------------------------------------

locals {
  extension_template_enabled = var.extension_template != null
  extension_template_name    = local.extension_template_enabled ? var.extension_template.name : null
}

resource "terraform_data" "extension_template_contract" {
  count = local.extension_template_enabled ? 1 : 0

  input = local.extension_template_name

  lifecycle {
    precondition {
      condition     = var.role_ownership == "installation" && var.ownership_marker != null && var.sql_connection != null && var.connecting_password != null
      error_message = "extension_template needs role_ownership = \"installation\", ownership_marker, sql_connection and connecting_password: the template carries the installation's marker, written by psql."
    }
    precondition {
      condition     = var.revoke_public_connect
      error_message = "extension_template needs revoke_public_connect = true: the template is cloned, and no role may connect to it."
    }
    precondition {
      condition     = !contains(var.databases, local.extension_template_name)
      error_message = "extension_template.name is also in `databases`: the template is a database of its own, not one an application opens."
    }
  }
}

resource "postgresql_database" "extension_template" {
  count = local.extension_template_enabled ? 1 : 0

  name        = local.extension_template_name
  template    = "template0"
  is_template = true

  # The owner stays connecting_role: it creates the extensions and sets the
  # comment, and a template nobody else owns cannot be altered by a tenant.
  depends_on = [terraform_data.extension_template_contract, postgresql_grant_role.connecting_role]

  lifecycle {
    ignore_changes = [encoding, lc_collate, lc_ctype]
  }
}

resource "postgresql_extension" "extension_template" {
  for_each = local.extension_template_enabled ? var.extension_template.extensions : toset([])

  name     = each.value
  database = postgresql_database.extension_template[0].name

  drop_cascade = false

  depends_on = [terraform_data.database_session]
}

resource "postgresql_grant" "extension_template_revoke_public" {
  count = local.extension_template_enabled ? 1 : 0

  database    = postgresql_database.extension_template[0].name
  role        = "public"
  object_type = "database"
  privileges  = []

  # After the extensions, which connect to the template.
  depends_on = [postgresql_extension.extension_template]
}

resource "terraform_data" "extension_template_marker" {
  count = local.extension_template_enabled ? 1 : 0

  input = {
    database = postgresql_database.extension_template[0].name
    comment  = var.ownership_marker
    # Both parts are validated to grammars with no quote character.
    sql = "COMMENT ON DATABASE \"${postgresql_database.extension_template[0].name}\" IS '${var.ownership_marker}'"
  }

  # A change to `input` alone runs nothing: a new marker or server is here too.
  triggers_replace = {
    host     = try(var.sql_connection.host, "")
    port     = try(var.sql_connection.port, 5432)
    database = try(var.sql_connection.database, "postgres")
    sql      = "COMMENT ON DATABASE \"${postgresql_database.extension_template[0].name}\" IS '${var.ownership_marker}'"
  }

  provisioner "local-exec" {
    command = "command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it writes the extension template ownership marker' >&2; exit 127; }; psql -X -q -v ON_ERROR_STOP=1 -c \"$XEMA_TEMPLATE_MARKER_SQL\""
    environment = merge(local.psql_session, {
      PGHOST                   = try(var.sql_connection.host, "")
      PGPORT                   = tostring(try(var.sql_connection.port, 5432))
      PGDATABASE               = try(var.sql_connection.database, "postgres")
      XEMA_TEMPLATE_MARKER_SQL = self.input.sql
    })
  }

  lifecycle {
    replace_triggered_by = [postgresql_database.extension_template]
  }

  depends_on = [postgresql_grant.extension_template_revoke_public]
}

# ---------------------------------------------------------------------------
# POOLER AUTH OBJECTS. The host door creates them for a sql-bootstrap
# deployment; for a server this module administers, xema-deploy's roster renders
# the same SQL from the same definition (pooler_auth) and psql runs it here as
# connecting_role: first on `postgres` (CREATE DATABASE cannot run in a
# transaction block, so no --single-transaction), then in the auth database as
# its owner. Every statement converges, so a re-run is a no-op. Both sessions
# start with search_path=pg_catalog: the auth database can be older than this
# step, and nothing set on it or on a role may shadow a name.
# The password is read from the step's environment by psql itself (a backtick
# `\set`), so it is never in argv, in the SQL text or in the logs.
#
# WARNINGS ARE PRINTED BY A SECOND PROVISIONER. Terraform suppresses all output
# of a local-exec whose configuration holds a sensitive value (PGPASSWORD), so
# the psql step writes what the server warns about to a file named after the
# step's own id, and a provisioner that reads no sensitive value prints it.
# ---------------------------------------------------------------------------

locals {
  pooler_auth_enabled = var.pooler_auth != null
  pooler_auth_prelude = "\\set pooler_auth_password `printf '%s' \"$XEMA_POOLER_AUTH_PASSWORD\"`"

  # Shell text; each provisioner appends its own self.id. NOTICEs are silenced
  # in the SQL sessions, so on success the file holds warnings only.
  psql_warnings_file_prefix = "$${TMPDIR:-/tmp}/xema-postgres-tenancy-warnings."
  psql_quiet_notices        = "SET client_min_messages = warning;"

  # Follows the `warnings=` line of every step that touches the file: owner-only,
  # and removed when the step fails or is signalled. A successful psql step
  # leaves it for the provisioner that prints it, which removes it. The signal
  # is raised again, so the step ends as it would without the trap. Terraform
  # and OpenTofu cancel a local-exec with SIGKILL, which no trap sees: an
  # interrupted apply can leave one 0600 file behind and lose its warnings.
  psql_warnings_guard = <<-EOT
    umask 077
    trap '[ "$?" -eq 0 ] || rm -f "$warnings"' EXIT
    for signal in HUP INT TERM; do trap "rm -f \"\$warnings\"; trap - $signal; kill -s $signal \$\$" "$signal"; done
  EOT

  # Follows the guard in the steps that write the file: it must be a new file of
  # their own, never one already at that path. `true`, not `:`, so dash too
  # reaches the `||`.
  psql_warnings_create = <<-EOT
    rm -f "$warnings"
    set -C
    true >"$warnings" || exit 1
    set +C
  EOT
}

resource "terraform_data" "pooler_auth" {
  count = local.pooler_auth_enabled ? 1 : 0

  input = {
    host          = try(var.sql_connection.host, "")
    port          = try(var.sql_connection.port, 5432)
    database      = var.pooler_auth.database
    owner         = var.pooler_auth.owner
    bootstrap_sql = var.pooler_auth.bootstrap_sql
    database_sql  = var.pooler_auth.database_sql
  }

  # connecting_role is here because the SQL grants the owner to CURRENT_USER.
  triggers_replace = {
    host                 = try(var.sql_connection.host, "")
    port                 = try(var.sql_connection.port, 5432)
    connecting_role      = var.connecting_role
    database             = var.pooler_auth.database
    owner                = var.pooler_auth.owner
    bootstrap_sql_sha256 = sha256(var.pooler_auth.bootstrap_sql)
    database_sql_sha256  = sha256(var.pooler_auth.database_sql)
    password_sha256      = sha256(var.pooler_auth_password == null ? "" : var.pooler_auth_password)
  }

  provisioner "local-exec" {
    command = <<-EOT
      command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it writes the pooler auth objects' >&2; exit 127; }
      warnings="${local.psql_warnings_file_prefix}${self.id}"
      ${local.psql_warnings_guard}
      ${local.psql_warnings_create}
      status=0
      {
        printf '%s\n%s\n%s\n' "$XEMA_PSQL_QUIET_NOTICES" "$XEMA_POOLER_AUTH_PRELUDE" "$XEMA_POOLER_AUTH_BOOTSTRAP_SQL" | PGDATABASE=postgres psql -X -q -v ON_ERROR_STOP=1 -f - &&
        printf '%s\n%s\nSET ROLE "%s";\n%s\n' "$XEMA_PSQL_QUIET_NOTICES" "$XEMA_POOLER_AUTH_PRELUDE" "$XEMA_POOLER_AUTH_OWNER" "$XEMA_POOLER_AUTH_DATABASE_SQL" | PGDATABASE="$XEMA_POOLER_AUTH_DATABASE" psql -X -q -v ON_ERROR_STOP=1 -f -
      } 2>"$warnings" || status=$?
      if [ "$status" -ne 0 ]; then cat "$warnings" >&2; exit "$status"; fi
    EOT
    environment = merge(local.psql_session, {
      PGHOST                         = self.input.host
      PGPORT                         = tostring(self.input.port)
      XEMA_POOLER_AUTH_PRELUDE       = local.pooler_auth_prelude
      XEMA_POOLER_AUTH_PASSWORD      = var.pooler_auth_password
      XEMA_POOLER_AUTH_BOOTSTRAP_SQL = self.input.bootstrap_sql
      XEMA_POOLER_AUTH_DATABASE_SQL  = self.input.database_sql
      XEMA_POOLER_AUTH_DATABASE      = self.input.database
      XEMA_POOLER_AUTH_OWNER         = self.input.owner
      XEMA_PSQL_QUIET_NOTICES        = local.psql_quiet_notices
    })
  }

  # No sensitive value here: this output is shown.
  provisioner "local-exec" {
    command = <<-EOT
      warnings="${local.psql_warnings_file_prefix}${self.id}"
      ${local.psql_warnings_guard}
      if [ -s "$warnings" ]; then sed 's/^/WARN postgres-tenancy: /' "$warnings"; fi
      rm -f "$warnings"
    EOT
  }

  lifecycle {
    precondition {
      condition     = var.role_ownership == "installation"
      error_message = "pooler_auth needs role_ownership = \"installation\": the auth objects belong to the installation and are written by psql."
    }
    precondition {
      condition     = var.sql_connection != null
      error_message = "pooler_auth needs sql_connection: the auth objects are written by psql."
    }
    precondition {
      condition     = nonsensitive(var.pooler_auth_password != null)
      error_message = "pooler_auth needs pooler_auth_password: the auth_user's password, minted by the deployment's secrets phase or, under OpenBao custody, generated by the calling root."
    }
  }

  # The SQL grants the creators that exist, so they are made first.
  depends_on = [
    postgresql_grant_role.connecting_role,
    postgresql_role.this,
    postgresql_role.pool_admin,
  ]
}

# A password with no pooler_auth to use it on is ignored; say so.
check "pooler_auth_password_without_pooler_auth" {
  assert {
    condition     = var.pooler_auth != null || nonsensitive(var.pooler_auth_password == null)
    error_message = "pooler_auth_password is set without pooler_auth: no pooler auth objects are created and the password is unused."
  }
}


# ---------------------------------------------------------------------------
# POOLER AUTH GRANTS. A deployment behind a pooler makes its own login creators,
# in its own apply, so the same apply grants them CONNECT, USAGE and EXECUTE on
# the pooler's auth database. xema-deploy's roster renders the SQL
# (pooler_auth_grants), never a second copy here; it warns about a creator that
# does not exist. When the auth database itself does not exist yet, the step
# warns and succeeds. The apply of the pooler's owner grants these creators
# later ONLY when this deployment is listed in that owner's
# secret-inputs.yaml#pgbouncer.tenants; for one it does not list it grants
# nothing, and revokes the marked roles.
#
# The auth database is another deployment's: the step connects to it only when
# `owner` owns it (compared by the server, since the shell drops trailing
# newlines from a name), and both its sessions start with search_path=pg_catalog, so
# nothing set on a database or role can shadow a name.
# ---------------------------------------------------------------------------

resource "terraform_data" "pooler_auth_grants" {
  count = var.pooler_auth_grants == null ? 0 : 1

  input = {
    host     = try(var.sql_connection.host, "")
    port     = try(var.sql_connection.port, 5432)
    database = var.pooler_auth_grants.database
    owner    = var.pooler_auth_grants.owner
    sql      = var.pooler_auth_grants.sql
  }

  # A new or replaced role starts with no grant; its id is unknown in the plan,
  # which replaces this step. Not replace_triggered_by: that refuses a resource
  # with no instance, and most deployments have no pool admin. connecting_role
  # is here as for pooler_auth: it is who takes the owner's role to grant.
  triggers_replace = {
    host            = try(var.sql_connection.host, "")
    port            = try(var.sql_connection.port, 5432)
    connecting_role = var.connecting_role
    database        = var.pooler_auth_grants.database
    owner           = var.pooler_auth_grants.owner
    sql_sha256      = sha256(var.pooler_auth_grants.sql)
    roles           = jsonencode({ for name, role in postgresql_role.this : name => role.id })
    pool_admin      = jsonencode(postgresql_role.pool_admin[*].id)
  }

  provisioner "local-exec" {
    command = <<-EOT
      command -v psql >/dev/null 2>&1 || { echo 'postgres-tenancy: psql is not on PATH; it grants the login creators on the pooler auth database' >&2; exit 127; }
      warnings="${local.psql_warnings_file_prefix}${self.id}"
      ${local.psql_warnings_guard}
      ${local.psql_warnings_create}
      status=0
      found=$(printf '%s\n' "SELECT CASE WHEN pg_get_userbyid(datdba)::text = :'auth_owner'::text THEN 'expected' ELSE 'other ' || pg_get_userbyid(datdba) END FROM pg_database WHERE datname = :'auth_database';" | PGDATABASE=postgres psql -X -q -t -A -v ON_ERROR_STOP=1 -v auth_database="$XEMA_POOLER_GRANTS_DATABASE" -v auth_owner="$XEMA_POOLER_GRANTS_OWNER" -f - 2>"$warnings") || status=$?
      if [ "$status" -ne 0 ]; then cat "$warnings" >&2; exit "$status"; fi
      if [ -z "$found" ]; then
        printf 'the auth database %s does not exist yet; the apply of the pooler owner grants these login creators only if its secret-inputs.yaml#pgbouncer.tenants lists this deployment\n' "$XEMA_POOLER_GRANTS_DATABASE" >"$warnings"
        exit 0
      fi
      if [ "$found" != expected ]; then
        printf 'postgres-tenancy: the auth database %s is owned by %s, not by %s; not connecting to it\n' "$XEMA_POOLER_GRANTS_DATABASE" "$${found#other }" "$XEMA_POOLER_GRANTS_OWNER" >&2
        exit 1
      fi
      printf '%s\nSET ROLE "%s";\n%s\n' "$XEMA_PSQL_QUIET_NOTICES" "$XEMA_POOLER_GRANTS_OWNER" "$XEMA_POOLER_GRANTS_SQL" | PGDATABASE="$XEMA_POOLER_GRANTS_DATABASE" psql -X -q -v ON_ERROR_STOP=1 -f - 2>"$warnings" || status=$?
      if [ "$status" -ne 0 ]; then cat "$warnings" >&2; exit "$status"; fi
    EOT
    environment = merge(local.psql_session, {
      PGHOST                      = self.input.host
      PGPORT                      = tostring(self.input.port)
      XEMA_POOLER_GRANTS_DATABASE = self.input.database
      XEMA_POOLER_GRANTS_OWNER    = self.input.owner
      XEMA_POOLER_GRANTS_SQL      = self.input.sql
      XEMA_PSQL_QUIET_NOTICES     = local.psql_quiet_notices
    })
  }

  # No sensitive value here: this output is shown.
  provisioner "local-exec" {
    command = <<-EOT
      warnings="${local.psql_warnings_file_prefix}${self.id}"
      ${local.psql_warnings_guard}
      if [ -s "$warnings" ]; then sed 's/^/WARN postgres-tenancy: /' "$warnings"; fi
      rm -f "$warnings"
    EOT
  }

  lifecycle {
    precondition {
      condition     = var.role_ownership == "installation"
      error_message = "pooler_auth_grants needs role_ownership = \"installation\": it grants the roles of an installation, by psql."
    }
    precondition {
      condition     = var.sql_connection != null
      error_message = "pooler_auth_grants needs sql_connection: the grants are written by psql."
    }
  }

  depends_on = [
    postgresql_grant_role.connecting_role,
    postgresql_role.this,
    postgresql_role.pool_admin,
    terraform_data.pooler_auth,
  ]
}
