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
| `recovery_window_days` | no | Opt-in soft delete in days (1-365; `null` = off): deleted or overwritten blobs and deleted containers are recoverable that long, then gone (the erasure delay). Refused with `versioning = true`. See "Recovery window". |
| `containers` | no | Blob containers to pre-create. |
| `replication` | no | Storage redundancy: one of "LRS", "ZRS", "GRS", "GZRS". |
| `network_rules` | no | Opt-in VNet service-endpoint access, `{ virtual_network_subnet_ids }`; null (default) sets no rules. When set: `default_action = Deny`, `bypass = ["None"]`, only those subnets. Needs `public_network_access_enabled = true` and the `Microsoft.Storage` service endpoint on each subnet (not managed here). |
| `cors_rules` | no | Browser CORS rules for presigned PUT/GET, a list of `{ allowed_origins, allowed_methods, allowed_headers, exposed_headers, max_age }` rendered as `cors_rule` blocks in `blob_properties`; `[]` (default) sets none. Origins are `"*"` or `scheme://host[:port]` (no path); methods are upper-case, one of DELETE GET HEAD MERGE POST OPTIONS PUT PATCH; at most 5 rules. **`allowed_headers` and `exposed_headers` must be non-empty** (the azurerm provider requires at least one item in each; use e.g. `["*"]`), and the module refuses empty lists at plan. |
| `public_network_access_enabled` | no | Whether the account's endpoints accept traffic from the public internet (authenticated; anonymous access is... |
| `shared_access_key_enabled` | no | Allow account-key (shared key) authentication — what the platform's blob-storage adapter uses today. |
| `resource_group_name` | no | Existing resource group to create the account in. |
| `tags` | no | Tags applied to every created resource. |

## Recovery window

`recovery_window_days` (default `null`, off) turns on blob and container soft delete: a deleted or overwritten blob and a deleted container can be recovered for that many days (1-365) and are gone after it. **The number is also the erasure delay**: an erased person's file is gone for good at the latest after it. It is refused together with `versioning = true`, because versions have no end and an erased file would outlive the window. An existing account is updated in place (blob properties are not a forcing change in the `azurerm` provider).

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
