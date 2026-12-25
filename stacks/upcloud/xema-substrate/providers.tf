# Provider configuration lives ONLY at the stack/root level (never in the
# reusable modules).

provider "upcloud" {
  # Empty leaves it unset, so UPCLOUD_TOKEN (or user and password) from the
  # environment is used.
  token = var.upcloud_token != "" ? var.upcloud_token : null
}

# Cluster credentials, read on every run and never saved to state or plan.
ephemeral "upcloud_kubernetes_cluster" "this" {
  id = module.cluster.cluster_id
}

provider "kubernetes" {
  host                   = ephemeral.upcloud_kubernetes_cluster.this.host
  client_certificate     = ephemeral.upcloud_kubernetes_cluster.this.client_certificate
  client_key             = ephemeral.upcloud_kubernetes_cluster.this.client_key
  cluster_ca_certificate = ephemeral.upcloud_kubernetes_cluster.this.cluster_ca_certificate
}

provider "helm" {
  kubernetes = {
    host                   = ephemeral.upcloud_kubernetes_cluster.this.host
    client_certificate     = ephemeral.upcloud_kubernetes_cluster.this.client_certificate
    client_key             = ephemeral.upcloud_kubernetes_cluster.this.client_key
    cluster_ca_certificate = ephemeral.upcloud_kubernetes_cluster.this.cluster_ca_certificate
  }
}

# The route the module's SQL steps use (public only while addresses are allowed).
provider "postgresql" {
  host        = module.postgres.sql_host
  port        = module.postgres.sql_port
  username    = module.postgres.administrator_login
  password    = module.postgres.administrator_password
  database    = "defaultdb"
  sslmode     = var.postgres_sql_tls.sslmode
  sslrootcert = var.postgres_sql_tls.ca_file
  superuser   = false
}
