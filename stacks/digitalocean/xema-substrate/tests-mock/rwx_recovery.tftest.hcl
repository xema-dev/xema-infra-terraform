# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# Scheduled snapshots of the shared storage are not offered on DigitalOcean: the window is refused
# at plan, by name, and unset it changes nothing.

mock_provider "digitalocean" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "keycloak" {}
mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  do_token                   = "fake-token"
  region                     = "nyc3"
  platform_databases         = []
  workload_namespaces        = ["apps"]
  enable_cluster             = false
  enable_managed_postgres    = false
  enable_dns                 = false
  enable_rwx_storage         = false
  enable_workload_namespaces = false
  enable_identity_realm      = false
}

run "unset_plans_as_before" {
  command = plan

  assert {
    condition     = length(module.rwx_storage) == 0
    error_message = "no window, no change."
  }
}

run "window_is_refused_by_name" {
  command = plan

  variables {
    rwx_recovery_window_days = 14
  }

  expect_failures = [terraform_data.input_guards]
}

run "window_is_refused_with_the_storage_area_on_too" {
  command = plan

  variables {
    enable_rwx_storage       = true
    cluster_name             = "doks"
    rwx_recovery_window_days = 14
  }

  expect_failures = [terraform_data.input_guards]
}
