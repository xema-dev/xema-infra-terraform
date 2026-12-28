variable "manage_provisioner_chart" {
  description = <<-EOT
    Whether this module installs/manages the NFS provisioner Helm release. Set
    false to CONSUME a provisioner that already exists in the cluster (e.g.
    hand-installed) and manage ONLY the StorageClass — avoids adopting a
    drift-prone Helm release into state. When false, none of the chart_* inputs
    apply.
  EOT
  type        = bool
  default     = true
}

variable "chart_repository" {
  description = "Helm repository URL for the NFS provisioner chart. Swap to e.g. \"https://raw.githubusercontent.com/kubernetes-csi/csi-driver-nfs/master/charts\" to adopt a different provisioner."
  type        = string
  default     = "https://openebs-archive.github.io/dynamic-nfs-provisioner"
}

variable "chart_name" {
  description = "Helm chart name for the NFS provisioner (e.g. \"nfs-provisioner\" or \"csi-driver-nfs\")."
  type        = string
  default     = "nfs-provisioner"
}

variable "chart_version" {
  description = "Pinned Helm chart version. Empty string installs the latest available version from the repository."
  type        = string
  default     = ""
}

variable "namespace" {
  description = "Namespace the NFS provisioner Helm release is installed into."
  type        = string
  default     = "openebs"
}

variable "create_namespace" {
  description = "Whether the Helm release should create its target namespace if it does not already exist."
  type        = bool
  default     = true
}

variable "release_name" {
  description = "Helm release name for the NFS provisioner."
  type        = string
  default     = "openebs-nfs-provisioner"
}

variable "chart_values" {
  description = "Inline Helm values for the provisioner chart, merged on top of chart defaults. Each entry is a YAML document string (same shape Helm expects)."
  type        = list(string)
  default     = []
}

variable "chart_set" {
  description = "Scalar Helm --set overrides for the provisioner chart, keyed by value path (e.g. { \"replicaCount\" = \"1\" })."
  type        = map(string)
  default     = {}
}

variable "storage_class_name" {
  description = "Name of the ReadWriteMany StorageClass to create. Must match the name the Helm app bring-up references."
  type        = string
  default     = "nfs-rwx-storage"
}

variable "storage_class_provisioner" {
  description = "The provisioner field on the StorageClass. Must match the provisioner the installed chart registers (e.g. \"openebs.io/nfsrwx\" for dynamic-nfs-provisioner, \"nfs.csi.k8s.io\" for csi-driver-nfs)."
  type        = string
  default     = "openebs.io/nfsrwx"
}

variable "storage_class_parameters" {
  description = "Parameters passed to the StorageClass provisioner (provisioner-specific, e.g. the backing StorageClass / NFS server reference)."
  type        = map(string)
  default     = {}
}

variable "volume_binding_mode" {
  description = "StorageClass volumeBindingMode. One of \"Immediate\" or \"WaitForFirstConsumer\"."
  type        = string
  default     = "Immediate"

  validation {
    condition     = contains(["Immediate", "WaitForFirstConsumer"], var.volume_binding_mode)
    error_message = "volume_binding_mode must be one of Immediate, WaitForFirstConsumer."
  }
}

variable "reclaim_policy" {
  description = "StorageClass reclaimPolicy. One of \"Delete\" or \"Retain\"."
  type        = string
  default     = "Delete"

  validation {
    condition     = contains(["Delete", "Retain"], var.reclaim_policy)
    error_message = "reclaim_policy must be one of Delete, Retain."
  }
}

variable "allow_volume_expansion" {
  description = "Whether PVCs bound to this StorageClass may be expanded."
  type        = bool
  default     = true
}

variable "is_default_class" {
  description = "Mark this StorageClass as the cluster default (sets the storageclass.kubernetes.io/is-default-class annotation)."
  type        = bool
  default     = false
}

variable "storage_class_labels" {
  description = "Labels applied to the StorageClass metadata."
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# Recovery window: scheduled CSI snapshots of the claims, expired by snapscheduler.
# Off unless recovery_window_days is set; the StorageClass is never changed by it.
# ---------------------------------------------------------------------------

variable "recovery_window_days" {
  description = <<-EOT
    Days a snapshot of a shared-storage claim is kept; null (the default) takes no snapshots and installs nothing.
    It is also the erasure delay: a file deleted from the live share is gone from every snapshot at the latest
    after this many days (see the README for the one exception, a whole share deleted). Whole number, 1 to 190.
    Needs the Azure Files provisioner (file.csi.azure.com); any other is refused at plan.
  EOT
  type        = number
  default     = null

  validation {
    condition     = var.recovery_window_days == null ? true : (floor(var.recovery_window_days) == var.recovery_window_days && var.recovery_window_days >= 1 && var.recovery_window_days <= 190)
    error_message = "recovery_window_days must be null (off) or a whole number of days from 1 to 190."
  }
}

variable "snapshot_every_hours" {
  description = "Hours between snapshots, when recovery_window_days is set. One of 1, 2, 3, 4, 6, 8, 12, 24. recovery_window_days * 24 / snapshot_every_hours must not exceed 190 (Azure keeps at most 200 snapshots per share and some room is left for manual ones)."
  type        = number
  default     = 24

  validation {
    condition     = contains([1, 2, 3, 4, 6, 8, 12, 24], var.snapshot_every_hours)
    error_message = "snapshot_every_hours must be one of 1, 2, 3, 4, 6, 8, 12, 24."
  }
}

variable "snapshot_namespaces" {
  description = "Namespaces whose claims are snapshotted: one schedule per namespace. Must not be empty when recovery_window_days is set. Claims in other namespaces are not protected."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for ns in var.snapshot_namespaces : can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", ns))])
    error_message = "Each snapshot_namespaces entry must be a DNS-1123 label (1-63 lowercase alphanumerics or hyphens, starting and ending alphanumeric)."
  }
}

variable "snapshot_claim_labels" {
  description = "Labels a claim must carry to be snapshotted (all of them). Must not be empty when recovery_window_days is set: a claim of another driver that matched would give a failed snapshot every interval."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k, v in var.snapshot_claim_labels : can(regex("^([a-z0-9.-]+/)?[A-Za-z0-9]([A-Za-z0-9_.-]{0,61}[A-Za-z0-9])?$", k)) && can(regex("^([A-Za-z0-9]([A-Za-z0-9_.-]{0,61}[A-Za-z0-9])?)?$", v))])
    error_message = "snapshot_claim_labels keys and values must be valid Kubernetes label keys and values (letters, digits, '-', '_', '.')."
  }
}

variable "namespaces_ready" {
  description = "Opaque value the caller derives from the resources that create the snapshot namespaces (e.g. their names). Only the schedules wait for it. null when the namespaces are owned elsewhere."
  type        = any
  default     = null
}

variable "snapscheduler_chart_repository" {
  description = "Helm repository of the snapscheduler chart (HTTPS or oci://). Null keeps the upstream one (https://backube.github.io/helm-charts/). Set to the in-network registry when the cluster cannot reach the internet; the chart must be an unmodified copy of the upstream one."
  type        = string
  default     = null
}

variable "snapscheduler_chart_version" {
  description = "Pinned snapscheduler chart version. Null keeps the module default (3.5.0, the version the schedules were written and checked against). Any other version also needs snapscheduler_images for both controller and rbac_proxy, each with a digest: the module's pinned digests are for 3.5.0 only, and the plan is refused without them."
  type        = string
  default     = null
}

variable "snapscheduler_images" {
  description = <<-EOT
    Image overrides for snapscheduler, keyed by component (controller, rbac_proxy); each entry is { repository, tag, digest } and the
    digest (sha256:<64 hex>) is required. Empty keeps the module's own digest-pinned images for chart 3.5.0 (quay.io). Rendered as the chart's `image.image` and
    `rbacProxy.image.image`, `<repository>:<tag>@<digest>`. The images must be unmodified copies of the upstream ones.
  EOT
  type = map(object({
    repository = string
    tag        = string
    digest     = string
  }))
  nullable = false
  default  = {}

  validation {
    condition     = alltrue([for k in keys(var.snapscheduler_images) : contains(["controller", "rbac_proxy"], k)])
    error_message = "snapscheduler_images keys must be among: controller, rbac_proxy."
  }

  validation {
    condition     = alltrue([for v in values(var.snapscheduler_images) : can(regex("^sha256:[0-9a-f]{64}$", v.digest))])
    error_message = "snapscheduler_images: every entry needs a digest of the form sha256:<64 lowercase hex characters>; tag-only image overrides are refused."
  }

  validation {
    condition     = alltrue([for v in values(var.snapscheduler_images) : can(regex("^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?(/[a-z0-9._-]+)+$", v.repository))])
    error_message = "snapscheduler_images: repository must be a registry host (optional port) and path such as 10.0.0.1/proj/image, without a scheme, tag or digest."
  }

  validation {
    condition     = alltrue([for v in values(var.snapscheduler_images) : can(regex("^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$", v.tag))])
    error_message = "snapscheduler_images: tag must be a valid image tag (it is rendered as <tag>@<digest>)."
  }
}
