output "databases" {
  description = "The databases ensured on the server."
  value       = toset([for database in postgresql_database.this : database.name])
}

output "roles" {
  description = "The login roles ensured on the server."
  value       = toset([for role in postgresql_role.this : role.name])
}

output "role_settings" {
  description = "The create_database, create_role and connection_limit each login role is created with, keyed by role name."
  value = {
    for role in postgresql_role.this : role.name => {
      create_database  = role.create_database
      create_role      = role.create_role
      connection_limit = role.connection_limit
    }
  }
}

output "role_passwords" {
  description = <<-EOT
    The generated password per role. A credential: route it into the secret
    store the deployment reads (`terraform output -json role_passwords`), never
    into a repository. Rotation is `taint` on the role's `random_password`
    followed by an apply.
  EOT
  value       = { for name, password in random_password.role : name => password.result }
  sensitive   = true
}

output "extensions" {
  description = "The extensions ensured, as `database => set(extension)` — the answer to \"does this database carry what its application needs\" without a psql session."
  value = {
    for database in var.databases : database => toset([
      for entry in postgresql_extension.this : entry.name if entry.database == database
    ])
    if length(try(var.extensions[database], [])) > 0
  }
}

output "role_ownership_markers" {
  description = "The ownership marker each managed role carries as its comment, as `role => marker` (`xema installation import` reads it)."
  value       = { for role, marker in terraform_data.role_marker : role => marker.input.comment }
}

output "pool_admin_role" {
  description = "The scoped plane's pool admin role (`<database>_pool_admin`, xema-deploy's POSTGRES_POOL_ADMIN_USER), or null when scoped_pool_admin is unset."
  value       = one(postgresql_role.pool_admin[*].name)
}

output "connect_grants" {
  description = "The databases each role was granted, as `role => set(database)`: the module's `connect_grants`, by what it created."
  value = {
    for role in toset([for grant in postgresql_grant.connect : grant.role]) : role => toset([for grant in postgresql_grant.connect : grant.database if grant.role == role])
  }
}

output "extension_template" {
  description = "The extension template database (`<application role>_extension_template`) and the extensions it carries, or null when extension_template is unset."
  value = one([
    for entry in postgresql_database.extension_template : {
      name       = entry.name
      extensions = toset([for ext in postgresql_extension.extension_template : ext.name])
    }
  ])
}

output "sql_connection" {
  description = "Where the `psql` steps connect, as given (no credential), or null."
  value       = var.sql_connection
}
