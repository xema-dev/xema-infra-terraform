# providers/upcloud/object-bucket

A bucket in a UpCloud Managed Object Storage service. Implements the [`object-bucket` contract](../../../../docs/CONTRACTS.md#object-bucket), with these limits: buckets are private, and `versioning`, `recovery_window_days` and `cors_rules` are refused (the provider resource has none of them). A deleted bucket or object cannot be recovered; keep a copy elsewhere.

The root creates the service, a user, its key and a policy limited to the buckets.

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Bucket name. |
| `service_uuid` | yes | Object storage service. |
| `endpoint` | no | S3 endpoint URL, returned as output. |

Outputs: `bucket`, `endpoint`.
