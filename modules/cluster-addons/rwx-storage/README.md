# cluster-addons/rwx-storage

Installs an NFS provisioner with Helm and creates a ReadWriteMany `StorageClass` against it. It works on any conformant Kubernetes cluster. The defaults use the OpenEBS dynamic NFS provisioner and the class name `nfs-rwx-storage`.

## When to use it

Use it when workloads need ReadWriteMany volumes. Set `manage_provisioner_chart = false` to create only the `StorageClass` when a provisioner is already installed.

## Usage

```hcl
module "rwx_storage" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/cluster-addons/rwx-storage?ref=v0.13.0"
}
```

The OpenEBS dynamic NFS provisioner is archived upstream (last chart December 2023) and runs its NFS server pods privileged. Its chart has analytics on by default; this module turns it off (`analytics.enabled`). Prefer a maintained driver for a new installation, for example `csi-driver-nfs` over an NFS share you have.

To use another provisioner, set `chart_repository`, `chart_name` and `storage_class_provisioner` (for example `csi-driver-nfs` with `nfs.csi.k8s.io`). The `helm` and `kubernetes` providers are configured by the root.

Import ids: the `StorageClass` name, and `<namespace>/<release>` for the Helm release.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `manage_provisioner_chart` | no | Whether this module installs/manages the NFS provisioner Helm release. |
| `chart_repository` | no | Helm repository URL for the NFS provisioner chart. |
| `chart_name` | no | Helm chart name for the NFS provisioner (e.g, "nfs-provisioner" or "csi-driver-nfs"). |
| `chart_version` | no | Pinned Helm chart version. |
| `namespace` | no | Namespace the NFS provisioner Helm release is installed into. |
| `create_namespace` | no | Whether the Helm release should create its target namespace if it does not already exist. |
| `release_name` | no | Helm release name for the NFS provisioner. |
| `chart_values` | no | Inline Helm values for the provisioner chart, merged on top of chart defaults. |
| `chart_set` | no | Scalar Helm --set overrides for the provisioner chart, keyed by value path (e.g, { "replicaCount" = "1"... |
| `storage_class_name` | no | Name of the ReadWriteMany StorageClass to create. |
| `storage_class_provisioner` | no | The provisioner field on the StorageClass. |
| `storage_class_parameters` | no | Parameters passed to the StorageClass provisioner (provisioner-specific, e.g, the backing StorageClass / NF... |
| `volume_binding_mode` | no | StorageClass volumeBindingMode. |
| `reclaim_policy` | no | StorageClass reclaimPolicy. |
| `allow_volume_expansion` | no | Whether PVCs bound to this StorageClass may be expanded. |
| `is_default_class` | no | Mark this StorageClass as the cluster default (sets the storageclass.kubernetes.io/is-default-class annotat... |
| `storage_class_labels` | no | Labels applied to the StorageClass metadata. |
| `recovery_window_days` | no (`null`, off) | Days a snapshot is kept, 1 to 190. Also the erasure delay. Azure Files only. |
| `snapshot_every_hours` | no (`24`) | One of 1, 2, 3, 4, 6, 8, 12, 24. `recovery_window_days * 24 / snapshot_every_hours` must not exceed 190. |
| `snapshot_namespaces` | with the window | Namespaces whose claims are snapshotted, one schedule each. |
| `snapshot_claim_labels` | with the window | Labels a claim must carry (all of them) to be snapshotted. |
| `namespaces_ready` | no | Opaque value from the resources that create the namespaces, so the schedules wait for them. |
| `snapscheduler_chart_repository`, `snapscheduler_chart_version` | no (upstream, `3.5.0`) | Where the snapshot operator chart comes from and which version. Another version also needs `snapscheduler_images` for both images, each with a digest. |
| `snapscheduler_images` | no (`{}`) | Image overrides, keys `controller` and `rbac_proxy`, each `{ repository, tag, digest }`; a digest is required. Empty uses the module's own digest-pinned images for 3.5.0. |

The provisioner chart is caller-chosen, so this module has no image inputs: set the chart's own image keys (repository and digest) through `chart_values` or `chart_set`; `chart_repository` already accepts an `oci://` path.

Outputs: `storage_class_name`, `release_name`, `namespace`, `recovery_window_days`, `snapshot_class_name`, `snapshot_age_command`, `release`, `storage_class`, `storage_class_parameters`.


## Recovery window: snapshots of the shared storage (Azure Files)

Off by default. With `recovery_window_days` unset the plan shows nothing new, and the `StorageClass` is never changed, in either case.

### What it does

When `recovery_window_days` is set, the module takes a snapshot of every claim that carries `snapshot_claim_labels`, in each of `snapshot_namespaces`, every `snapshot_every_hours` hours (once a day by default). A snapshot is deleted when it is `recovery_window_days * 24 - 1` hours old. Shares created later are picked up by the label, with no change here. It installs two Helm releases and nothing else: `snapscheduler` (namespace `snapscheduler`) and a small local chart `rwx-recovery` (the snapshot class `xema-rwx-recovery` with deletion policy `Delete`, and one schedule named `recovery` per namespace). No Azure identity, role, account or volume is added or changed. Lowering the window removes older snapshots on the next loop. Setting it back to `null` removes the schedules, and Kubernetes then deletes their snapshots. Never rename a schedule: that deletes its snapshots too.

It is refused at plan, naming the reason, when the provisioner is not `file.csi.azure.com`, when the window is not a whole number from 1 to 190, when the interval is not in the list, when the window and interval would keep more than 190 snapshots per share (Azure allows 200), and when no namespace or no claim label is given. The DigitalOcean stack refuses the window.

This is not proven by a restore yet: the steps below have not been tried on a real share; remove this line after the first real trial.

### What is recovered

- A file or folder deleted or damaged by mistake, back to its state at the last snapshot, for as many days as the window.
- One session's files, while the other sessions on the same share keep running.
- A whole share deleted by mistake, for as many days as the account's own file soft delete (below), not the window.

### What is NOT recovered

- Losing the storage account, the datacentre or the region. The snapshots live in the same account as the share (Premium, locally redundant).
- A share deleted longer ago than the account's soft delete days. Deleting a share deletes its snapshots too.
- Work since the last snapshot: up to a day with the default interval.
- Claims outside `snapshot_namespaces` or without the label.
- Nobody is alerted when snapshots stop. The module has no alert. See "Checking that snapshots are taken".

### The window is also the erasure delay

A file deleted from the live share is gone from every snapshot at the latest after `recovery_window_days`. The last snapshot that can hold it was taken before the deletion and expires one hour short of that many days. This needs the snapshot operator running: if it is down, nothing expires. It also stalls while the operator runs if creating a snapshot is refused in a namespace (a quota, an admission webhook): the operator gives up that schedule's round before it expires the old snapshots. The sign is `oldest_hours` of the age command (below) growing past the window.

One exception: when a whole share is deleted (only deleting a storage pool or its claim does that), Azure's soft delete keeps the share and its snapshots for the account's own days (7 for a new account). A file erased shortly before is then gone after the window plus those days, for example 14 + 7 = 21. Snapshots taken by hand, and files copied back by an operator, are not covered by the bound.

The account's soft delete is not set by this module, because the storage driver creates the account. Read it, and set it, with:

```sh
az storage account file-service-properties show --account-name <account> --resource-group <node resource group> --query shareDeleteRetentionPolicy
az storage account file-service-properties update --account-name <account> --resource-group <node resource group> --enable-delete-retention true --delete-retention-days <days>
```

The account is the one the claim's volume lives on (`kubectl get pv <volume> -o jsonpath='{.spec.csi.volumeHandle}'`, its first parts name the node resource group and the account).

### Restore: one file or one session, other sessions keep running

The share holds many sessions, each in a sub-path (`orgs/<org>/projects/<project>/sessions/<session>`). Rolling the share back would undo everybody's work, so copy only the path.

1. Take the claim, its namespace and the sub-path from the session's allocation.
2. Start a short-lived pod in that namespace that mounts the claim at its root (no `subPath`), using an image the workers already use.
3. In the pod, list the snapshots: `ls /vol/.snapshots/`. Pick one and check the file under `/vol/.snapshots/<snapshot>/<sub-path>/`. A snapshot taken before the share was first mounted does not list: delete it.
4. Copy it beside the live file under a new name (`cp -a`), compare, then move it into place. Delete the pod.
5. Do not copy back a file that was erased on purpose since the snapshot (a person's erased files): leave it out. A restore must not bring back erased people's files.

### Restore: a damaged share, not deleted

Same pod. Stop the sessions that use the share, then copy the affected trees back from `.snapshots/<snapshot>/`. There is no in-place revert for an NFS share. Leave out anything erased since the snapshot.

### Restore: a deleted share, within the account's soft delete days

Needs read and restore rights on that one account, for the time of the restore.

1. `az storage share-rm list --storage-account <account> --include-deleted`, then `az storage share-rm restore --storage-account <account> --name <share> --deleted-version <version>`. The share and its snapshots return.
2. Recreate the persistent volume (static, the same account and share, reclaim policy `Retain`) and the claim with its original name, namespace and labels.
3. Compare the share's snapshots with the snapshots the cluster tracks (`kubectl get volumesnapshot,volumesnapshotcontent`) and delete any the cluster no longer tracks: one that expired while the share was deleted may have come back with no owner and would outlive the window.
4. Start a session and read a file. After the soft delete days the share cannot be recovered.

### Checking that snapshots are taken

The output `snapshot_age_command` is a read-only `kubectl get ... | jq` command. For each claim it prints one line with `newest_ready_hours` (age of the newest ready snapshot) and `oldest_hours` (age of the oldest snapshot), or the word `missing` for a claim with no snapshot at all. It exits non-zero when no claim matches or `kubectl` fails, so an empty answer is never a success. A healthy claim with the default interval has a newest ready snapshot younger than about 26 hours and an oldest one not older than the window. Run it from a scheduled job with a reader's rights and fail that job when the newest is `missing` or too old, or the oldest is older than the window. Nobody is alerted unless the deployment schedules it; this module has no alerting.

### snapscheduler: where it comes from, its licence, its rights

The snapshot operator is snapscheduler 3.5.0, installed unmodified from upstream (`https://backube.github.io/helm-charts/`, images `quay.io/backube/snapscheduler` and `quay.io/brancz/kube-rbac-proxy`). It is licensed under the GNU Affero General Public License version 3 or later (AGPL-3.0-or-later). Source code and licence text: <https://github.com/backube/snapscheduler/tree/v3.5.0> and <https://github.com/backube/snapscheduler/blob/v3.5.0/LICENSE>. Nothing here changes or copies it; the notice also sits beside the chart in `charts/rwx-recovery/NOTICE.md`. A deployment that cannot reach the internet sets `snapscheduler_chart_repository`, `snapscheduler_chart_version` and `snapscheduler_images` (images by digest) to unmodified copies in its own registry, and keeps the licence and the source link with them. The cluster must otherwise reach `backube.github.io` and `quay.io`. By default both images are pinned by digest: the controller `quay.io/backube/snapscheduler:3.5.0@sha256:35ac95c5...9071` (the tag is a single-architecture amd64 manifest, as the chart's node selector expects; quay's tag API reports it is not a manifest list) and the metrics proxy `quay.io/brancz/kube-rbac-proxy:v0.19.1@sha256:9f210347...d866fc` (the multi-architecture index, the same pin the chart carries). The digests were read from the registry's manifest endpoint and quay's tag API, and apply to chart version 3.5.0 only: another `snapscheduler_chart_version` is refused at plan unless `snapscheduler_images` gives both images with a digest.

Its cluster-wide role (checked on the 3.5.0 chart) reads claims (`get`, `list`, `watch` on `persistentvolumeclaims`) and manages `volumesnapshots` and `snapshotschedules` (with their status and finalizers). Nothing on pods, secrets or file data. Besides it, the chart gives the operator, in its own namespace only, leader election on `configmaps` and `leases` and writing `events`, and two small cluster roles for its metrics proxy (`tokenreviews`, `subjectaccessreviews`, and reading `/metrics`).
