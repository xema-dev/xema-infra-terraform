# Needs mock_provider (OpenTofu 1.8+): run in the module as
#   tofu test -test-directory=tests-mock

mock_provider "azurerm" {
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
mock_provider "cloudinit" {}

variables {
  name                = "runner-test"
  region              = "westeurope"
  resource_group_name = "rg"
  subnet_id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v/subnets/s"
  ssh_public_keys     = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIDqH4Z9nKKvCbz+jKurT1IsgAAJZYUsMM4/9GTjqqaI test-key"]
  public_ip_enabled   = false
}

run "default_installs_the_timer" {
  command = plan

  assert {
    condition     = strcontains(local.cloud_init, "OnCalendar=*-*-* 03:00:00") && contains(yamldecode(local.cloud_init).runcmd, "systemctl enable --now xema-maintenance.timer")
    error_message = "the default must install and enable the 03:00 timer"
  }
}

run "on_calendar_is_carried" {
  command = plan

  variables {
    maintenance_window = { on_calendar = "*-*-* 01:15:00" }
  }

  assert {
    condition     = strcontains(local.cloud_init, "OnCalendar=*-*-* 01:15:00") && can(yamldecode(local.cloud_init).write_files)
    error_message = "on_calendar must reach the cloud-init"
  }
}

run "disabled_omits_the_timer" {
  command = plan

  variables {
    maintenance_window = { enabled = false }
  }

  assert {
    condition     = !strcontains(local.cloud_init, "xema-maintenance") && length(yamldecode(local.cloud_init).runcmd) > 0
    error_message = "disabled must install nothing"
  }
}

run "ssh_ranges_shorter_than_8_are_refused" {
  command = plan

  variables {
    allowed_ssh_cidrs = ["0.0.0.0/1", "128.0.0.0/1"]
  }

  expect_failures = [var.allowed_ssh_cidrs]
}

run "a_slash_8_is_the_widest_ssh_range_accepted" {
  command = plan

  variables {
    allowed_ssh_cidrs = ["10.0.0.0/8"]
  }
}

run "a_slash_7_ssh_range_is_refused" {
  command = plan

  variables {
    allowed_ssh_cidrs = ["10.0.0.0/7"]
  }

  expect_failures = [var.allowed_ssh_cidrs]
}
