# Data only, no provider and no resource: a server this repository creates and
# one a stack merely consumes are verified with the same roots.
output "ca_certificate" {
  description = "PEM bundle that verifies an Azure Database for PostgreSQL Flexible Server with sslmode=verify-full: the public roots Azure documents, committed in public-roots.pem with their source. Certificate blocks only."
  value = join("", [
    for block in regexall("-----BEGIN CERTIFICATE-----[A-Za-z0-9+/=\\n]+-----END CERTIFICATE-----", replace(file("${path.module}/public-roots.pem"), "\r", "")) : "${block}\n"
  ])
}
