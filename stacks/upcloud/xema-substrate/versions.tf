terraform {
  # 1.11: cluster credentials are read with an ephemeral resource and never saved.
  required_version = ">= 1.11"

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
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.25"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.12"
    }
  }
}
