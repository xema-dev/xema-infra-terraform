output "storage_class_name" {
  description = "Name of the created ReadWriteMany StorageClass (use as its import id)."
  value       = kubernetes_storage_class_v1.this.metadata[0].name
}

output "release_name" {
  description = "Helm release name of the NFS provisioner; null when manage_provisioner_chart = false (provisioner consumed, not managed)."
  value       = one(helm_release.this[*].name)
}

output "namespace" {
  description = "Namespace the NFS provisioner release is installed into; null when manage_provisioner_chart = false."
  value       = one(helm_release.this[*].namespace)
}

output "release" {
  description = "Chart, repository, version and namespace of the provisioner release; null when manage_provisioner_chart = false."
  value = one([for r in helm_release.this : {
    chart      = r.chart
    repository = r.repository
    version    = r.version
    namespace  = r.namespace
  }])
}

output "storage_class" {
  description = "Provisioner and reclaim policy of the StorageClass."
  value = {
    provisioner    = kubernetes_storage_class_v1.this.storage_provisioner
    reclaim_policy = kubernetes_storage_class_v1.this.reclaim_policy
  }
}

output "recovery_window_days" {
  description = "Days snapshots are kept, which is also the erasure delay; null when no recovery window is set."
  value       = var.recovery_window_days
}

output "snapshot_class_name" {
  description = "Name of the VolumeSnapshotClass (deletionPolicy Delete) the schedules use; null when no recovery window is set."
  value       = local.recovery_enabled ? local.recovery_snapshot_class : null
}

output "snapshot_age_command" {
  description = "A read-only kubectl and jq command. It prints, per claim, newest_ready_hours (age of the newest ready snapshot) and oldest_hours (age of the oldest snapshot), each \"missing\" when the claim has no snapshot. It exits non-zero when no claim matches or kubectl fails. Null when no recovery window is set. Nobody is alerted unless the deployment schedules it."
  value       = local.recovery_age_command
}

output "storage_class_parameters" {
  description = "Parameters the StorageClass was created with. They are immutable in Kubernetes: a change replaces the class."
  value       = kubernetes_storage_class_v1.this.parameters
}
