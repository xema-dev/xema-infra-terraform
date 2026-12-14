# providers/digitalocean/object-bucket

A DigitalOcean Spaces bucket for application object storage. Implements the [`object-bucket` contract](../../../../docs/CONTRACTS.md#object-bucket). For Terraform state use [`state-bucket`](../state-bucket).

## Usage

```hcl
module "bucket" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/digitalocean/object-bucket?ref=v0.13.0"

  name       = "acme-prod-artifacts"
  region     = "fra1"
  versioning = true
}
```

`acl` is `private` (default) or `public-read`. `endpoint` is `https://<region>.digitaloceanspaces.com`. `region` is not validated against a fixed list. The `digitalocean` provider is configured by the root.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Globally-unique Spaces bucket name. |
| `region` | yes | DO Spaces region slug. |
| `acl` | no | Canned ACL: one of "private" or "public-read". |
| `versioning` | no | Enable object versioning on the bucket. |
| `recovery_window_days` | no | Opt-in, 1-365 (`null` = off): enables versioning and expires noncurrent versions after that many days, so deleted or overwritten objects are recoverable that long, then gone (the erasure delay). See "Recovery window". |
| `cors_rules` | no | Browser CORS rules for presigned PUT/GET, a list of `{ allowed_origins, allowed_methods, allowed_headers, exposed_headers, max_age }`; `[]` (default) creates no `digitalocean_spaces_bucket_cors_configuration`. Origins are `"*"` or `scheme://host[:port]` (no path); methods are upper-case, one of GET PUT DELETE POST HEAD. `max_age` 0 leaves the preflight cache unset. |

## Recovery window

`recovery_window_days` (default `null`, off) turns versioning on and adds a lifecycle rule that expires noncurrent versions after that many days (1-365). A deleted or overwritten object can be restored until then and is gone after it. **The number is also the erasure delay**: an erased person's file is gone for good at the latest after it. `versioning = true` without the window keeps versions with no end, as before. An existing bucket is updated in place (only `region` forces a new bucket in the provider's `digitalocean_spaces_bucket`).

```sh
# list the versions of one key, then restore an earlier one by copying it over the key
aws s3api list-object-versions --endpoint-url https://<region>.digitaloceanspaces.com --bucket <name> --prefix <key>
aws s3api copy-object --endpoint-url https://<region>.digitaloceanspaces.com --bucket <name> --key <key> \
  --copy-source "<name>/<key>?versionId=<id>"
# a deleted object: remove its delete marker, the previous version is current again
aws s3api delete-object --endpoint-url https://<region>.digitaloceanspaces.com --bucket <name> --key <key> --version-id <delete-marker-id>
```

Unsetting the window (back to `null`) removes the expiry rule and only suspends versioning (a Spaces bucket can never return to unversioned), so noncurrent versions that have not yet expired then stay with no end. Wait out the window before unsetting it, or delete them:

```sh
aws s3api list-object-versions --endpoint-url https://<region>.digitaloceanspaces.com --bucket <name> \
  --query 'Versions[?IsLatest==`false`].[Key,VersionId]' --output text
aws s3api delete-object --endpoint-url https://<region>.digitaloceanspaces.com --bucket <name> --key <key> --version-id <id>
```

Spaces has no soft delete for a whole bucket: **a deleted bucket cannot be recovered**, and losing the bucket or the account loses everything. Keep a copy elsewhere.

Outputs: `bucket`, `endpoint`.
