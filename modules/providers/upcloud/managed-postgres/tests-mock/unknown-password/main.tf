# A root whose pool admin password is not known at plan, not even whether it is
# null, and that asks for nothing that uses it. It resolves to null at apply.
terraform {
  required_version = ">= 1.6"
  required_providers {
    postgresql = { source = "cyrilgdn/postgresql" }
    upcloud    = { source = "UpCloudLtd/upcloud" }
  }
}

resource "terraform_data" "password" {
}

module "postgres" {
  source = "../.."

  name                       = "pg-test"
  region                     = "de-fra1"
  engine_version             = "17"
  size                       = "1x1xCPU-2GB-25GB"
  storage_gib                = 50
  scoped_pool_admin_password = terraform_data.password.id == "" ? "never" : null
}
