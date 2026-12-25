# A root whose pooler password is not known at plan, not even whether it is null,
# and that asks for nothing that uses it. It resolves to null at apply.
terraform {
  required_version = ">= 1.6"
  required_providers {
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
