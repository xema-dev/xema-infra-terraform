# The two zone records Cloudflare for SaaS needs before custom hostnames can be served: the CNAME target customers point
# at, proxied to the tunnel, and that name as the zone's fallback origin.
#
# The custom hostnames themselves are NOT declared here: the application that owns each claim creates and deletes them.
# Cloudflare for SaaS must be enabled on the zone. Use a zone of its own for tenants: the token that manages custom
# hostnames then has no power over the platform's zone.

resource "cloudflare_dns_record" "cname_target" {
  zone_id = var.zone_id
  name    = var.cname_target
  type    = "CNAME"
  content = "${var.tunnel_id}.cfargotunnel.com"
  proxied = true
  ttl     = 1 # "automatic", the only value a proxied record takes
}

resource "cloudflare_custom_hostname_fallback_origin" "this" {
  zone_id = var.zone_id
  origin  = var.cname_target

  # Cloudflare accepts as fallback origin only a proxied record that exists.
  depends_on = [cloudflare_dns_record.cname_target]
}
