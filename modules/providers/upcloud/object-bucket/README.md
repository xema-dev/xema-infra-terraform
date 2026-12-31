# providers/upcloud/object-bucket

A bucket in a UpCloud Managed Object Storage service. Implements the [`object-bucket` contract](../../../../docs/CONTRACTS.md#object-bucket), with these limits: buckets are private, and `versioning`, `recovery_window_days` and `cors_rules` are refused (the provider resource has none of them). A deleted bucket or object cannot be recovered; keep a copy elsewhere.

The root creates the service, a user, its key and a policy limited to the buckets.

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Bucket name. |
| `service_uuid` | yes | Object storage service. |
| `endpoint` | no | S3 endpoint URL, returned as output. |

Outputs: `bucket`, `endpoint`.

## Removing

The bucket has `prevent_destroy`: UpCloud deletes a bucket with every object in it, for good. A plan that would destroy or replace it is refused: its key leaving the stack's `buckets`, a changed `name`, a replaced service (a changed `object_storage_region`), `terraform destroy`. To remove it on purpose, after copying what you need:

```sh
terraform state rm '<module>.upcloud_managed_object_storage_bucket.this'
upctl object-storage bucket delete <service-uuid> --name <bucket>
```

Then remove it from the configuration. The stack's full sequence is in [its README](../../../../stacks/upcloud/xema-substrate/README.md#teardown).
