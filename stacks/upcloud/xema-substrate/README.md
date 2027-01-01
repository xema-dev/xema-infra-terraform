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

## One node

[`one-node.tfvars.example`](one-node.tfvars.example) is the smallest installation: one 48 GB server, a single database without standby, one bucket. Growing it changes `node_count` of the same node group; a larger `postgres_size` changes the same database.

- **Shared files.** The example sets `rwx_backend = "file_storage"`: claims on `nfs-rwx-storage` are directories on one UpCloud File Storage share, which every node mounts through `csi-driver-nfs`. Put shared files on that class from the first install: the default UpCloud classes are attached to one server at a time. The other backend, `block_volume` (the stack's default), serves each claim from an NFS server pod on its own block volume. Changing the backend of an installation replaces the driver and the StorageClass and moves no file.
- **What deletes File Storage.** `destroy`, `enable_rwx_storage = false`, a change of `rwx_backend` from `file_storage` and a change of `region` (the provider replaces the service when its zone changes) each delete the service with every file on it. The provider has no termination protection for it, and this stack sets no guard: HashiCorp Terraform does not accept a variable in `lifecycle.prevent_destroy`. Read the plan, and copy the files first.
- **`destroy`** needs the steps of [Teardown](#teardown).
- **A guard in your own root (OpenTofu 1.12 or later only).** A root that calls this stack as a module can refuse such a plan, `destroy` included. HashiCorp Terraform cannot read these lines.

  ```hcl
  variable "protect_shared_files" {
    type    = bool
    default = true
  }

  resource "terraform_data" "shared_files_guard" {
    # One while there is a File Storage: removed or replaced, and so refused,
    # when that File Storage goes away or changes.
    count            = length(module.substrate.file_storage_ids)
    triggers_replace = module.substrate.file_storage_ids[count.index]

    lifecycle {
      prevent_destroy = var.protect_shared_files
    }
  }
  ```

  - **When it refuses, never use `-exclude`**, although OpenTofu's message suggests it: an apply that excludes the guard deletes the files.
  - These also go past it and delete the files: `apply -target=module.substrate`, `tofu state rm` of the guard, and removing the block. A guard added in the same change that deletes the files refuses nothing: apply the guard first, alone.
  - Set `protect_shared_files = false` only for the one apply that is meant to delete the files. A File Storage that was deleted outside Terraform is refused too when the plan creates it again: that apply needs `false` as well.
- **File Storage cost.** At least 250 GB, EUR 0.15 per GB and month on UpCloud's product page, billed by the hour with at most 672 hours a month: about EUR 0.06 an hour for 250 GB.
- **File Storage has no backup.**
- **Who reaches the files.** The share is protected by network address alone: its access rule admits the whole private network read and write, and every claim is a directory on it. A pod that reaches the share over the network, or declares an inline `nfs` volume, reaches the files of every claim in every namespace.
  - Put no other machine in the private network, and give it a `network_cidr` of its own.
  - Every pod that runs untrusted code (the platform's agent sandboxes) must be refused egress to TCP port 2049 of the share address, the sixth from the end of `network_cidr` (`10.0.0.250` by default). The driver mounts from the node, so claims keep working. This stack installs no such rule.
  - Keep the driver's `feature.enableInlineVolume` at its default, `false`: the `restricted` level permits inline `csi` volumes.
  - The right to create PersistentVolumes also reaches the whole share: keep it from tenants.
  - A NetworkPolicy does not cover inline `nfs` volumes, which the node mounts: refuse them by admission (the `restricted` Pod Security level does).
- **Claims on File Storage.** A deleted claim leaves its directory, which keeps using space. Claim sizes are not enforced. The number of inodes is fixed when the service is created.
- **Share address.** It must be free on an existing network. A `/29` gives `.2`, which is likely taken.
- **Volumes per server.** UpCloud's CSI driver allows 14 volumes on a node. A claim on File Storage uses none; every block claim uses one.
- **Kubernetes update.** A plan does not apply a changed `kubernetes_version`; upgrade in the control panel. UpCloud's rolling strategy adds a new node before draining the old one; its manual strategy upgrades the control plane only. Either way a workload with a single replica stops while its node is drained.
- **Lost server.** UpCloud replaces a node that stays `NotReady` only where node health checks are on. They are off by default and the provider cannot set them: turn them on in the control panel. UpCloud does not document how long volumes take to reattach to the new node.
- **Another server size.** A changed `size` of a pool deletes its node group before the new one exists. To keep running, add a pool with a new key, apply, drain the old node, then remove the old pool.
- **Control plane.** A changed `control_plane_plan` replaces the cluster.

After a manual upgrade, which is UpCloud's default strategy, the nodes keep the old version until each node group is replaced.

Not proven on a live account: that a pod mounts an `nfs-rwx-storage` claim (the NFS client on the nodes for `block_volume`; File Storage in the zone and the driver writing to the share for `file_storage`), and that `CLOUDNATIVE-8xCPU-48GB` is the plan name the node group accepts.

## Behaviour

- **Credentials.** Cluster credentials are read with an ephemeral resource on every run and are never saved. For a deployer kubeconfig, set `cluster_endpoint` and `cluster_ca_certificate_b64` (both non-secret) once the cluster exists; while empty, `substrate.cluster_identity` is `null`.
- **Pause.** `running = false` sets the node groups to 0 nodes. The control plane, database, disks, load balancers and object storage stay, and stay billed.
- **Database access.** Private by default. SQL steps need a route: `postgres_allowed_addresses`, or run inside the private network. `substrate.postgres_host` is always the private host. SQL steps use `sslmode=require` (certificate not checked); `postgres_sql_tls = { sslmode = "verify-full", ca_file = "..." }` checks it against the CA you fetch from UpCloud's database certificate API (the file must exist on the applying machine; `ca_file` with `require` is refused).
- **Pool admin.** `postgres_scoped_pool_admin = { database = "acme_prod_biomes" }` with `postgres_scoped_pool_admin_password` (generate it in the calling root, for example with `random_password`) creates `<database>_pool_admin` and fences that database, which must be in `platform_databases` with an owner; `postgres_role_passwords` then carries its password too (modules/postgres-tenancy).
- **State.** Database admin and role passwords and the bucket secret key are stored in Terraform state: protect the state backend (private, encrypted, restricted access).
- **Database names** are used verbatim, as on DigitalOcean.
- **Buckets** are private; no versioning, expiry or CORS. A deleted object cannot be recovered.
- **Delete.** See [Teardown](#teardown).
- **Not managed here:** DNS zone, identity realm, extension claims.

## Teardown

Deletes the installation and everything in it, for good. A plain `terraform destroy` is refused (databases, buckets, the database's termination protection). In order:

1. Copy what you want to keep: database dumps (deleting the server erases its backups), bucket objects, shared files.
2. In the cluster, delete the LoadBalancer services (the cluster created those load balancers, Terraform does not know them) and note the volumes: UpCloud's storage classes keep the disks.

   ```sh
   kubectl get svc -A | grep LoadBalancer
   kubectl delete service -n <namespace> <name>
   kubectl get pv -o custom-columns=NAME:.metadata.name,HANDLE:.spec.csi.volumeHandle
   ```

3. Set `postgres_termination_protection = false` (and `protect_shared_files = false` if your root has the guard above), then `terraform apply`.
4. Take the databases and buckets out of the state. `P` is empty when your root is the stack, `module.substrate.` when it calls the stack. Do not apply again after this: it would try to create them anew.

   ```sh
   P=''
   terraform state rm "${P}module.postgres.module.tenancy[0]"   # skip if `terraform state list` shows none
   terraform state rm "${P}module.bucket"                       # skip without buckets
   ```

5. Delete the buckets, with every object: the object storage service is not deleted while it holds one. Empty only the service named `<deployment_name>`. Your Terraform state bucket is in another service of the same account and must stay until step 6 has finished.

   ```sh
   upctl object-storage list                                    # the UUID of the service named <deployment_name>
   upctl object-storage bucket list <service-uuid>
   upctl object-storage bucket delete <service-uuid> --name <bucket>   # each
   ```

6. `terraform destroy`.
7. Delete the disks noted in step 2 (`upctl storage list --private`, then `upctl storage delete <uuid>`), and check in the control panel that no load balancer, disk, File Storage or object storage service of this deployment is left (the state bucket's service is yours to keep or delete, once step 6 has finished).

Outputs: `substrate`, `file_storage_ids`, `buckets`, `blob_endpoint`, `blob_region`, and the sensitive `postgres_uri`, `postgres_role_passwords`, `blob_access_key_id`, `blob_secret_access_key`, `deployer_kubeconfig`.
