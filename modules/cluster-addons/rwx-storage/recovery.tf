# Scheduled snapshots of the shared-storage claims (Azure Files CSI), expired by snapscheduler.
# Everything here exists only when recovery_window_days is set; the StorageClass is not touched.
# snapscheduler is upstream's, unmodified (AGPL-3.0-or-later, see charts/rwx-recovery/NOTICE.md).

locals {
  recovery_enabled = var.recovery_window_days != null

  recovery_provisioner       = "file.csi.azure.com"
  recovery_snapshot_class    = "xema-rwx-recovery"
  recovery_schedule_name     = "recovery"
  recovery_namespace         = "snapscheduler"
  recovery_snapshot_limit    = 190
  recovery_chart_version     = coalesce(var.snapscheduler_chart_version, "3.5.0")
  recovery_chart_repository  = coalesce(var.snapscheduler_chart_repository, "https://backube.github.io/helm-charts/")
  recovery_snapshots_to_keep = local.recovery_enabled ? var.recovery_window_days * 24 / var.snapshot_every_hours : 0

  # One hour less than the whole days: the operator loops at most every 5 minutes and the storage
  # service takes a moment to delete, so the last snapshot is gone inside the stated window.
  # snapscheduler accepts a single unit only ("335h", never "13d23h").
  recovery_expires = local.recovery_enabled ? "${var.recovery_window_days * 24 - 1}h" : null

  # A fixed odd minute so schedules do not all fire on the hour. Whole days use one fixed hour.
  recovery_cron = var.snapshot_every_hours == 24 ? "17 2 * * *" : (var.snapshot_every_hours == 1 ? "17 * * * *" : "17 */${var.snapshot_every_hours} * * *")

  # Pinned for the default chart version only, read from the registries (see the README). Another
  # version needs its own images, refused at plan below, so a digest is never used with a different version.
  recovery_default_images = local.recovery_chart_version == "3.5.0" ? {
    controller = { repository = "quay.io/backube/snapscheduler", tag = "3.5.0", digest = "sha256:35ac95c517800e11639c9056c87f16befe46717424f64e4aeb1eb56aa3dd9071" }
    rbac_proxy = { repository = "quay.io/brancz/kube-rbac-proxy", tag = "v0.19.1", digest = "sha256:9f21034731c7c3228611b9d40807f3230ce8ed2b286b913bf2d1e760d8d866fc" }
  } : {}
  recovery_images = merge(local.recovery_default_images, var.snapscheduler_images)

  # The chart has no digest key: `image` is the whole reference and wins over repository and tag.
  recovery_image_ref = { for k, v in local.recovery_images : k => "${v.repository}:${v.tag}@${v.digest}" }
  snapscheduler_values = yamlencode(merge(
    { enableOwnerReferences = true },
    contains(keys(local.recovery_image_ref), "controller") ? { image = { image = local.recovery_image_ref["controller"] } } : {},
    contains(keys(local.recovery_image_ref), "rbac_proxy") ? { rbacProxy = { image = { image = local.recovery_image_ref["rbac_proxy"] } } } : {},
  ))
}

# The rules that span inputs, refused at plan.
resource "terraform_data" "recovery_guards" {
  count = local.recovery_enabled ? 1 : 0

  lifecycle {
    precondition {
      condition     = var.storage_class_provisioner == local.recovery_provisioner
      error_message = "recovery_window_days needs the Azure Files provisioner ${local.recovery_provisioner}, but storage_class_provisioner is ${var.storage_class_provisioner}. Snapshots are supported for Azure Files only: no other provisioner (including the DigitalOcean default openebs.io/nfsrwx) is snapshotted, and a share without a snapshot must not look protected. Leave recovery_window_days null."
    }
    precondition {
      condition     = local.recovery_snapshots_to_keep <= local.recovery_snapshot_limit
      error_message = "recovery_window_days ${coalesce(var.recovery_window_days, 0)} with a snapshot every ${var.snapshot_every_hours} hours keeps ${local.recovery_snapshots_to_keep} snapshots per share; Azure allows 200 and ${local.recovery_snapshot_limit} are used here, leaving room for manual ones. Raise snapshot_every_hours or lower recovery_window_days."
    }
    precondition {
      condition     = contains(keys(local.recovery_images), "controller") && contains(keys(local.recovery_images), "rbac_proxy")
      error_message = "snapscheduler_chart_version ${local.recovery_chart_version} has no pinned image digests (only 3.5.0 does): set snapscheduler_images for both controller and rbac_proxy, each with a digest, or leave the version unset."
    }
    precondition {
      condition     = length(var.snapshot_namespaces) > 0
      error_message = "recovery_window_days is set but snapshot_namespaces is empty: no claim would be snapshotted. List the namespaces that hold the shared-storage claims."
    }
    precondition {
      condition     = length(var.snapshot_claim_labels) > 0
      error_message = "recovery_window_days is set but snapshot_claim_labels is empty: a schedule with no label selects every claim, including those of other drivers. Name the labels the shared-storage claims carry."
    }
  }
}

# Carries var.namespaces_ready into the schedules. A module-level depends_on would make more wait.
resource "terraform_data" "snapshot_namespaces_ready" {
  count = local.recovery_enabled ? 1 : 0

  input = var.namespaces_ready
}

resource "helm_release" "snapscheduler" {
  count = local.recovery_enabled ? 1 : 0

  name             = "snapscheduler"
  repository       = local.recovery_chart_repository
  chart            = "snapscheduler"
  version          = local.recovery_chart_version
  namespace        = local.recovery_namespace
  create_namespace = true

  values = [local.snapscheduler_values]

  depends_on = [terraform_data.recovery_guards]
}

# The VolumeSnapshotClass and the SnapshotSchedules are custom resources whose CRDs do not exist until
# snapscheduler is installed, so they ship as a tiny LOCAL chart rather than kubernetes_manifest, which
# needs the CRD at plan time. The snapshot namespaces must already exist.
resource "helm_release" "recovery" {
  count = local.recovery_enabled ? 1 : 0

  name      = "rwx-recovery"
  chart     = "${path.module}/charts/rwx-recovery"
  namespace = local.recovery_namespace

  values = [yamlencode({
    snapshotClass = {
      name           = local.recovery_snapshot_class
      driver         = local.recovery_provisioner
      deletionPolicy = "Delete"
    }
    schedule = {
      name        = local.recovery_schedule_name
      cron        = local.recovery_cron
      expires     = local.recovery_expires
      namespaces  = distinct(var.snapshot_namespaces)
      claimLabels = var.snapshot_claim_labels
    }
  })]

  depends_on = [helm_release.snapscheduler, terraform_data.snapshot_namespaces_ready]
}

locals {
  # Read-only. Per claim: the age in hours of the newest READY snapshot and of the oldest snapshot,
  # or "missing" when the claim has none. Fails (non-zero) when no claim matches or kubectl fails,
  # so an empty answer is never a success.
  recovery_age_jq = <<-EOT
    input
    | .items as $i
    | [$i[] | select(.kind == "VolumeSnapshot")] as $snaps
    | [$i[] | select(.kind == "PersistentVolumeClaim")
        | select(.metadata.namespace as $n | $namespaces | index($n))
        | select((.metadata.labels // {}) as $l | $labels | to_entries | all($l[.key] == .value))] as $claims
    | if ($claims | length) == 0 then error("no claim matches the labels in these namespaces") else . end
    | $claims[]
    | . as $c
    | [$snaps[] | select(.metadata.namespace == $c.metadata.namespace and .spec.source.persistentVolumeClaimName == $c.metadata.name)] as $mine
    | ([$mine[] | select(.status.readyToUse == true) | .metadata.creationTimestamp | fromdateiso8601] | max) as $newest
    | ([$mine[] | .metadata.creationTimestamp | fromdateiso8601] | min) as $oldest
    | {
        namespace: $c.metadata.namespace,
        claim: $c.metadata.name,
        newest_ready_hours: (if $newest == null then "missing" else ((now - $newest) / 3600 | floor) end),
        oldest_hours: (if $oldest == null then "missing" else ((now - $oldest) / 3600 | floor) end)
      }
  EOT

  recovery_age_command = local.recovery_enabled ? join(" ", [
    "kubectl get persistentvolumeclaims,volumesnapshots.snapshot.storage.k8s.io --all-namespaces -o json",
    "| jq -c -n",
    "--argjson namespaces '${jsonencode(var.snapshot_namespaces)}'",
    "--argjson labels '${jsonencode(var.snapshot_claim_labels)}'",
    "'${replace(local.recovery_age_jq, "\n", " ")}'",
  ]) : null
}
