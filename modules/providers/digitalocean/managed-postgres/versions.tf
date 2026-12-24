terraform {
  required_version = ">= 1.6"
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = ">= 2.115"
    }
    postgresql = {
      source  = "cyrilgdn/postgresql"
      version = ">= 1.24"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5"
    }
  }
}
