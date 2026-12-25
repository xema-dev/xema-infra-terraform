resource "upcloud_managed_database_postgresql" "this" {
  name                   = var.name
  title                  = var.name
  zone                   = var.region
  plan_compute           = var.size
  plan_node_count        = var.node_count
  plan_storage_gib       = var.storage_gib
  plan_backups           = var.backup_tier
  termination_protection = var.termination_protection
  labels                 = var.tags

  dynamic "network" {
    for_each = var.vpc_id != "" ? [var.vpc_id] : []
    content {
      family = "IPv4"
      name   = "private"
      type   = "private"
      uuid   = network.value
    }
  }

  properties {
    version       = var.engine_version
    ip_filter     = concat(var.private_cidrs, var.public_allowed_addresses)
    public_access = length(var.public_allowed_addresses) > 0
  }
}

locals {
  private_port = tonumber(upcloud_managed_database_postgresql.this.service_port)
  # UpCloud serves neither port 5432 nor a database named "postgres".
  sql_database = "defaultdb"

  # The SQL steps run from where Terraform runs: through the public route when
  # public addresses are allowed, otherwise over the private network. UpCloud
  # lists each route ("dynamic" is the private network) once per usage.
  public_components = length(var.public_allowed_addresses) > 0 ? [
    for c in upcloud_managed_database_postgresql.this.components : c
    if c.component == "pg" && c.route == "public" && c.usage == "primary"
  ] : []
  sql_host = try(local.public_components[0].host, upcloud_managed_database_postgresql.this.service_host)
  sql_port = try(tonumber(local.public_components[0].port), local.private_port)
}

check "public_primary_route" {
  assert {
    condition     = length(var.public_allowed_addresses) == 0 || length(local.public_components) > 0
    error_message = "public_allowed_addresses is set but the service lists no public primary route (component \"pg\", route \"public\", usage \"primary\"): sql_host and sql_port are the private service host, which a machine outside the private network cannot reach."
  }
}

locals {
  sql_connection = {
    host        = local.sql_host
    port        = local.sql_port
    database    = local.sql_database
    sslmode     = var.sql_tls.sslmode
    sslrootcert = var.sql_tls.ca_file
  }
}

# Whether anything is asked of the server's inside. The password does not count:
# under OpenBao custody it is unknown at plan, and a count may not be.
locals {
  tenancy_requested = length(var.roles) > 0 || length(var.databases) > 0 || var.scoped_pool_admin != null || var.extension_template != null
}

# Without a tenancy no module is there to say the password is ignored.
check "password_without_tenancy" {
  assert {
    condition     = local.tenancy_requested ? true : nonsensitive(var.scoped_pool_admin_password == null)
    error_message = "scoped_pool_admin_password is set with nothing that uses it: the password is unused."
  }
}

module "tenancy" {
  source = "../../../postgres-tenancy"
  count  = local.tenancy_requested ? 1 : 0

  connecting_role     = upcloud_managed_database_postgresql.this.service_username
  connecting_password = upcloud_managed_database_postgresql.this.service_password
  sql_connection      = local.sql_connection
  ownership_marker    = var.ownership_marker

  databases          = var.databases
  database_owners    = var.database_owners
  roles              = var.roles
  role_options       = var.role_options
  connect_grants     = var.connect_grants
  extension_template = var.extension_template

  scoped_pool_admin          = var.scoped_pool_admin
  scoped_pool_admin_password = var.scoped_pool_admin_password
}
