# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# The recovery window is off unless set; set, it installs snapscheduler and one local chart holding
# the snapshot class and one schedule per namespace. The StorageClass is the same in every case.

mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  manage_provisioner_chart  = false
  storage_class_provisioner = "file.csi.azure.com"
}

run "unset_adds_nothing" {
  command = plan

  assert {
    condition     = length(helm_release.snapscheduler) == 0 && length(helm_release.recovery) == 0 && length(terraform_data.recovery_guards) == 0 && length(terraform_data.snapshot_namespaces_ready) == 0
    error_message = "with recovery_window_days unset nothing new is planned."
  }
  assert {
    condition     = output.recovery_window_days == null && output.snapshot_class_name == null && output.snapshot_age_command == null
    error_message = "with recovery_window_days unset the recovery outputs are null."
  }
  assert {
    condition     = kubernetes_storage_class_v1.this.storage_provisioner == "file.csi.azure.com" && kubernetes_storage_class_v1.this.reclaim_policy == "Delete"
    error_message = "the StorageClass is as before."
  }
}

run "set_installs_operator_class_and_a_schedule_per_namespace" {
  command = plan

  variables {
    recovery_window_days  = 14
    snapshot_namespaces   = ["ns-a", "ns-b"]
    snapshot_claim_labels = { "xema.io/driver" = "azure_files" }
  }

  assert {
    condition     = length(helm_release.snapscheduler) == 1 && helm_release.snapscheduler[0].version == "3.5.0" && helm_release.snapscheduler[0].repository == "https://backube.github.io/helm-charts/"
    error_message = "snapscheduler 3.5.0 comes from the upstream repository by default."
  }
  assert {
    condition     = yamldecode(helm_release.snapscheduler[0].values[0]) == { enableOwnerReferences = true, image = { image = "quay.io/backube/snapscheduler:3.5.0@sha256:35ac95c517800e11639c9056c87f16befe46717424f64e4aeb1eb56aa3dd9071" }, rbacProxy = { image = { image = "quay.io/brancz/kube-rbac-proxy:v0.19.1@sha256:9f21034731c7c3228611b9d40807f3230ce8ed2b286b913bf2d1e760d8d866fc" } } }
    error_message = "by default snapscheduler sets owner references and runs the upstream images of 3.5.0 pinned by digest."
  }
  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).schedule.namespaces == ["ns-a", "ns-b"] && yamldecode(helm_release.recovery[0].values[0]).schedule.claimLabels == { "xema.io/driver" = "azure_files" }
    error_message = "one schedule per namespace, selecting claims by the label."
  }
  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).snapshotClass.name == "xema-rwx-recovery" && output.snapshot_class_name == "xema-rwx-recovery"
    error_message = "the snapshot class is named by the output."
  }
  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).snapshotClass.deletionPolicy == "Delete"
    error_message = "the deletionPolicy value passed to the chart is Delete (this checks the value handed to the chart, which renders it as is): expiring a snapshot must delete it in the account."
  }
  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).schedule.cron == "17 2 * * *"
    error_message = "once a day at a fixed odd minute."
  }
  assert {
    condition     = kubernetes_storage_class_v1.this.storage_provisioner == "file.csi.azure.com" && kubernetes_storage_class_v1.this.reclaim_policy == "Delete"
    error_message = "setting the window never changes the StorageClass."
  }
  assert {
    condition     = strcontains(output.snapshot_age_command, "kubectl get") && !strcontains(output.snapshot_age_command, "delete") && strcontains(output.snapshot_age_command, "missing")
    error_message = "the output is a read-only command that names a missing snapshot."
  }
}

run "fourteen_days_expire_after_335_hours" {
  command = plan

  variables {
    recovery_window_days  = 14
    snapshot_namespaces   = ["ns-a"]
    snapshot_claim_labels = { "xema.io/driver" = "azure_files" }
  }

  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).schedule.expires == "335h"
    error_message = "14 days is 335h, a single unit."
  }
  assert {
    condition     = output.recovery_window_days == 14
    error_message = "the window is an output."
  }
}

run "six_hourly_cron" {
  command = plan

  variables {
    recovery_window_days  = 7
    snapshot_every_hours  = 6
    snapshot_namespaces   = ["ns-a"]
    snapshot_claim_labels = { "xema.io/driver" = "azure_files" }
  }

  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).schedule.cron == "17 */6 * * *" && yamldecode(helm_release.recovery[0].values[0]).schedule.expires == "167h"
    error_message = "every 6 hours, expiring after 167h."
  }
}

run "images_are_set_by_digest" {
  command = plan

  variables {
    recovery_window_days           = 14
    snapshot_namespaces            = ["ns-a"]
    snapshot_claim_labels          = { "xema.io/driver" = "azure_files" }
    snapscheduler_chart_repository = "oci://registry.example/charts"
    snapscheduler_chart_version    = "3.5.1"
    snapscheduler_images = {
      controller = { repository = "registry.example/backube/snapscheduler", tag = "3.5.0", digest = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }
      rbac_proxy = { repository = "registry.example/brancz/kube-rbac-proxy", tag = "v0.19.1", digest = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }
    }
  }

  assert {
    condition     = helm_release.snapscheduler[0].repository == "oci://registry.example/charts" && helm_release.snapscheduler[0].version == "3.5.1"
    error_message = "chart repository and version can be overridden."
  }
  assert {
    condition     = yamldecode(helm_release.snapscheduler[0].values[0]).image.image == "registry.example/backube/snapscheduler:3.5.0@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" && yamldecode(helm_release.snapscheduler[0].values[0]).rbacProxy.image.image == "registry.example/brancz/kube-rbac-proxy:v0.19.1@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    error_message = "both images are rendered whole, tag and digest."
  }
}

run "image_without_digest_is_refused" {
  command = plan

  variables {
    snapscheduler_images = {
      controller = { repository = "registry.example/backube/snapscheduler", tag = "3.5.0", digest = "" }
    }
  }

  expect_failures = [var.snapscheduler_images]
}

run "zero_days_refused" {
  command = plan
  variables {
    recovery_window_days = 0
  }
  expect_failures = [var.recovery_window_days]
}

run "negative_days_refused" {
  command = plan
  variables {
    recovery_window_days = -1
  }
  expect_failures = [var.recovery_window_days]
}

run "fractional_days_refused" {
  command = plan
  variables {
    recovery_window_days = 1.5
  }
  expect_failures = [var.recovery_window_days]
}

run "too_many_days_refused" {
  command = plan
  variables {
    recovery_window_days = 191
  }
  expect_failures = [var.recovery_window_days]
}

run "interval_outside_the_list_refused" {
  command = plan
  variables {
    snapshot_every_hours = 5
  }
  expect_failures = [var.snapshot_every_hours]
}

run "fourteen_days_hourly_is_336_snapshots_refused" {
  command = plan

  variables {
    recovery_window_days  = 14
    snapshot_every_hours  = 1
    snapshot_namespaces   = ["ns-a"]
    snapshot_claim_labels = { "xema.io/driver" = "azure_files" }
  }

  expect_failures = [terraform_data.recovery_guards]
}

run "no_namespaces_refused" {
  command = plan

  variables {
    recovery_window_days  = 14
    snapshot_claim_labels = { "xema.io/driver" = "azure_files" }
  }

  expect_failures = [terraform_data.recovery_guards]
}

run "no_claim_labels_refused" {
  command = plan

  variables {
    recovery_window_days = 14
    snapshot_namespaces  = ["ns-a"]
  }

  expect_failures = [terraform_data.recovery_guards]
}

run "other_provisioner_refused" {
  command = plan

  variables {
    storage_class_provisioner = "openebs.io/nfsrwx"
    recovery_window_days      = 14
    snapshot_namespaces       = ["ns-a"]
    snapshot_claim_labels     = { "xema.io/driver" = "azure_files" }
  }

  expect_failures = [terraform_data.recovery_guards]
}

run "another_chart_version_without_images_refused" {
  command = plan

  variables {
    recovery_window_days        = 14
    snapshot_namespaces         = ["ns-a"]
    snapshot_claim_labels       = { "xema.io/driver" = "azure_files" }
    snapscheduler_chart_version = "3.6.0"
  }

  expect_failures = [terraform_data.recovery_guards]
}

run "a_namespace_listed_twice_gets_one_schedule" {
  command = plan

  variables {
    recovery_window_days  = 14
    snapshot_namespaces   = ["ns-a", "ns-b", "ns-a"]
    snapshot_claim_labels = { "xema.io/driver" = "azure_files" }
  }

  assert {
    condition     = yamldecode(helm_release.recovery[0].values[0]).schedule.namespaces == ["ns-a", "ns-b"]
    error_message = "a repeated namespace renders one schedule."
  }
}

run "openebs_analytics_is_off" {
  command = plan

  variables {
    manage_provisioner_chart = true
  }

  assert {
    condition     = yamldecode(helm_release.this[0].values[0]).analytics.enabled == "false"
    error_message = "the OpenEBS chart must be installed with analytics off."
  }
}

run "another_chart_gets_no_openebs_value" {
  command = plan

  variables {
    manage_provisioner_chart = true
    chart_name               = "csi-driver-nfs"
  }

  assert {
    condition     = try(length(helm_release.this[0].values), 0) == 0
    error_message = "the analytics value belongs to the OpenEBS chart only."
  }
}
