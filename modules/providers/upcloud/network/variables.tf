variable "name" {
  description = "Network name; the router and gateway names derive from it."
  type        = string
}

variable "region" {
  description = "UpCloud zone (e.g. \"de-fra1\")."
  type        = string
}

variable "cidr" {
  description = "IPv4 range of the private network."
  type        = string
  default     = "10.0.0.0/24"
}

variable "private_nodes" {
  description = "True creates a NAT gateway and makes it the default route, which Kubernetes nodes without public addresses need. The gateway is billed."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Labels applied to the network, router and gateway."
  type        = map(string)
  default     = {}
}
