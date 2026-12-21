# providers/azure/object-bucket

An Azure storage account (StorageV2, TLS 1.2+, HTTPS only) for application blob storage, with optional pre-created containers. Implements the [`object-bucket` contract](../../../../docs/CONTRACTS.md#object-bucket). For Terraform state use [`state-bucket`](../state-bucket).

## When to use it

Use it for application blobs. The contract's bucket is the storage account, and `endpoint` is its primary Blob endpoint. Containers are optional: pre-create them only if the runtime identity cannot.

## Usage

```hcl
module "bucket" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/azure/object-bucket?ref=v0.13.0"

  name        = "acmedevblob"
  region      = "westeurope"
  versioning  = true
  replication = "ZRS"
  containers  = ["acme-dev-uploads"]
}
```

`name` is 3-24 lowercase alphanumerics and globally unique. `acl` is `private` (default) or `public-read`. `replication` is `LRS`, `ZRS`, `GRS` or `GZRS`. Shared-key auth is on by default. The `azurerm` provider is configured by the root.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Storage account name: 3-24 lowercase letters/digits, globally unique across Azure. |
| `region` | yes | Azure location (e.g, "westeurope"). |
| `acl` | no | Canned ACL: "private" (containers private, no anonymous access) or "public-read" (containers readable a... |
| `versioning` | no | Enable blob versioning on the account. |
| `recovery_window_days` | no | Opt-in soft delete in days (1-365; `null` = off): deleted or overwritten blobs and deleted containers are recoverable that long, then gone (the erasure delay). Refused with `versioning = true` unless `immutable_audit` is set. See "Recovery window". |
| `immutable_audit` | no | Opt-in immutable audit store, `{ retention_days, locked, allow_protected_append_writes, create_writer_role }`; null (default) sets none. See "Immutable audit store". |
| `containers` | no | Blob containers to pre-create. |
| `replication` | no | Storage redundancy: one of "LRS", "ZRS", "GRS", "GZRS". |
| `network_rules` | no | Opt-in VNet service-endpoint access, `{ virtual_network_subnet_ids }`; null (default) sets no rules. When set: `default_action = Deny`, `bypass = ["None"]`, only those subnets. Needs `public_network_access_enabled = true` and the `Microsoft.Storage` service endpoint on each subnet (not managed here). |
| `cors_rules` | no | Browser CORS rules for presigned PUT/GET, a list of `{ allowed_origins, allowed_methods, allowed_headers, exposed_headers, max_age }` rendered as `cors_rule` blocks in `blob_properties`; `[]` (default) sets none. Origins are `"*"` or `scheme://host[:port]` (no path); methods are upper-case, one of DELETE GET HEAD MERGE POST OPTIONS PUT PATCH; at most 5 rules. **`allowed_headers` and `exposed_headers` must be non-empty** (the azurerm provider requires at least one item in each; use e.g. `["*"]`), and the module refuses empty lists at plan. |
| `public_network_access_enabled` | no | Whether the account's endpoints accept traffic from the public internet (authenticated; anonymous access is... |
| `shared_access_key_enabled` | no | null (default) = true; false for an `immutable_audit` account, where true is refused. Allow account-key (shared key) authentication — what the platform's blob-storage adapter uses today. |
| `resource_group_name` | no | Existing resource group to create the account in. |
| `tags` | no | Tags applied to every created resource. |

## Immutable audit store

`immutable_audit = { retention_days = 365 }` (default `null`, off) makes the account a WORM audit store: Azure version-level immutability with a default time-based retention of `retention_days` (1-146000) on every blob version, so a blob or version cannot be overwritten or deleted until its retention ends. It needs `versioning = true` (the module refuses otherwise) and may be combined with `recovery_window_days`. It lives in this module, not a second one, because it is one account setting plus one role on the same account.

- **New account only.** Azure enables version-level immutability at account creation: adding `immutable_audit` to an existing account replaces it. Use a dedicated account; the policy covers every container in it. Do not combine with point-in-time restore (not set by this module), hierarchical namespace, NFS or SFTP.
- **Unlocked by default** (`locked = false`): the policy can be shortened or removed, so a test environment can be torn down (delete its blobs, containers, then the account). `locked = true` cannot be reverted and is refused at creation (the `azurerm` provider fails the plan: the initial state must be Unlocked): apply unlocked, check, then set it `true`, which updates the account in place (dev first, then prod). After that the retention can only be extended, and setting `locked` back to `false` makes the provider replace the account. **Until `locked = true`, the audit writer's `runAsSuperUser` can shorten or clear the version policies, so protection against a compromised writer starts only when the policy is locked.**
- **Role.** `audit_writer_role_definition_id` is a custom role scoped to the account: action `containers/read`; data actions `blobs/read`, `blobs/write` and `blobs/immutableStorage/runAsSuperUser/action` (the only immutability data action Azure has, there is no setImmutabilityPolicy action; it sets a policy on a single blob version and can also clear an unlocked one). No delete and no `containers/write`: Terraform creates the container, and a client calling create-if-not-exists on an existing container may get 403 instead of 409. Creating the role needs `Microsoft.Authorization/roleDefinitions/write` on the account; assign it with `azurerm_role_assignment`.
- **No public read, no account key.** An `immutable_audit` account refuses `acl = "public-read"` and `shared_access_key_enabled = true`; with `shared_access_key_enabled` unset the key is off (the writer authenticates with its Entra identity, so `primary_access_key` is of no use). Other accounts keep the key on by default, as before.
- **Role defined in another root.** The pipeline identity that applies the account often cannot create role definitions (`Microsoft.Authorization/roleDefinitions/write`): then the account applies and the role is refused with a 403 on every later apply. Set `create_writer_role = false`: the module creates no role and `audit_writer_role_definition_id` is null. In the privileged root, define the role from the `audit_writer_role` output (`name`, `actions`, `data_actions`, `not_actions`, `not_data_actions`, `assignable_scopes`; one local feeds both this output and the module's own role, so they never differ) in an `azurerm_role_definition`, and assign it to the writer in the storage root with `azurerm_role_assignment` at the account scope, by the privileged root's `role_definition_resource_id` (passed to the storage root as an input or read with a data source), not by name: a name can match a different role. **A new account that starts with `create_writer_role = false`:** use the output as it is, name included. **An existing account flipping `true` to `false`:** the module's own role still has the output's name (`<name>-audit-writer`), and two roles cannot share it, so in the privileged root define the role from the output under a different name, for example `merge(module.<x>.audit_writer_role, { name = "<name>-audit-writer-external" })`. Then, in this order: assign the external role to the writer by its `role_definition_resource_id`; confirm the writer works; remove the assignment of the module's role (Azure refuses to delete a role definition that still has assignments); set `create_writer_role = false`, so the module deletes its own role. The writer keeps access throughout. **`false` to `true`:** delete or rename the external `<name>-audit-writer` role first, or the module's role definition conflicts with it by name.
- `allow_protected_append_writes = true` lets a writer append blocks to an append blob under retention.

## Recovery window

`recovery_window_days` (default `null`, off) turns on blob and container soft delete: a deleted or overwritten blob and a deleted container can be recovered for that many days (1-365) and are gone after it. **The number is also the erasure delay**: an erased person's file is gone for good at the latest after it. It is refused together with `versioning = true` (unless `immutable_audit` is set, which keeps versions for its own retention), because versions have no end and an erased file would outlive the window. Azure itself allows soft delete with versioning; the refusal protects the erasure delay. An existing account is updated in place (blob properties are not a forcing change in the `azurerm` provider).

```sh
# one blob deleted
az storage blob undelete --account-name <name> --container-name <c> --name <blob> --auth-mode login
# one blob overwritten: earlier content is listed as snapshots, copy one back
az storage blob list --account-name <name> --container-name <c> --include s --auth-mode login
az storage blob copy start --account-name <name> --destination-container <c> --destination-blob <blob> \
  --source-uri "https://<name>.blob.core.windows.net/<c>/<blob>?snapshot=<time>" --auth-mode login
# one container deleted
az storage container list --account-name <name> --include-deleted --auth-mode login
az storage container restore --account-name <name> --name <c> --deleted-version <version> --auth-mode login
```

**An account that ever ran with `versioning = true` keeps its old versions.** Switching versioning off (or never setting it here) does not delete the versions already stored, and soft delete does not end them: they stay with no end, so the erasure delay does not hold for them. Per Microsoft's documentation, after versioning is disabled the versions can still be listed, read and deleted by version id, and deleting a previous version only soft-deletes it, so it is permanently gone after the delete plus this window. Before relying on the number, list and delete them:

```sh
az storage blob list --account-name <name> --container-name <c> --include v --auth-mode login \
  --query "[?versionId!=null && isCurrentVersion!=true].[name,versionId]" -o tsv
az storage blob delete --account-name <name> --container-name <c> --name <blob> --version-id <versionId> --auth-mode login
```

It does **not** protect against losing the storage account itself: keep a copy elsewhere.

Outputs: `bucket`, `endpoint`, `account_name`, `account_id`, `primary_blob_endpoint`, `primary_access_key`, `container_names`, `resource_group_name`.
