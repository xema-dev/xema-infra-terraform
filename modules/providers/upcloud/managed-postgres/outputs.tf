output "cluster_id" {
  description = "Database service uuid (use as the import id)."
  value       = upcloud_managed_database_postgresql.this.id
}

output "storage_gib" {
  description = "Storage per node in GiB."
  value       = upcloud_managed_database_postgresql.this.plan_storage_gib
}

output "termination_protection" {
  description = "Whether deletion of the service is refused."
  value       = upcloud_managed_database_postgresql.this.termination_protection
}

output "host" {
  description = "Private host of the service."
  value       = upcloud_managed_database_postgresql.this.service_host
}

output "port" {
  description = "Postgres port on the private host."
  value       = local.private_port
}

output "uri" {
  description = "Admin connection URI."
  value       = upcloud_managed_database_postgresql.this.service_uri
  sensitive   = true
}

output "ca_certificate" {
  description = "Always \"\": the provider resource exposes no CA. Fetch it from the database certificate API and pass its path as `sql_tls.ca_file` for a verify mode."
  value       = ""
  sensitive   = true
}

output "administrator_login" {
  description = "Admin user of the service, for the root's postgresql provider."
  value       = upcloud_managed_database_postgresql.this.service_username
}

output "administrator_password" {
  description = "Admin password of the service."
  value       = upcloud_managed_database_postgresql.this.service_password
  sensitive   = true
}

output "sql_host" {
  description = "Host the SQL steps and the root's postgresql provider connect to."
  value       = local.sql_host
}

output "sql_port" {
  description = "Port for sql_host."
  value       = local.sql_port
}

output "role_passwords" {
  description = "Generated passwords keyed by role name. Treat as credentials."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].role_passwords : {}
  sensitive   = true
}

output "databases" {
  description = "The databases ensured on the server."
  value       = length(module.tenancy) > 0 ? module.tenancy[0].databases : toset([])
}

output "pool_admin_role" {
  description = "The scoped pool admin role (`<database>_pool_admin`), or null when scoped_pool_admin is unset."
  value       = one(module.tenancy[*].pool_admin_role)
}
