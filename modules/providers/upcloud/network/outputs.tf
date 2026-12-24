output "network_id" {
  description = "Private network uuid. Available only once the NAT gateway exists (when private_nodes = true)."
  value       = upcloud_network.this.id
  depends_on  = [upcloud_gateway.this]
}

output "router_id" {
  description = "Router uuid."
  value       = upcloud_router.this.id
}

output "cidr" {
  description = "IPv4 range of the private network."
  value       = var.cidr
}
