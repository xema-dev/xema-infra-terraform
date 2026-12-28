# Mocked provider: no account and no token.

mock_provider "cloudflare" {}

variables {
  zone_id      = "0123456789abcdef0123456789abcdef"
  cname_target = "apps.tenant.example"
  tunnel_id    = "00000000-1111-2222-3333-444444444444"
}

run "the_target_is_a_proxied_cname_to_the_tunnel_and_the_fallback_origin" {
  command = apply

  assert {
    condition     = cloudflare_dns_record.cname_target.proxied && cloudflare_dns_record.cname_target.type == "CNAME" && cloudflare_dns_record.cname_target.content == "00000000-1111-2222-3333-444444444444.cfargotunnel.com"
    error_message = "the CNAME target must be a proxied CNAME to the tunnel."
  }
  assert {
    condition     = cloudflare_custom_hostname_fallback_origin.this.origin == "apps.tenant.example" && cloudflare_dns_record.cname_target.name == "apps.tenant.example"
    error_message = "the fallback origin must be the CNAME target record."
  }
}

run "a_url_is_not_a_target" {
  command = plan
  variables {
    cname_target = "https://apps.tenant.example"
  }
  expect_failures = [var.cname_target]
}

run "a_tunnel_name_is_not_its_id" {
  command = plan
  variables {
    tunnel_id = "owl-tenant"
  }
  expect_failures = [var.tunnel_id]
}
