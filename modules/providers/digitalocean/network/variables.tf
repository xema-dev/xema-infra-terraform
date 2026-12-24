variable "name" {
  description = "VPC name."
  type        = string
}

variable "region" {
  description = "DigitalOcean region slug (e.g. \"fra1\")."
  type        = string
}

variable "cidr" {
  description = "IPv4 range of the VPC. Empty lets DigitalOcean choose one."
  type        = string
  default     = ""
}
