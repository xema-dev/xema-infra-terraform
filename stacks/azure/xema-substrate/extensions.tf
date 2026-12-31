# Extension substrate claim wiring.
#
# See docs/extensions.md. The claim KIND set is CLOSED — v1 ships three kinds:
#   object_buckets    -> module.extension_bucket (a storage account each)
#   managed_databases -> azurerm_postgresql_flexible_server_database (+ owner
#                        role via the postgresql provider) on the RESOLVED
#                        server (created module.postgres, or the existing one)
#   dns_records       -> merged into module.dns (requires enable_dns)
#
# The flattening locals live in locals.tf (keyed by "<extension>/<claim>").

# One dedicated storage account per object_buckets claim.
module "extension_bucket" {
  source   = "../../../modules/providers/azure/object-bucket"
  for_each = local.ext_buckets

  name                 = each.value.name
  region               = var.region
  acl                  = each.value.acl
  versioning           = each.value.versioning
  recovery_window_days = each.value.recovery_window_days
  cors_rules           = each.value.cors_rules
  tags                 = local.tags
}

# One dedicated logical database per managed_databases claim, on the resolved
# server. Additive — it never touches other databases on a shared server.
resource "azurerm_postgresql_flexible_server_database" "extension" {
  for_each = local.ext_databases

  name      = each.value.database
  server_id = local.ext_db_server_id
  charset   = "UTF8"
  collation = "en_US.utf8"

  lifecycle {
    prevent_destroy = true # it holds data (README § Removing data)

    precondition {
      condition     = local.ext_db_server_id != ""
      error_message = "Extension managed_databases were declared but no Postgres server is resolved. Set enable_managed_postgres = true, or provide existing_postgres_server_id (plus existing_postgres_host, existing_postgres_admin_login and existing_postgres_admin_password_key_vault_id for the owner roles)."
    }
  }
}

# Optional owner role per claim that declares one, granted CONNECT on its
# database; CONNECT is revoked from PUBLIC on every extension database.
resource "random_password" "extension_owner" {
  for_each = { for k, v in local.ext_databases : k => v if v.owner != null }

  length  = 32
  special = false
}

resource "postgresql_role" "extension_owner" {
  for_each = { for k, v in local.ext_databases : k => v if v.owner != null }

  name     = each.value.owner
  login    = true
  password = random_password.extension_owner[each.key].result

  depends_on = [azurerm_postgresql_flexible_server_database.extension]
}

locals {
  extension_session_pin_sql = "ALTER ROLE :\"role\" IN DATABASE :\"database\" SET search_path = pg_catalog;"
  extension_session_target  = { port = 5432, maintenance_database = "postgres" }
}

# The provider signs in to each database to grant in it, as the server admin,
# and calls built-ins by unqualified name. psql pins that session's search_path
# first, so nothing set on the database can shadow one (as
# modules/postgres-tenancy does for its databases).
resource "terraform_data" "extension_database_session" {
  for_each = local.ext_databases

  input = {
    host                 = local.pg_host
    port                 = local.extension_session_target.port
    maintenance_database = local.extension_session_target.maintenance_database
    role                 = local.pg_admin_login
    database             = azurerm_postgresql_flexible_server_database.extension[each.key].name
    sql                  = local.extension_session_pin_sql
  }

  # A change to `input` alone runs nothing, so whatever the step sends, and
  # where, is here too.
  triggers_replace = {
    host                 = local.pg_host
    port                 = local.extension_session_target.port
    maintenance_database = local.extension_session_target.maintenance_database
    role                 = local.pg_admin_login
    statements           = sha256(local.extension_session_pin_sql)
  }

  provisioner "local-exec" {
    command = "command -v psql >/dev/null 2>&1 || { echo 'xema-substrate: psql is not on PATH; it pins the search_path of the sessions in each extension database' >&2; exit 127; }; printf '%s\\n' \"$XEMA_DATABASE_SESSION_SQL\" | psql -X -q -v ON_ERROR_STOP=1 -v role=\"$XEMA_SESSION_ROLE\" -v database=\"$XEMA_SESSION_DATABASE\" -f -"
    environment = {
      PGHOST                    = self.input.host
      PGPORT                    = tostring(self.input.port)
      PGSSLMODE                 = "require"
      PGDATABASE                = self.input.maintenance_database
      PGUSER                    = self.input.role
      PGPASSWORD                = local.pg_admin_password
      PGOPTIONS                 = "-c search_path=pg_catalog"
      XEMA_DATABASE_SESSION_SQL = self.input.sql
      XEMA_SESSION_ROLE         = self.input.role
      XEMA_SESSION_DATABASE     = self.input.database
    }
  }

  lifecycle {
    replace_triggered_by = [azurerm_postgresql_flexible_server_database.extension[each.key]]
  }

  # The server's firewall rules are in module.postgres.
  depends_on = [module.postgres]
}

resource "postgresql_grant" "extension_revoke_public" {
  for_each = local.ext_databases

  database    = azurerm_postgresql_flexible_server_database.extension[each.key].name
  role        = "public"
  object_type = "database"
  privileges  = []

  depends_on = [terraform_data.extension_database_session]
}

resource "postgresql_grant" "extension_owner_connect" {
  for_each = { for k, v in local.ext_databases : k => v if v.owner != null }

  database    = azurerm_postgresql_flexible_server_database.extension[each.key].name
  role        = postgresql_role.extension_owner[each.key].name
  object_type = "database"
  privileges  = ["CONNECT"]

  depends_on = [terraform_data.extension_database_session]
}

# Fail fast (rather than silently drop) if an extension claims a DNS record but the
# dns module is disabled for this deployment.
resource "terraform_data" "extension_guards" {
  count = length(local.ext_dns) > 0 ? 1 : 0

  lifecycle {
    precondition {
      condition     = var.enable_dns
      error_message = "Extension dns_records were declared but enable_dns = false. Enable the dns module or remove the records (DNS is managed elsewhere for this deployment)."
    }
  }
}
