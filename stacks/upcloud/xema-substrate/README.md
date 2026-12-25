# stacks/upcloud/xema-substrate

The substrate of one Xema installation on UpCloud: private network, Managed Kubernetes, Managed PostgreSQL with its roles and databases, object storage with one key limited to its buckets, the shared-storage class and the workload namespaces. It returns the `substrate` map ([`docs/CONTRACTS.md`](../../../docs/CONTRACTS.md#binding-contract)).

Requires OpenTofu or Terraform 1.11 or later, and `psql` on the machine that applies.

## Usage

```hcl
module "substrate" {
  source = "github.com/xema-dev/xema-infra-terraform//stacks/upcloud/xema-substrate?ref=vX.Y.Z"

  deployment_name         = "acme-prod"
  region                  = "de-fra1"
  object_storage_region   = "europe-2"
  kubernetes_version      = "1.34"
  control_plane_plan      = "<production plan from `upctl kubernetes plans`>"
  node_pools              = { generic = { size = "<server plan>", node_count = 2 } }
  api_allowed_addresses   = ["203.0.113.10/32"]
  postgres_engine_version = "17"
  postgres_size           = "<compute plan>"
  postgres_storage_gib    = 50

  platform_databases        = ["acme_prod_identity"]
  postgres_roles            = ["acme_prod"]
  postgres_database_owners  = { acme_prod_identity = "acme_prod" }
  postgres_ownership_marker = "xema-deploy:managed deployment=acme-prod"
  # The machine that applies, while it does the SQL steps.
  postgres_allowed_addresses = ["203.0.113.10/32"]

  buckets             = ["artifacts"]
  workload_namespaces = ["acme-prod"]
}
```

Size names, plan names, regions and the account's rights are not checked by `validate`.

## Behaviour

- **Credentials.** Cluster credentials are read with an ephemeral resource on every run and are never saved. For a deployer kubeconfig, set `cluster_endpoint` and `cluster_ca_certificate_b64` (both non-secret) once the cluster exists; while empty, `substrate.cluster_identity` is `null`.
- **Pause.** `running = false` sets the node groups to 0 nodes. The control plane, database, disks, load balancers and object storage stay, and stay billed.
- **Database access.** Private by default. SQL steps need a route: `postgres_allowed_addresses`, or run inside the private network. `substrate.postgres_host` is always the private host. SQL steps use `sslmode=require` (certificate not checked); `postgres_sql_tls = { sslmode = "verify-full", ca_file = "..." }` checks it against the CA you fetch from UpCloud's database certificate API (the file must exist on the applying machine; `ca_file` with `require` is refused).
- **Pool admin.** `postgres_scoped_pool_admin = { database = "acme_prod_biomes" }` with `postgres_scoped_pool_admin_password` (generate it in the calling root, for example with `random_password`) creates `<database>_pool_admin` and fences that database, which must be in `platform_databases` with an owner; `postgres_role_passwords` then carries its password too (modules/postgres-tenancy).
- **State.** Database admin and role passwords and the bucket secret key are stored in Terraform state: protect the state backend (private, encrypted, restricted access).
- **Database names** are used verbatim, as on DigitalOcean.
- **Buckets** are private; no versioning, expiry or CORS. A deleted object cannot be recovered.
- **Delete.** The database refuses deletion until `postgres_termination_protection = false`, and deleting it erases its backups: take your own dump first. Before `destroy`, delete the cluster's LoadBalancer services and persistent volumes; the storage class keeps disks otherwise.
- **Not managed here:** DNS zone, identity realm, extension claims.

Outputs: `substrate`, `buckets`, `blob_endpoint`, `blob_region`, and the sensitive `postgres_uri`, `postgres_role_passwords`, `blob_access_key_id`, `blob_secret_access_key`, `deployer_kubeconfig`.
