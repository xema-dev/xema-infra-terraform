variable "azure_subscription_id" {
  description = "Azure subscription the deployment lives in. Empty uses the provider's ambient subscription (ARM_SUBSCRIPTION_ID / az login)."
  type        = string
  default     = ""
}

variable "deployment_name" {
  description = "The SAME value the substrate root is given. The substrate accepts 3-20 lowercase characters with single hyphens; the foundation stack alone would take up to 32, so this root checks the narrower rule."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,18}[a-z0-9]$", var.deployment_name)) && !strcontains(var.deployment_name, "--")
    error_message = "deployment_name must be 3-20 lowercase letters, digits and single hyphens, starting with a letter."
  }
}

variable "region" {
  description = "Azure region of the deployment (every resource of the deployment lives in one region)."
  type        = string
}

variable "private_link_services" {
  description = "Backing services reached through private endpoints — one private DNS zone each. Must cover every service the substrate makes private (backing_services_network_access = \"private\"). The container registry is always private, so \"acr\" must be listed whenever the substrate sets enable_container_registry, and \"postgres\" when it sets postgres_network_access = \"private_endpoint\". Closed set: blob, redis, vault, postgres, acr."
  type        = list(string)
  default     = ["blob", "redis", "vault", "acr"]
}

variable "management_runner" {
  description = <<-EOT
    The management runner: one small VM inside the network, from which the
    substrate stack and the deployment engine run, and through which a human
    reaches the private services over SSH. null = no runner (only when every
    backing service is public and the PostgreSQL server is public too).
      - ssh_public_keys   : required, non-empty — password login is disabled
      - allowed_ssh_cidrs : required, non-empty; a range shorter than /8 is refused
      - vm_size           : optional, default Standard_B2als_v2
      - zone              : optional availability zone "1", "2" or "3"; empty lets Azure choose
  EOT
  type = object({
    ssh_public_keys   = list(string)
    allowed_ssh_cidrs = list(string)
    vm_size           = optional(string, "Standard_B2als_v2")
    zone              = optional(string, "")
  })

  validation {
    condition     = var.management_runner == null ? true : !anytrue([for k in var.management_runner.ssh_public_keys : strcontains(k, "AAAAC3NzaC1lZDI1NTE5AAAAIFco1fWdnWNRQ9cK4g2o2kpEdnX7LUooZG82ACQGcwiE")])
    error_message = "management_runner.ssh_public_keys holds the sample key of terraform.tfvars.example, whose private half nobody holds: put your own public key."
  }
}

variable "tags" {
  description = "Extra tags merged onto every resource."
  type        = map(string)
  default     = {}
}
