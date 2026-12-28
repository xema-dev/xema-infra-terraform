# providers/cloudflare/custom-hostnames

The zone records Cloudflare for SaaS needs to serve customers' own domains: the CNAME target they point at, proxied to a tunnel, and that name as the zone's fallback origin. It declares no custom hostname: the application that owns each claim creates and deletes those.

## When to use it

Use it for a zone with Cloudflare for SaaS enabled, whose custom hostnames reach an edge through a Cloudflare tunnel. Give tenants a zone of their own, so the token that manages custom hostnames has no power over the platform's zone.

## Usage

```hcl
module "custom_hostnames" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/cloudflare/custom-hostnames?ref=<commit>"

  zone_id      = "0123456789abcdef0123456789abcdef"
  cname_target = "apps.example.com"
  tunnel_id    = "00000000-1111-2222-3333-444444444444"
}

provider "cloudflare" {} # CLOUDFLARE_API_TOKEN: DNS:Edit and SSL and Certificates:Edit on the zone
```

`terraform test` runs against a mocked provider and needs no account.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `zone_id` | yes | Cloudflare zone id of the zone that holds the custom hostnames. |
| `cname_target` | yes | The full host name customers point their domains at, in that zone. |
| `tunnel_id` | yes | Id of the tunnel that reaches the edge serving these hosts. |

Outputs: `cname_target`, `cname_target_content`.
