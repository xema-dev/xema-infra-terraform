output "cname_target" {
  description = "The host name customers point their domains at."
  value       = cloudflare_custom_hostname_fallback_origin.this.origin
}

output "cname_target_content" {
  description = "Where the CNAME target record points."
  value       = cloudflare_dns_record.cname_target.content
}
