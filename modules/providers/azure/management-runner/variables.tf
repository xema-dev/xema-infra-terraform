variable "name" {
  description = "Name of the VM; prefixes its NIC, public IP and NSG."
  type        = string
}

variable "region" {
  description = "Azure region (must be the VNet's)."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create the runner in."
  type        = string
}

variable "subnet_id" {
  description = "Subnet the runner lives in (providers/azure/network's management_subnet_id)."
  type        = string
}

variable "vm_size" {
  description = "VM size. The default is a burstable 2 vCPU / 4 GiB — enough for Terraform and the deployment engine, and one of the cheapest sizes that is."
  type        = string
  default     = "Standard_B2als_v2"
}

variable "zone" {
  description = "Availability zone for the VM (\"1\", \"2\", \"3\"). Empty (default) lets Azure choose. Pin it when the subscription marks a zone NotAvailableForSubscription for the VM family (see the README)."
  type        = string
  default     = ""

  validation {
    condition     = contains(["", "1", "2", "3"], var.zone)
    error_message = "zone must be one of 1, 2, 3, or empty."
  }
}

variable "admin_username" {
  description = "Login name on the VM."
  type        = string
  default     = "runner"
}

variable "ssh_public_keys" {
  description = "SSH public keys allowed to log in. Required and non-empty: password login is disabled. Rotating access at handoff is replacing this list."
  type        = list(string)
}

variable "allowed_ssh_cidrs" {
  description = "Source CIDRs allowed to reach SSH. With a public IP it must be non-empty; without one it may be empty (no inbound SSH rule at all) or name private ranges (a VPN, a bastion subnet). The whole internet and any range shorter than /8 are always refused. Changing access at handoff is replacing this list."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.allowed_ssh_cidrs : !can(regex("/0*[0-7]$", trimspace(a)))])
    error_message = "allowed_ssh_cidrs must not contain a range shorter than /8: a few such ranges together open SSH to the whole internet."
  }
}

variable "public_ip_enabled" {
  description = "Give the VM a public IP (default true). false keeps it private-only — required on a network whose default route goes to a firewall, where a public IP would answer asymmetrically — and it is then reached from inside the network, or managed through Azure (az vm run-command) with no network path at all."
  type        = bool
  default     = true
}

variable "extra_cloud_init" {
  description = "An extra cloud-config document merged with the module's own at first boot. Lists (bootcmd, write_files, packages, runcmd) are appended to the module's; keys the module sets are kept. Read at first boot only: a change applies to a new VM and never replaces a running one (README, Changing cloud-init)."
  type        = string
  default     = ""
}

variable "maintenance_window" {
  description = "Idle-only nightly maintenance: applies restarts that OS updates leave pending (services, or a reboot for a new kernel), only while no GitHub Actions job runs; it waits and rechecks every 5 minutes until the window ends, then skips. on_calendar is a systemd OnCalendar expression in the VM's timezone. enabled = false installs no timer. Read at first boot only (README, Maintenance window)."
  type = object({
    enabled          = optional(bool, true)
    on_calendar      = optional(string, "*-*-* 03:00:00")
    duration_minutes = optional(number, 180)
  })
  default = {}

  validation {
    condition     = length(trimspace(var.maintenance_window.on_calendar)) > 0
    error_message = "maintenance_window.on_calendar must not be empty."
  }
  validation {
    condition     = var.maintenance_window.duration_minutes >= 30 && var.maintenance_window.duration_minutes <= 720
    error_message = "maintenance_window.duration_minutes must be between 30 and 720."
  }
}

variable "os_disk_size_gb" {
  description = "OS disk size in GiB."
  type        = number
  default     = 64
}

variable "tags" {
  description = "Tags applied to every taggable resource."
  type        = map(string)
  default     = {}
}
