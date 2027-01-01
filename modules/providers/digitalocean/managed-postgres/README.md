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
| `storage_size_mib` | no | Storage in MiB; `null` keeps the size's storage. A change resizes the cluster in place. A disk grown in the DigitalOcean console is shrunk back to this value by the next apply, so raise the value with it; DigitalOcean refuses a shrink that would leave the disk over 80% used, and the apply fails. |
| `trusted_sources` | no | Database firewall rules `{ type, value }`; empty (default) creates no firewall. Once it exists, list every source (the cluster as type `k8s`; `ip_addr` takes an IPv4 address or CIDR range); a range shorter than `/8` is refused. |
| `tenancy` | no | `null` (default) creates databases and roles through the DigitalOcean API. Set, [`postgres-tenancy`](../../../postgres-tenancy) creates them over SQL with owners, grants and an extension template; configure the `postgresql` provider with `sql_host`, `sql_port`, `administrator_login`, `administrator_password`, database `defaultdb`, `superuser = false`, and have `psql` on the applying machine. **Switching an existing cluster is refused** while its databases are in the state (`prevent_destroy`), and deletes its users unless you first take them out too: see [Switching an existing cluster to `tenancy`](#switching-an-existing-cluster-to-tenancy). |
| `sql_sslmode` | no | `require` (default), `verify-ca` or `verify-full` for the SQL steps (above). |
| `tags` | no | Tags applied to the cluster. |

## Switching an existing cluster to `tenancy`

A new cluster needs none of this. On a cluster whose databases and users were created without `tenancy`, setting it removes every `digitalocean_database_db` and `digitalocean_database_user` from the configuration. The plan is refused for the databases (`prevent_destroy`); with only those out of the state, Terraform **deletes the live users**. An import alone does not prevent this. In this order:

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

4. Plan, and apply only a plan that destroys no user.

- **Passwords change.** The old user passwords are not carried over: the apply sets a generated password on each imported role. Move consumers to `role_passwords`.
- **Grants change.** The apply sets the database owners and revokes `PUBLIC`'s `CONNECT`: list in `connect_grants` every role that needs a database. Tables and other objects inside keep their old owner.
- **A role with a different name** is created new, with nothing to import. The old user stays on the cluster, unmanaged: move consumers and the objects it owns, then delete it yourself.
- Grants and the other SQL steps have nothing to import; the apply creates them.
- Not proven on a live cluster: that the admin user may alter users and databases created through the DigitalOcean API. If the apply is refused for permissions, stop there: nothing has been deleted, but some role passwords may already have changed.

`ca_certificate` is the cluster's CA (`digitalocean_database_ca`) in every mode, for the workloads that verify the server.

Outputs: `cluster_id`, `host`, `port`, `uri`, `ca_certificate`, `administrator_login`, `administrator_password`, `sql_host`, `sql_port`, `sql_sslrootcert`, `role_passwords`.

## Removing a cluster

The cluster has `prevent_destroy`: a plan that would destroy or replace it (a changed `name` or `vpc_id`, the module's `count` set to 0, `terraform destroy`) is refused. First decide which you mean: **keep** the cluster and stop managing it here, or **delete** it with its data.

### Keep the cluster and hand it over

Nothing is deleted: the commands change the state, after the passwords that live only there are saved. Follow them in order, run `terraform state list` for your addresses, and apply nothing until the configuration is changed. The firewall stays as it is and is no longer updated. `P` is the module path in front of the addresses: empty when your root is the stack or holds the module call, `module.substrate.` when your root calls the stack as `module "substrate"` (as `examples/digitalocean` does).

```sh
P=''                                  # or 'module.substrate.'
M="${P}module.postgres[0]"            # the stack; your own module call: M="${P}module.postgres"

# 1. With tenancy (the stack: postgres_sql_tenancy = true) the role passwords exist only in the
#    state. Save them without printing them; put the file in your secret store, then delete it.
(umask 077; terraform state pull | jq --arg m "$M.module.tenancy[0]" '[.resources[] | select(.module == $m and .type == "random_password" and .name == "role") | .instances[] | {(.index_key): .attributes.result}] | add' > postgres-role-passwords.json)

# 2. A copy of the whole state, for anything you find missing later. It holds every secret: store it safely.
(umask 077; terraform state pull > state-before-handover.tfstate)

# 3. Note the id.
terraform state show "$M.digitalocean_database_cluster.this"

# 4. Not in the stack. Only with your own postgres-tenancy call that goes on managing the databases
#    and roles, uncomment and name it:
# terraform state mv "$M.module.tenancy[0]" 'module.<your_tenancy_call>'

# 5. The cluster, its firewall, and its databases and users.
terraform state rm "$M"
```

The admin password, and those of users created without tenancy, stay readable in DigitalOcean.

6. Remove the module call. In `stacks/digitalocean/xema-substrate`, instead set `enable_managed_postgres = false`, `existing_database_cluster_id` (the id), `platform_databases = []` and `postgres_roles = []`; the stack does not manage a consumed cluster's databases. Its `postgres_host`, `postgres_port`, `postgres_uri` and `postgres_role_passwords` outputs are null from then on.
7. Plan. **Apply only a plan with 0 to destroy.**

### Delete the cluster for good

> **This deletes the databases and their backups.** To move a stack to another, existing cluster, or to stop managing this one, use the section above: step 3 here deletes the cluster.

1. Dump the databases.
2. Take the cluster and what lives in it out of the state:

   ```sh
   terraform state rm 'module.postgres'        # in a stack: 'module.postgres[0]'; under module "substrate": 'module.substrate.module.postgres[0]'
   ```

   In a stack with extension `managed_databases` claims, also `terraform state rm` `digitalocean_database_db.extension` and `digitalocean_database_user.extension`, and remove the claims.

3. Delete it in DigitalOcean: `doctl databases delete <cluster-id>`.
4. Remove the module call, or the next apply creates a new cluster. In a stack: `enable_managed_postgres = false` with `platform_databases = []`, `postgres_roles = []` and no `existing_database_cluster_id`, so that it consumes nothing. For `terraform destroy` of a whole root, do steps 1 to 3 first.

## Removing a database

A database has `prevent_destroy`, so a name leaving `databases` (without `tenancy`) is refused; with `tenancy` see [Removing a database](../../../postgres-tenancy/README.md#removing-a-database). To drop one on purpose, after a dump, in this order:

1. `terraform state rm '<module>.digitalocean_database_db.this["<name>"]'`
2. Remove the name from `databases`.
3. `doctl databases db delete <cluster-id> <name>`, before the apply: a user cannot be dropped while it owns objects.
4. Plan and apply.
