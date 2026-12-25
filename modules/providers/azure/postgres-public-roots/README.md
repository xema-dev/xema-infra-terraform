# providers/azure/postgres-public-roots

The public roots of Azure Database for PostgreSQL Flexible Server, as the output `ca_certificate` (PEM). No input, provider or resource.

`providers/azure/managed-postgres` passes it on for a server it creates, and `stacks/azure/xema-substrate` for one it consumes.

The roots are DigiCert Global Root G2 and Microsoft RSA Root CA 2017, from [`public-roots.pem`](public-roots.pem), which records their source. Microsoft announces a root change ahead of time; the file is then updated here. Trust only these roots, never an intermediate.
