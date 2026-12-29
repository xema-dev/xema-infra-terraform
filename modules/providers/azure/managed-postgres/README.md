# providers/azure/managed-postgres

An Azure Database for PostgreSQL Flexible Server. Databases, roles and grants are applied inside the server by [`postgres-tenancy`](../../../postgres-tenancy). Implements the [`managed-postgres` contract](../../../../docs/CONTRACTS.md#managed-postgres).

## When to use it

Use it to create the database server of the Azure substrate.

## Usage

```hcl
module "postgres" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/azure/managed-postgres?ref=v0.13.0"

  name           = "acme-dev-pg"
  region         = "westeurope"
  engine_version = "16"
  size           = "B_Standard_B2s"

  network_access      = "private"
  vpc_id              = module.cluster.vpc_id
  delegated_subnet_id = module.cluster.delegated_subnet_id

  databases       = ["acme_dev_app"]
  database_owners = { acme_dev_app = "acme_dev" }
  roles           = ["acme_dev"]
}
```

- Roles and grants need the `postgresql` provider, configured by the root from the `host`, `administrator_login` and `administrator_password` outputs, with `superuser = false` and `sslmode = "require"`.
- A `private` server answers only inside the VNet, so `terraform apply` must run from inside it (a VPN, bastion or runner). `network_access = "public"` needs explicit `public_firewall_rules`, each ending no lower than it starts and a /8 at most; `0.0.0.0`-`0.0.0.0` ("allow Azure services", which admits every Azure customer) is refused. No rule is created on a `private` or `private_endpoint` server, but a range refused for a public one is refused there too: the same value would open the database the day the server is made public.
- `node_count` is `1`, or `2` for zone-redundant HA.
- `ca_certificate` is the two public roots Microsoft documents (DigiCert Global Root G2, Microsoft RSA Root CA 2017), from [`postgres-public-roots`](../postgres-public-roots/README.md).
- Passwords are generated and kept in state. Set `generate_administrator_password = false` to supply your own.
- The `azurerm` provider is configured by the root.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Flexible Server name (3-63 chars, lowercase letters, digits, hyphens; globally unique as <name>.postgres.da... |
| `region` | yes | Azure location (e.g, "westeurope"). |
| `engine_version` | yes | Major Postgres version (e.g, "16"). |
| `size` | yes | Flexible Server SKU name (e.g, "B_Standard_B2s", "GP_Standard_D2ds_v5"). |
| `node_count` | no | 1 = single zone; 2 = zone-redundant high availability with one standby. |
| `vpc_id` | no | Virtual network id to link the private DNS zone to (the network the clients live in). |
| `network_access` | no | How the server is reached: "private" (VNet-injected via delegated_subnet_id + a private DNS zone; no publ... |
| `delegated_subnet_id` | no | Id of a subnet delegated to Microsoft.DBforPostgreSQL/flexibleServers (providers/azure/cluster exposes one... |
| `private_dns_zone_name` | no | Name of the private DNS zone created for a private server. |
| `private_dns_zone_id` | no | Id of an EXISTING private DNS zone for a private server, owned outside this module (e.g, by an enterprise l... |
| `public_firewall_rules` | no | Firewall rules for a PUBLIC server, keyed by a stable id: { start_ip_address, end_ip_address }. Not created otherwise; the range limits still apply. |
| `storage_mb` | no | Storage in MB when the server is created (Azure accepts fixed steps: 32768, 65536, 131072, …). A later change does nothing: [Storage](#storage). |
| `auto_grow_enabled` | no | Let Azure grow storage automatically when it fills. |
| `backup_retention_days` | no | Backup retention in days (7-35). |
| `geo_redundant_backup_enabled` | no | Replicate backups to the paired region. |
| `zone` | no | Availability zone for the primary ("1", "2", "3"). |
| `administrator_login` | no | Server administrator login. |
| `generate_administrator_password` | no | Generate the administrator password with random_password (exposed as the sensitive administrator_password o... |
| `administrator_password` | no | Server administrator password, used when generate_administrator_password = false. |
| `databases` | no | Logical databases to ensure exist on the server. |
| `database_owners` | no | The role that OWNS each database, as `database => role` (both must be in `databases` / `roles`). |
| `connect_grants` | no | Which roles may reach which databases, as `role => set(database)`; a role absent reaches nothing. |
| `roles` | no | Logical login roles to ensure exist on the server, created through the cyrilgdn/postgresql provider (module... |
| `ownership_marker` | with `roles` or `databases` | `xema-deploy:managed deployment=<installation>`, every role's comment ([`postgres-tenancy`](../../../postgres-tenancy)). `psql` must be on the PATH of the host running the apply. |
| `role_ownership` | no | `"installation"` (default) or `"unowned"`. `"unowned"` is for roles that belong to no Xema installation: `ownership_marker` must then be null and no role is stamped (`psql` still runs, to pin the provider's sessions in each database). Unowned roles are never adopted by any installation. |
| `sql_host` | no | The host the root's postgresql provider connects to, for the `psql` steps. Empty means the server's FQDN. |
| `role_options` | no | Optional per-role settings keyed by role name: create_database (CREATEDB), create_role (CREATEROLE), connection_limit (-1 = unlimited). |
| `parameters` | no | PostgreSQL server parameters, name to value. Empty (default) sets none. A static parameter such as `max_connections` restarts the server when it changes. `azure.extensions` is refused: `extensions` owns it. |
| `extensions` | no | PostgreSQL extensions to allow-list on the server (the azure.extensions server parameter, which CREATE EXTE... |
| `resource_group_name` | no | Existing resource group to create the server in. |
| `tags` | no | Tags applied to every created resource. |

Outputs: `cluster_id`, `host`, `port`, `uri`, `ca_certificate`, `administrator_login`, `administrator_password`, `role_settings`, `role_passwords`, `role_ownership_markers`, `databases`, `resource_group_name`, `private_dns_zone_id`, `connect_grants`, `extension_template`, `public_firewall_rules`.

## Storage

`storage_mb` is the size at creation. Auto-grow (`auto_grow_enabled`, on by default) raises the disk by itself, and Azure cannot shrink one, so the module ignores the value on an existing server: it no longer resizes anything. To make a disk larger by hand, and on every server with auto-grow off:

```sh
az postgres flexible-server update --resource-group <resource-group> --name <name> --storage-size <GiB>
```

## Removing a server

The server has `prevent_destroy`: a plan that would destroy or replace it (a changed `name`, `region` or network, the module's `count` set to 0, `terraform destroy`) is refused. First decide which you mean: **keep** the server and stop managing it here, or **delete** it with its data.

### Keep the server and hand it over

Nothing is deleted: the commands change the state, after the passwords that live only there are saved. Follow them in order, run `terraform state list` for your addresses, and apply nothing until the configuration is changed. `P` is the module path in front of them: empty when your root is the stack or holds the module call, `module.substrate.` when your root calls the stack as `module "substrate"` (as `examples/azure` does).

```sh
P=''                                  # or 'module.substrate.'
M="${P}module.postgres[0]"            # the stack; your own module call: M="${P}module.postgres"
VAULT=<vault name>                    # the vault that keeps the password; consume mode reads it there
NAME=postgres-admin-password          # the stack input postgres_admin_password_secret_name, this is its default

# 1. Save the admin password, without printing it. In a private vault, run this where apply runs.
PW=$(terraform state pull | jq -j --arg m "$M" '.resources[] | select(.module == $m and .type == "azurerm_postgresql_flexible_server" and .name == "this") | .instances[0].attributes.administrator_password')
[ -n "$PW" ] && printf %s "$PW" | az keyvault secret set --vault-name "$VAULT" --name "$NAME" --file /dev/stdin --output none && echo saved
unset PW
# Go on only after "saved".

# 2. A copy of the whole state, for anything you find missing later. It holds every secret: store it safely.
(umask 077; terraform state pull > state-before-handover.tfstate)

# 3. Note the id and the fqdn.
terraform state show "$M.azurerm_postgresql_flexible_server.this"
```

**A module call of your own.** If you go on managing the databases and roles with your own [`postgres-tenancy`](../../../postgres-tenancy) call, `terraform state mv "$M.module.tenancy[0]" 'module.<your_tenancy_call>'`; if not, save the role passwords first (output `role_passwords`). Then `terraform state rm "$M"` and remove the module call.

**The Azure stack** (`stacks/azure/xema-substrate`): the server becomes a consumed one ([Consume mode](../../../../stacks/azure/xema-substrate/README.md#consume-mode)).

```sh
# 4. Databases and roles. With platform_databases = [] consume mode manages none: leave this out,
#    and save what you need from the postgres_role_passwords output before step 5.
terraform state mv "$M.module.tenancy[0]" "${P}module.postgres_tenancy[0]"
# 5. The server, its firewall rules and parameters, and what the module created around it.
terraform state rm "$M"
# 6. Each only if `terraform state list` shows it: the vault secret, the generated password, the private endpoint.
terraform state rm "${P}module.secrets_backend[0].azurerm_key_vault_secret.this[\"$NAME\"]"
terraform state rm "${P}random_password.postgres_admin[0]"
terraform state rm "${P}module.private_endpoint[\"postgres\"]"
```

7. Set `enable_managed_postgres = false`, `existing_postgres_host` (the fqdn), `existing_postgres_server_id` (the id, exactly as shown: another spelling replaces the extension databases), `existing_postgres_admin_login = "pgadmin"` and `existing_postgres_admin_password_key_vault_id` (the resource id of `VAULT`). Leave `platform_databases` as it is.
8. Plan. **Apply only a plan with 0 to destroy.** The stack's `postgres_host`, `postgres_port` and `postgres_uri` outputs are null from then on.

### Delete the server for good

> **This deletes the databases and their backups.** To move a stack to another, existing server, or to stop managing this one, use the section above: step 3 here deletes the server.

1. Dump the databases.
2. Take the server and what lives in it out of the state:

   ```sh
   terraform state rm 'module.postgres'        # in a stack: 'module.postgres[0]'; under module "substrate": 'module.substrate.module.postgres[0]'
   ```

   In a stack with extension `managed_databases` claims, also `terraform state rm` their database, role and grant resources (`terraform state list` shows them as `extension`), and remove the claims.

3. Delete it in Azure: `az postgres flexible-server delete --resource-group <resource-group> --name <name>`. A resource group, DNS zone or password this module created stays; delete it there too.
4. Remove the module call, or the next apply creates a new server. In a stack: `enable_managed_postgres = false` with `platform_databases = []` and no `existing_postgres_*` input, so that it consumes nothing. For `terraform destroy` of a whole root, do steps 1 to 3 first.
