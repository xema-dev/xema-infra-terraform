output "cluster_id" {
  description = "Flexible Server resource id (use as the import id)."
  value       = azurerm_postgresql_flexible_server.this.id
}

output "host" {
  description = "Server FQDN. Resolves to a private address inside the linked VNet when network_access = \"private\"."
  value       = azurerm_postgresql_flexible_server.this.fqdn
}

output "port" {
  description = "Postgres port (always 5432 on Flexible Server)."
  value       = 5432
}

output "uri" {
  description = "Admin connection URI (sslmode=require)."
  value       = "postgres://${urlencode(var.administrator_login)}:${urlencode(local.administrator_password)}@${azurerm_postgresql_flexible_server.this.fqdn}:5432/postgres?sslmode=require"
  sensitive   = true
}

output "ca_certificate" {
  description = "PEM bundle that verifies the server with sslmode=verify-full: the public roots Azure documents for Flexible Server, committed in public-roots.pem with their source. Certificate blocks only."
  value = join("", [
    for block in regexall("-----BEGIN CERTIFICATE-----[A-Za-z0-9+/=\\n]+-----END CERTIFICATE-----", replace(file("${path.module}/public-roots.pem"), "\r", "")) : "${block}\n"
  ])
}

output "administrator_login" {
  description = "Server administrator login (for the stack's postgresql provider)."
  value       = var.administrator_login
}

output "administrator_password" {
  description = "Server administrator password (supplied or generated)."
  value       = local.administrator_password
  sensitive   = true
}

output "role_settings" {
  description = "The create_database, create_role and connection_limit each login role is created with, keyed by role name."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].role_settings : {}
}

output "role_passwords" {
  description = "Generated passwords keyed by role name. Treat as credentials."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].role_passwords : {}
  sensitive   = true
}

output "role_ownership_markers" {
  description = "The ownership marker each role carries as its comment, as `role => marker` (modules/postgres-tenancy)."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].role_ownership_markers : {}
}

output "databases" {
  description = "The databases ensured on the server (created over SQL by modules/postgres-tenancy)."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].databases : toset([])
}

output "resource_group_name" {
  description = "Resource group holding the server (created or supplied)."
  value       = local.resource_group_name
}

output "private_dns_zone_id" {
  description = "Id of the private DNS zone; null when network_access = \"public\"."
  value       = one(azurerm_private_dns_zone.this[*].id)
}

output "connect_grants" {
  description = "The databases each role was granted, as `role => set(database)` (modules/postgres-tenancy)."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].connect_grants : {}
}

output "extension_template" {
  description = "The extension template database and the extensions it carries (modules/postgres-tenancy), or null when extension_template is unset."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].extension_template : null
}
