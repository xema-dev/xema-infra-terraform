# providers/upcloud/managed-postgres

A UpCloud Managed PostgreSQL service, with roles and databases created over SQL by [`postgres-tenancy`](../../../postgres-tenancy). Implements the [`managed-postgres` contract](../../../../docs/CONTRACTS.md#managed-postgres).

The root configures the `cyrilgdn/postgresql` provider with `sql_host`, `sql_port`, `administrator_login`, `administrator_password`, `database = "defaultdb"` and `superuser = false`. Do not use port 5432 or a database named `postgres`: UpCloud serves neither.

The machine that applies needs `psql` and a route to the database: put its address in `public_allowed_addresses`, or run it inside the private network. With public addresses set, `sql_host` and `sql_port` are those of the public primary (component `pg`, route `public`, usage `primary`); if the service lists no such route they are the private host and the apply warns.

| Input | Required | Description |
| --- | --- | --- |
| `name`, `region`, `engine_version` (16+), `size`, `storage_gib` | yes | `size` is the compute plan; storage is per node. |
| `node_count`, `backup_tier` | no | Node count (default 1) and backup tier (default `regular`). |
| `vpc_id`, `private_cidrs` | no | Private network and the ranges of it that may connect. |
| `public_allowed_addresses` | no | Public addresses; empty (default) means private only; a range shorter than `/8` is refused (also in `private_cidrs`). |
| `termination_protection` | no | Default `true`. **Deleting an UpCloud database erases its backups too**: take your own dump first. |
| `databases`, `database_owners`, `roles`, `role_options`, `connect_grants`, `ownership_marker`, `extension_template`, `scoped_pool_admin`, `scoped_pool_admin_password` | no | As in `postgres-tenancy`. |

`sql_tls = { sslmode, ca_file }` sets how the SQL steps check the server: `require` (default: encrypted, certificate not checked), `verify-ca` or `verify-full`, the last two with the path of the database CA certificate (from UpCloud's database certificate API); a path with `require` is refused. A root's `postgresql` provider takes the same `sslmode` and `sslrootcert`. A verify mode against this service is not yet proven on a live one.

`ca_certificate` is null: the provider exposes no CA. The account's database CA comes from UpCloud's API, `GET https://api.upcloud.com/1.3/database/certificate` (field `certificate`).

Outputs: `cluster_id`, `host`, `port`, `uri`, `ca_certificate` (null), `administrator_login`, `administrator_password`, `sql_host`, `sql_port`, `role_passwords`, `databases`, `pool_admin_role`, `size`, `storage_gib`, `termination_protection`.
