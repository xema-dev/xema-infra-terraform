terraform {
  required_version = ">= 1.6"
  required_providers {
    upcloud = {
      source  = "UpCloudLtd/upcloud"
      version = ">= 5.51"
    }
    postgresql = {
      source  = "cyrilgdn/postgresql"
      version = ">= 1.27"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5"
    }
  }
}
