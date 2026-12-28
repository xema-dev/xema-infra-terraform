terraform {
  required_version = ">= 1.6"
  required_providers {
    cloudflare = {
      # v5 resource names (`cloudflare_dns_record` replaced `cloudflare_record`).
      source  = "cloudflare/cloudflare"
      version = ">= 5.0"
    }
  }
}
