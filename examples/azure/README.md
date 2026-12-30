# Example: Azure substrate root

A runnable root that calls [`stacks/azure/xema-substrate`](../../stacks/azure/xema-substrate) with placeholder values. Copy it into your own private root and replace the placeholders. `main.tf` pins the stack by release tag.

## Files

| File | Purpose |
| --- | --- |
| `main.tf` | calls `module "substrate"`, declares the partial `azurerm` backend and the outputs |
| `variables.tf` | every input passed through to the stack |
| `terraform.tfvars.example` | greenfield placeholder values |
| `consume.tfvars.example` | consume-mode placeholders: cloud infrastructure disabled, existing cluster read by name |
| `backend.hcl.example` | Azure Storage backend configuration |
| `ci/`, `tests-mock/` | this repository's CI only: plans each sample against the checkout; a copy does not need them |

## Decisions this composition encodes

`terraform.tfvars.example` states each of these explicitly; change one on purpose, not by omission.

- **Network policy engine:** `cluster_network_policy_engine = "cilium"`. NetworkPolicies have no effect without an engine; changing it on an existing cluster recreates the cluster.
- **One vault per secret boundary:** `secret_store_boundaries`, one boundary per environment, so one environment can never read another's secrets. Derived vault names must be 24 characters or fewer (checked at plan); fix them before the first apply, since a rename destroys the vault.
- **Externally managed RBAC:** `manage_role_assignments = false` when your guardrails forbid the pipeline writing role assignments. Plan, apply with it false, have a person grant the `required_role_assignments` output, then apply again; the steps are in the [stack README](../../stacks/azure/xema-substrate/README.md#externally-managed-rbac).
- **Extension template:** `postgres_extension_template` (`{ name, extensions }`) comes from the deployment engine's Terraform roster, like `platform_databases`; set, the org database pool can clone it to create org databases.
- **Scoped Postgres plane:** `postgres_scoped_pool_admin` names the database and where the deployment's secrets phase wrote the minted password, so that phase runs before this apply.
- **Postgres extensions:** `postgres_extensions` is the union of the sealed lock's `biomes[].serviceDatabaseExtensions`, emitted by the deployment engine's `postgres-tfvars` command (below), written to the server's `azure.extensions`.
- **Postgres size:** `azure_sizing.postgres_sku_name`; the tfvars comment gives usable connections per SKU and when to move up. PgBouncer is installed by the deployment, not by this Terraform.
- **VM sizes:** Intel `D*s_v5` node pools in `node_pools`; AMD sizes may be unavailable in some region and zone pairs, so check `az vm list-skus` before choosing a zone.

Each decision's behaviour is tested in the stack's and modules' own mock tests: `stacks/azure/xema-substrate/tests-mock/role_assignments.tftest.hcl` (externally managed RBAC), `modules/providers/azure/managed-postgres/tests-mock/parameters.tftest.hcl` (extensions and parameters), `modules/providers/azure/vault-names/tests/vault_names.tftest.hcl` (vault name limits) and `modules/providers/azure/network-policy-engine/tests/engine.tftest.hcl` (the engine).

## Postgres demand from the deployment

`postgres_extensions` and `postgres_required_connections` come from xema-deploy, never typed. In a xema-deploy checkout:

```sh
node scripts/postgres-tfvars.mjs --deployment acme-prod > postgres.auto.tfvars.json   # or: pnpm report:postgres-tfvars --deployment acme-prod
```

Copy `postgres.auto.tfvars.json` next to this example; Terraform and OpenTofu auto-load `*.auto.tfvars.json`.

- `postgres_extensions`: the sorted union of the extensions the bootstrap generator creates; written to the server's `azure.extensions` allow-list.
- `postgres_required_connections`: database-capacity's required connection count, including the reserve and the roll surge. It is a guard: when set and `postgres_parameters.max_connections` is below it, the plan is refused with both numbers. The fix is a larger `azure_sizing.postgres_sku_name` and a `max_connections` of at least the required count. The stack knows no SKU's default `max_connections`, so with no explicit `max_connections` nothing is checked. Null (default) checks nothing.
- The command needs a `postgres.capacity` ledger that lists the deployment; without it, it refuses. See xema-deploy `docs/db-connection-budget.md`.

## Usage

```sh
cp terraform.tfvars.example terraform.tfvars   # or consume.tfvars.example
cp backend.hcl.example      backend.hcl
# edit both, replacing every placeholder

az login && az account set --subscription <id>
export TF_VAR_key_vault_secrets='{"postgres-app-password":"..."}'
terraform init -backend-config=backend.hcl
```

The state account must already exist; bootstrap it with [`providers/azure/state-bucket`](../../modules/providers/azure/state-bucket).

- **Greenfield:** the `kubernetes`, `helm` and `postgresql` providers connect to resources the stack creates, so apply in phases. First `terraform apply -target=module.substrate.module.cluster -target=module.substrate.module.postgres -target=module.substrate.module.dns -target=module.substrate.module.blob -target=module.substrate.module.secrets_backend`, then `terraform apply`. After the Helm bring-up, set `enable_identity_realm = true` and apply again. The operator must reach the Postgres server (private access needs a VPN, bastion or runner in the VNet).
- **Consume:** with `enable_cluster = false` the cluster is read by name and one `terraform apply` is enough. Run it where `existing_postgres_host` resolves.
- **Existing infrastructure:** follow [`docs/import-runbook.md`](../../docs/import-runbook.md).

The `network` input comes from [`examples/azure-foundation`](../azure-foundation): apply it first and paste its `network` output into `terraform.tfvars`.

`platform_databases` and `workload_namespaces` have no default; the tfvars examples show one answer. `postgres_ownership_marker` has no default either: it is emitted with `platform_databases` by the deployment engine's `--terraform-roster`, never typed. See the [stack README](../../stacks/azure/xema-substrate/README.md) for derived names and the names you can override.

`cluster_authorized_ip_ranges` has no default: write your own address and your runner's. `[]` leaves the Kubernetes API of a created cluster open to every address, and the plan warns.
