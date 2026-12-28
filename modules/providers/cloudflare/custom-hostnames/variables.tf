variable "zone_id" {
  description = "Cloudflare zone id of the zone that holds the custom hostnames."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.zone_id))
    error_message = "zone_id must be a 32-character hex Cloudflare zone id."
  }
}

variable "cname_target" {
  description = "The full host name customers point their domains at, in that zone (for example \"apps.example.com\")."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.){2,}[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.cname_target))
    error_message = "cname_target must be a full lowercase host name under the zone, with no scheme, port, path or trailing dot."
  }
}

variable "tunnel_id" {
  description = "Id of the Cloudflare tunnel that reaches the edge serving these hosts."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.tunnel_id))
    error_message = "tunnel_id must be a tunnel UUID."
  }
}
