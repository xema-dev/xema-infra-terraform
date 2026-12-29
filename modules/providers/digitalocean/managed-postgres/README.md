# providers/digitalocean/managed-postgres

A DigitalOcean managed Postgres cluster with logical databases and roles. Implements the [`managed-postgres` contract](../../../../docs/CONTRACTS.md#managed-postgres).

## Usage

```hcl
module "postgres" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/digitalocean/managed-postgres?ref=v0.13.0"

  name           = "do-fra1-xema-pg"
  region         = "fra1"
  engine_version = "16"
  size           = "db-s-1vcpu-2gb"
  vpc_id         = "00000000-0000-0000-0000-000000000000"

  databases = ["app_core"]
  roles     = ["app"]
}
```

- `sql_sslmode` (default `require`: encrypted, certificate not checked) takes `verify-ca` or `verify-full`: the module then writes the CA to `.terraform/postgres-ca-<name>.pem` in the root on every plan of an existing cluster, or during the apply that creates it (`sh` needed). Give the root's `postgresql` provider the same `sslmode` and `sslrootcert = <sql_sslrootcert output>`. A saved plan applies where the file was written. Not yet proven on a live cluster.
- `host` and `uri` use the private values when private networking is attached.
- The `digitalocean` provider is configured by the root.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Database cluster name. |
| `region` | yes | DigitalOcean region slug (e.g, "fra1"). |
| `engine_version` | yes | Major Postgres version (e.g, "16"). |
| `size` | yes | DO managed-database size slug (e.g, "db-s-1vcpu-2gb"). |
| `node_count` | no | Node count (1 = single node, 2+ = primary plus standby replicas). |
| `vpc_id` | no | Existing VPC uuid to attach the cluster to for private networking. |
| `databases` | no | Logical databases to ensure exist on the cluster. |
| `roles` | no | Logical roles/users to ensure exist on the cluster. |
| `storage_size_mib` | no | Storage in MiB; `null` keeps the size's storage. A change resizes the cluster in place. A disk grown in the DigitalOcean console is set back to this value by the next apply, so raise the value with it. |
| `trusted_sources` | no | Database firewall rules `{ type, value }`; empty (default) creates no firewall. Once it exists, list every source (the cluster as type `k8s`; `ip_addr` takes an IPv4 address or CIDR range); a range shorter than `/8` is refused. |
| `tenancy` | no | `null` (default) creates databases and roles through the DigitalOcean API. Set, [`postgres-tenancy`](../../../postgres-tenancy) creates them over SQL with owners, grants and an extension template; configure the `postgresql` provider with `sql_host`, `sql_port`, `administrator_login`, `administrator_password`, database `defaultdb`, `superuser = false`, and have `psql` on the applying machine. **Switching an existing cluster deletes its databases and users** unless you first take them out of state: see [Switching an existing cluster to `tenancy`](#switching-an-existing-cluster-to-tenancy). |
| `sql_sslmode` | no | `require` (default), `verify-ca` or `verify-full` for the SQL steps (above). |
| `tags` | no | Tags applied to the cluster. |

## Switching an existing cluster to `tenancy`

A new cluster needs none of this. On a cluster whose databases and users were created without `tenancy`, setting it removes every `digitalocean_database_db` and `digitalocean_database_user` from the configuration, and Terraform **deletes the live databases and users**. An import alone does not prevent this. In this order:

1. Back up the databases.
2. Take every instance out of state (`module.postgres` is your module call; `terraform state list` shows the addresses):

   ```sh
   terraform state rm 'module.postgres.digitalocean_database_db.this'
   terraform state rm 'module.postgres.digitalocean_database_user.this'
   ```

3. Set `tenancy`, configure the `postgresql` provider, and import each database and each role that keeps its name (the import id is the name):

   ```sh
   terraform import 'module.postgres.module.tenancy[0].postgresql_database.this["app_core"]' app_core
   terraform import 'module.postgres.module.tenancy[0].postgresql_role.this["app"]' app
   ```

4. Plan, and apply only a plan that destroys no database or user.

- **Passwords change.** The old user passwords are not carried over: the apply sets a generated password on each imported role. Move consumers to `role_passwords`.
- **Grants change.** The apply sets the database owners and revokes `PUBLIC`'s `CONNECT`: list in `connect_grants` every role that needs a database. Tables and other objects inside keep their old owner.
- **A role with a different name** is created new, with nothing to import. The old user stays on the cluster, unmanaged: move consumers and the objects it owns, then delete it yourself.
- Grants and the other SQL steps have nothing to import; the apply creates them.
- Not proven on a live cluster: that the admin user may alter users and databases created through the DigitalOcean API. If the apply is refused for permissions, stop there: nothing has been deleted, but some role passwords may already have changed.

`ca_certificate` is the cluster's CA (`digitalocean_database_ca`) in every mode, for the workloads that verify the server.

Outputs: `cluster_id`, `host`, `port`, `uri`, `ca_certificate`, `administrator_login`, `administrator_password`, `sql_host`, `sql_port`, `sql_sslrootcert`, `role_passwords`.

## Removing a cluster

The cluster has `prevent_destroy`: a plan that would destroy or replace it (a changed `name` or `vpc_id`, the module's `count` set to 0, `terraform destroy`) is refused. To remove one on purpose:

1. Dump the databases.
2. Take the cluster and what lives in it out of the state (`module.postgres` is your module call; `terraform state list` shows the addresses):

   ```sh
   terraform state rm 'module.postgres'
   ```

3. Delete it in DigitalOcean: `doctl databases delete <cluster-id>`.
4. Remove the module call, or the next apply creates a new one (in a stack: `enable_managed_postgres = false`). The same order applies to `terraform destroy` of a whole root.
