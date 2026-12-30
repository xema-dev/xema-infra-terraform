# Every sample tfvars of this directory plans as published. Run once per sample
# (tooling/ci/test-examples.sh):
#   tofu test -test-directory=tests-mock -var-file=terraform.tfvars.example
#
# Two runs, because a mock replaces only the providers of the module under
# test, not those a called module configures: the first checks that the root
# takes the sample, the second that the stack plans its values.

mock_provider "azurerm" {
  mock_resource "azurerm_virtual_network" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet"
    }
  }
  mock_resource "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/subnet"
    }
  }
  mock_resource "azurerm_public_ip" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/publicIPAddresses/ip"
    }
  }
  mock_resource "azurerm_private_dns_zone" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/zone"
    }
  }
  mock_resource "azurerm_network_interface" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/networkInterfaces/nic"
    }
  }
  mock_resource "azurerm_network_security_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/networkSecurityGroups/nsg"
    }
  }
}

run "the_sample_key_is_refused" {
  command = plan

  override_module {
    target = module.substrate
  }

  expect_failures = [var.management_runner]
}

run "the_root_accepts_the_sample" {
  command = plan

  # The called stack is not planned. Not -target: that drops the root's
  # variable validations too.
  override_module {
    target = module.substrate
  }

  # A reader replaces the sample key, which the root refuses; so does this run.
  variables {
    management_runner = {
      ssh_public_keys   = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN+xwe92FJIJ4hd/8zIO4RrSc0OGamk1pXm/PjFhdTX6 ci-only"]
      allowed_ssh_cidrs = ["203.0.113.10/32"]
    }
  }
}

run "the_stack_plans_the_sample" {
  command = plan

  module {
    source = "../../stacks/azure/xema-foundation"
  }

  # A reader replaces the sample key, which the root refuses; so does this run.
  variables {
    management_runner = {
      ssh_public_keys   = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN+xwe92FJIJ4hd/8zIO4RrSc0OGamk1pXm/PjFhdTX6 ci-only"]
      allowed_ssh_cidrs = ["203.0.113.10/32"]
    }
  }
}
