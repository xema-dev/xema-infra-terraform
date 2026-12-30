terraform {
  required_version = ">= 1.6"

  # Partial backend config, see backend.hcl.example; use a `key` of its own.
  backend "azurerm" {}
}

module "substrate" {
  # A released tag, so that a copy of this directory works anywhere.
  source = "git::https://github.com/xema-dev/xema-infra-terraform.git//stacks/azure/xema-foundation?ref=v0.54.0"

  azure_subscription_id = var.azure_subscription_id
  deployment_name       = var.deployment_name
  region                = var.region
  private_link_services = var.private_link_services
  management_runner     = var.management_runner
  tags                  = var.tags
}

output "network" {
  description = "Paste into the substrate root's `network`."
  value       = module.substrate.network
}

output "management_runner" {
  description = "How to reach the runner; add its public address to the substrate's cluster_authorized_ip_ranges."
  value       = module.substrate.management_runner
}
