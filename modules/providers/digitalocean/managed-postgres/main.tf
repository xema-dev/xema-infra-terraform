locals {
  # DO tags are a flat list of strings; render "key:value" from the map.
  tag_list = [for k, v in var.tags : "${k}:${v}"]
}

resource "digitalocean_database_cluster" "this" {
  name       = var.name
  engine     = "pg"
  version    = var.engine_version
  size       = var.size
  region     = var.region
  node_count = var.node_count
  # null lets DO place the cluster in the region default VPC.
  private_network_uuid = var.vpc_id != "" ? var.vpc_id : null
  storage_size_mib     = var.storage_size_mib != null ? tostring(var.storage_size_mib) : null
  tags                 = local.tag_list
}

resource "digitalocean_database_firewall" "this" {
  count = length(var.trusted_sources) > 0 ? 1 : 0

  cluster_id = digitalocean_database_cluster.this.id

  dynamic "rule" {
    for_each = var.trusted_sources
    content {
      type  = rule.value.type
      value = rule.value.value
    }
  }
}

resource "digitalocean_database_db" "this" {
  for_each = var.tenancy == null ? var.databases : toset([])

  cluster_id = digitalocean_database_cluster.this.id
  name       = each.value
}

resource "digitalocean_database_user" "this" {
  for_each = var.tenancy == null ? var.roles : toset([])

  cluster_id = digitalocean_database_cluster.this.id
  name       = each.value
}

locals {
  private_host = digitalocean_database_cluster.this.private_host != "" ? digitalocean_database_cluster.this.private_host : digitalocean_database_cluster.this.host
  # The SQL steps run from where Terraform runs: the public host only when asked.
  sql_host     = try(var.tenancy.public_sql, false) ? digitalocean_database_cluster.this.host : local.private_host
  sql_database = "defaultdb"
}

module "tenancy" {
  source = "../../../postgres-tenancy"
  count  = var.tenancy != null && (length(var.roles) > 0 || length(var.databases) > 0) ? 1 : 0

  connecting_role     = digitalocean_database_cluster.this.user
  connecting_password = digitalocean_database_cluster.this.password
  sql_connection      = { host = local.sql_host, port = digitalocean_database_cluster.this.port, database = local.sql_database }
  ownership_marker    = var.tenancy.ownership_marker

  databases          = var.databases
  database_owners    = var.tenancy.database_owners
  roles              = var.roles
  role_options       = var.tenancy.role_options
  connect_grants     = var.tenancy.connect_grants
  extension_template = var.tenancy.extension_template

  depends_on = [digitalocean_database_firewall.this]
}
