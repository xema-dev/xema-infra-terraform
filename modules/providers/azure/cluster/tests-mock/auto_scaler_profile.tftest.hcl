# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock
#
# auto_scaler_profile: null by default (Azure's defaults, today's plans unchanged); expander is
# validated against Azure's closed set, durations and the utilization threshold by format.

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
    system = { size = "Standard_D4s_v5", node_count = 3, min_nodes = 3, max_nodes = 10 }
  }
  default_pool_id = "system"
  # Empty would fail the run: the module warns about an open API.
  authorized_ip_ranges = ["203.0.113.0/24"]
  name                 = "k-test"
  region               = "westeurope"
  kubernetes_version   = "1.34"
  vnet_id              = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/vnet"
  node_subnet_id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/vnet/subnets/aks"
}

# A mock leaves the cluster's computed kubelet_identity / kube_config blocks empty and the
# module's outputs index them, so the cluster itself cannot be planned here (the sibling
# role_assignments test targets the grants for the same reason). These runs therefore prove
# the INPUT contract; the dynamic block is a direct one-to-one pass-through in main.tf.

run "unset_is_accepted" {
  command = plan
  plan_options {
    target = [azurerm_role_assignment.cluster_network]
  }

  assert {
    condition     = var.auto_scaler_profile == null
    error_message = "auto_scaler_profile defaults to null: Azure's defaults apply."
  }
}

run "a_partial_profile_is_accepted" {
  command = plan
  plan_options {
    target = [azurerm_role_assignment.cluster_network]
  }

  variables {
    auto_scaler_profile = {
      expander            = "least-waste"
      scale_down_unneeded = "5m"
    }
  }

  assert {
    condition     = var.auto_scaler_profile.expander == "least-waste"
    error_message = "a partial profile (unset fields left to Azure) passes validation."
  }
}

run "unknown_expander_is_refused" {
  command = plan

  variables {
    auto_scaler_profile = { expander = "cheapest" }
  }

  expect_failures = [var.auto_scaler_profile]
}

run "malformed_duration_is_refused" {
  command = plan

  variables {
    auto_scaler_profile = { scale_down_unneeded = "ten minutes" }
  }

  expect_failures = [var.auto_scaler_profile]
}

run "out_of_range_threshold_is_refused" {
  command = plan

  variables {
    auto_scaler_profile = { scale_down_utilization_threshold = "1.5" }
  }

  expect_failures = [var.auto_scaler_profile]
}

run "api_ranges_shorter_than_8_are_refused" {
  command = plan

  variables {
    authorized_ip_ranges = ["0.0.0.0/1", "128.0.0.0/1"]
  }

  expect_failures = [var.authorized_ip_ranges]
}
