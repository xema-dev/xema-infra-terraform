# A root whose pooler and pool admin passwords are not known at plan, not even
# whether they are null, and that asks for nothing that uses them. They resolve
# to null at apply. One server per password, so each is proven alone.
terraform {
  required_version = ">= 1.6"
  required_providers {
    azurerm    = { source = "hashicorp/azurerm" }
    postgresql = { source = "cyrilgdn/postgresql" }
  }
}

resource "terraform_data" "password" {
}

module "postgres" {
  source = "../.."

  name                 = "pg-test"
  region               = "westeurope"
  engine_version       = "16"
  size                 = "B_Standard_B2s"
  network_access       = "public"
  pooler_auth_password = terraform_data.password.id == "" ? "never" : null
}

module "postgres_pool_admin" {
  source = "../.."

  name                       = "pg-test"
  region                     = "westeurope"
  engine_version             = "16"
  size                       = "B_Standard_B2s"
  network_access             = "public"
  scoped_pool_admin_password = terraform_data.password.id == "" ? "never" : null
}
