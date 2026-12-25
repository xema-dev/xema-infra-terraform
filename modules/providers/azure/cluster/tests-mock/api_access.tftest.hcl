# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# An empty authorized_ip_ranges on a public cluster is warned about, not refused.
# A check is judged only by an untargeted plan, and a mock cannot complete one for
# the cluster (auto_scaler_profile.tftest.hcl). So every run also carries a
# refused input: the plan stops there, with the checks already judged.

mock_provider "azurerm" {
  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
      principal_id = "00000000-0000-0000-0000-000000000002"
    }
  }
}

variables {
  node_pools = {
    system = { size = "Standard_D4s_v5", node_count = 1 }
  }
  default_pool_id    = "system"
  name               = "k-test"
  region             = "westeurope"
  kubernetes_version = "1.34"
  vnet_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/vnet"
  node_subnet_id     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/vnet/subnets/aks"
  # The refused input that ends each plan.
  auto_scaler_profile = { expander = "not-an-expander" }
}

run "an_open_api_is_warned_about" {
  command = plan

  expect_failures = [check.api_is_restricted, var.auto_scaler_profile]
}

run "listed_ranges_are_not_warned_about" {
  command = plan

  variables {
    authorized_ip_ranges = ["203.0.113.0/24"]
  }

  expect_failures = [var.auto_scaler_profile]
}

run "a_private_cluster_needs_no_ranges" {
  command = plan

  variables {
    private_cluster_enabled = true
  }

  expect_failures = [var.auto_scaler_profile]
}
