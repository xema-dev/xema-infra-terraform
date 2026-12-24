output "vpc_id" {
  description = "VPC uuid."
  value       = digitalocean_vpc.this.id
}

output "cidr" {
  description = "IPv4 range of the VPC."
  value       = digitalocean_vpc.this.ip_range
}
