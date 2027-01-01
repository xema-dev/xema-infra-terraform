# postgres-tenancy

Creates databases, login roles, grants and extensions inside a PostgreSQL server this module does not own, over SQL, using the `postgresql` provider.

## When to use it

Use it when the server already exists and has no cloud control plane to reach (a host's Postgres, a server another team owns, a shared cluster). For a server Terraform creates, use `providers/<cloud>/managed-postgres`. The module manages nothing about the server itself (firewall, parameters, backups, sizing).

## Usage

```hcl
provider "postgresql" {
  host     = "db.internal.example"
  port     = 5432
  username = var.pg_admin_user
  password = var.pg_admin_password
  sslmode  = "require"
}

module "tenancy" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/postgres-tenancy?ref=v1.0.0"

  connecting_role     = var.pg_admin_user
  connecting_password = var.pg_admin_password
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = var.ownership_marker # "xema-deploy:managed deployment=acme-prod", from the deployment engine
  databases           = ["acme_app"]
  roles           = ["acme_app"]
  database_owners = { acme_app = "acme_app" }
  connect_grants  = { acme_app = ["acme_app"] }
  extensions      = { acme_app = ["vector"] }
}
```

Role passwords are generated. Read them with `terraform output -json role_passwords` and put them in your secret store.

- A role in `connect_grants` for a database it owns gets `CONNECT, TEMPORARY, CREATE`; any other role gets `CONNECT`.
- A role in `database_owners` gets `CREATE, USAGE` on that database's `public` schema, whoever owns the schema (`azure_pg_admin` on Azure Flexible Server). `connecting_role` must be a member of the schema's owner, or the apply fails with 42501.
- On PostgreSQL 16 and later the module grants every managed role to `connecting_role`. A role that already exists and was created by a different role needs `GRANT <role> TO <connecting_role> WITH ADMIN OPTION;` from its creator before import. The provider floor is `>= 1.27` (`versions.tf` says why).
- An extension the server refuses (not installed, or not allow-listed such as `azure.extensions`) fails the apply, naming it. Removing a name from `extensions` does not drop it.
- **The provider's sessions are pinned.** `postgresql_grant` and `postgresql_extension` sign in to each database as `connecting_role` and call built-ins unqualified, so a database owner's `search_path` could run the owner's functions as that role. Before any of them, for every database in `databases` and the extension template, `psql` runs `ALTER ROLE <connecting_role> IN DATABASE <database> SET search_path = pg_catalog` (from `sql_connection.database`), which the owner cannot override, then creates the declared extensions there: in `public`, or in the schema the control file names, after the extensions each requires. The `postgresql_extension` resources find them there. It runs again when the database is created anew, when its extensions, `connecting_role` or the host, port or database of `sql_connection` change, or when a module version changes the statements.
- Because of the pin, **every** session of `connecting_role` in a managed database starts with `search_path=pg_catalog`: SQL it runs there must name its schema, and a `postgresql_extension` of your own created through that role in such a database must set `schema`.
- Limits of the pin: it covers a session only once its step has succeeded, so the refresh and any grant change of the apply that first adds it run unpinned (to close that window, run `ALTER ROLE <connecting_role> IN DATABASE <database> SET search_path = pg_catalog;` yourself first, from the maintenance database). It belongs to the database: an owner with `CREATEDB` can drop and recreate its database without it, and a pin removed outside Terraform is not detected. Replace `terraform_data.database_session["<database>"]` to set it again.
- The pin needs `sql_connection`, so also `psql` and `connecting_password` (the plan refuses `sql_connection` without it), under either `role_ownership`. Without it (`"unowned"` only) nothing is pinned and the plan warns.
- A change to `sql_connection.sslmode`, `sql_connection.sslrootcert` or `connecting_password` runs no `psql` step again, and a change to `connecting_role` runs only the pins, `pooler_auth` and `pooler_auth_grants`, whose SQL grants the auth database's owner to the role that runs it: none of these changes what the other steps write. (A new `scoped_pool_admin_password` or `pooler_auth_password` does run its step again.)
- Every role gets `COMMENT ON ROLE <role> IS '<ownership_marker>'`, so `xema installation import` recognises it as the installation's own; an unmarked role is refused as foreign. The provider cannot set a comment, so `psql` writes it: `psql` must be on the PATH of the host running the apply, and it connects to `sql_connection` as `connecting_role`, with `connecting_password` passed as `PGPASSWORD` (never on a command line, never in state). The step runs again when the role, the marker, or the host, port or database of `sql_connection` changes; a comment changed by hand afterwards is not detected.
- `role_ownership = "unowned"` (closed set: `"installation"` default, `"unowned"`) is the explicit opt-out for a tenant that belongs to no Xema installation: `ownership_marker` must be null (refused if set), no role is stamped, and `sql_connection` / `connecting_password` may be null (then no `psql` runs, and no database session is pinned: see below). Unowned roles are never adopted by any installation: `xema installation import` always refuses them as foreign. Under `"installation"` the marker, `sql_connection` and `connecting_password` are required (a precondition names them).
- Every role in `roles` is created with no memberships and its `roles` attribute is ignored after create: org-database-pool grants the tenant role memberships at run time, and a plan never revokes them. Password and `connection_limit` stay managed.
- `scoped_pool_admin = { database, connection_limit = 5 }` (default null: nothing) creates the org-database-pool scoped plane's pool admin, `<database>_pool_admin`, as the self-hosted Postgres host door does: LOGIN CREATEROLE NOSUPERUSER NOCREATEDB NOREPLICATION NOBYPASSRLS, granted no role by this module (never `pg_signal_backend`; it keeps the ADMIN memberships PostgreSQL 16 gives it for the roles the pool creates, so the resource ignores `roles`, `password` and `connection_limit` after create and never updates, and a check warns when it holds `pg_signal_backend`), `CONNECT, TEMPORARY, CREATE` WITH GRANT OPTION on `database`. `psql` then sets the role's password and connection limit (the password read from the step's environment, never argv) and fences `database` as its owner (`SET ROLE` to its `database_owners` entry, under the pool's advisory lock): UTC timezone on the database and the role, no `CREATE` for PUBLIC on schema `public`, and `xema_pooler.credentials` (SCRAM verifiers only) that the pool admin reads and writes. `database` must be managed here and owned by a managed role; `role_ownership` must be `"installation"` and `revoke_public_connect` true. The pooler's `auth_user` read grant is not made here. PostgreSQL 16 or later is required (below 16 CREATEROLE is cluster-wide): before the role is created, a `psql` step refuses a server whose `server_version_num` is below 160000, and `providers/azure/managed-postgres` refuses `engine_version` below 16 at plan.
- `scoped_pool_admin_password` is passed in by the caller: the password the deployment's secrets phase minted (deploy-secrets group `postgres-pool-admin`, key `password`), or, under OpenBao custody, one the calling root generates. It is never generated here, because the pool authenticates with that one value. Like every role password it reaches the server as plaintext `ALTER ROLE … PASSWORD` through the provider and is kept in state. On Azure, `stacks/azure/xema-substrate` reads it from the deployment's Key Vault (`postgres_scoped_pool_admin`).
- `extension_template = { name, extensions }` (default null: nothing) creates the extension template the org database pool clones, as the Postgres host door's step 3 does: a database `name` (`<application role>_extension_template`, the pool's `DB_POOL_BOOTSTRAP_EXTENSION_TEMPLATE`) from `template0`, owned by `connecting_role`, with IS_TEMPLATE set (a CREATEDB role that does not own a database can clone it only when it is a template; on Azure Flexible Server `connecting_role` is an `azure_pg_admin` member and owns it, so it may set the flag), the `extensions` created in it as `connecting_role` (on Azure each must be in `azure.extensions`; a clone then carries them, and its `CREATE EXTENSION IF NOT EXISTS` is a no-op), CONNECT revoked from PUBLIC, and `COMMENT ON DATABASE … IS '<ownership_marker>'` written by `psql` like a role's marker. Needs `role_ownership = "installation"` and `revoke_public_connect = true`; the name must not be one of `databases`. Output `extension_template`.
- `pooler_auth_grants = { owner, database, sql }` (default null: nothing) grants a deployment's own login creators on the auth database of the pooler it sits behind. xema-deploy's roster renders `sql` (never a second copy here). `psql` runs it in `database` after `SET ROLE <owner>`, after the roles, the pool admin and `pooler_auth` (the pooler auth objects, see variables.tf), and again when the SQL, the server (host or port of `sql_connection`), `database` or `owner` changes, or a role or the pool admin is replaced. The step connects to `database` only when `owner` owns it (any other owner fails the apply first), with `search_path=pg_catalog` on both its sessions, so `sql` must qualify every name outside `pg_catalog`. When `database` does not exist yet the apply prints a `WARN` line and succeeds; the apply of the pooler's owner grants these creators later only if the deployment is listed in that owner's `secret-inputs.yaml#pgbouncer.tenants`, and otherwise grants nothing and revokes the marked roles it does not list; a creator that does not exist is printed as a `WARN` line too. Any other failure fails the apply with psql's error. Warnings are printed by a second provisioner, because Terraform hides the output of a step that reads a password.
- Every object is importable. An import does not read back a role password, so the first apply after one rotates it.

## Changing `connecting_role`

With `pooler_auth`, the auth objects run again as the new role. Before that apply, the former role (or a superuser) gives the new one `ADMIN OPTION` on the two existing roles, or the run stops at its first `ALTER ROLE`:

```sql
GRANT "<auth_user>", "<auth database owner>" TO "<new role>" WITH ADMIN OPTION;
```

The former role stays a member of the auth database's owner and can still `SET ROLE` to it: nothing revokes that. After the apply, sign in as the former role (it made that grant) or as a superuser and run:

```sql
REVOKE "<auth database owner>" FROM "<former role>" GRANTED BY "<former role>";
```

On PostgreSQL 16 and later a former role that created the owner role also holds `ADMIN OPTION` on it, granted by the server's bootstrap superuser, and can grant itself the membership again; only a superuser removes that (or drop the former role). It likewise keeps `ADMIN OPTION` on `<auth_user>` if it created it.

A former role that was itself given the two roles this way (an earlier change) keeps that membership after the `REVOKE` above. And PostgreSQL 16+ refuses `DROP ROLE` on the former role while it is the recorded grantor of the `GRANT` before the apply. For both, as a superuser, make that grant again and then remove the old ones:

```sql
GRANT "<auth_user>", "<auth database owner>" TO "<new role>" WITH ADMIN OPTION;
REVOKE "<auth_user>", "<auth database owner>" FROM "<new role>" GRANTED BY "<former role>";
-- only if the former role was itself given them:
REVOKE "<auth_user>", "<auth database owner>" FROM "<former role>" GRANTED BY "<its grantor>";
```

## Removing a database

`postgresql_database.this` has `prevent_destroy`: a plan that would drop a database is refused, whether its name left `databases` (a roster file missing, `[]`, a name moved) or the module's `count` went to 0, `terraform destroy` included. If that was a mistake, restore the list. To drop one on purpose, after a dump, in this order:

1. Take it out of the state (`terraform state list` shows the address): `terraform state rm '<module>.postgresql_database.this["<name>"]'`.
2. Remove the name from the inputs: `databases`, `database_owners`, `connect_grants`, `extensions`, and `scoped_pool_admin` if it names it.
3. Drop it on the server: `DROP DATABASE "<name>";`. Before the apply: with the database still there, the apply drops its extensions one by one, which fails where a column uses one, and a role that owns a database cannot be dropped.
4. Plan and apply.

A `removed` block cannot name one key of `databases`, so use `state rm`.

**A whole root.** Before `terraform destroy` of a root that also deletes the server, take the whole module out of the state (`terraform state rm '<module>'`): databases, roles and grants go with the server. Taking out only the databases is not enough, since a role that owns tables in a kept database cannot be dropped. Dump first. On UpCloud the server has termination protection too: follow the stack's [Teardown](../../stacks/upcloud/xema-substrate/README.md#teardown).

**Limits.** The guard is part of this module's configuration. Deleting the module call from your root, or going back to an older version of it, removes the guard, and that plan drops the databases.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `databases` | yes | The databases to ensure, by full name. |
| `connecting_role` | yes | The role the root's postgresql provider connects as — its `username`. |
| `roles` | yes | The login roles to ensure, by full name. |
| `role_options` | no | Optional per-role settings keyed by role name: create_database (CREATEDB), create_role (CREATEROLE), connection_limit (-1 = unlimited). |
| `connect_grants` | no | Which roles may reach which databases, as `role => set(database)`. |
| `database_owners` | no | The role that OWNS each database, as `database => role`. |
| `extensions` | no | The PostgreSQL extensions each database must carry, as `database => set(extension)`. |
| `role_ownership` | no | `"installation"` (default) or `"unowned"`; see above. |
| `ownership_marker` | with `"installation"` | `xema-deploy:managed deployment=<installation>`, written as every role's comment. Supplied by the deployment engine, never built here. |
| `sql_connection` | with `"installation"` | `{ host, port = 5432, database = "postgres", sslmode = "require", sslrootcert = null }` (`sslrootcert`: CA file for a verify mode, `PGSSLROOTCERT`; refused with `require`): where `psql` connects — the server the provider connects to. Without it no database session is pinned (a warning). |
| `connecting_password` | with `"installation"` or `sql_connection` | `connecting_role`'s password (sensitive), for the `psql` steps only. |
| `revoke_public_connect` | no | Revoke CONNECT from PUBLIC on every managed database. |
| `scoped_pool_admin` | no | `{ database, connection_limit = 5 }`: the scoped plane's pool admin and its database's fence; see above. |
| `extension_template` | no | `{ name, extensions = [] }`: the org database pool's extension template; see above. |
| `scoped_pool_admin_password` | with `scoped_pool_admin` | The pool admin password, from the secrets phase or the calling root (sensitive); set without `scoped_pool_admin`, a warning and nothing created. |

Outputs: `databases`, `roles`, `role_passwords`, `role_ownership_markers`, `extensions`, `extension_template`, `pool_admin_role`, `role_settings`, `connect_grants`, `sql_connection`.
