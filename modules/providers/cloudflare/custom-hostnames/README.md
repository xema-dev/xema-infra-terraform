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

`terraform test -test-directory=tests-mock` runs against a mocked provider and needs no account.

## Before the first apply

Turn Cloudflare for SaaS on for the zone. Without it the apply creates the DNS record and then fails at the fallback origin. After a first apply that failed this way, turn it on and apply again: the record is already in the state, so nothing is imported.

To adopt a zone set up by hand, import both first, then confirm the plan is empty:

`<dns_record_id>` is the `id` of the CNAME target's record, read from the Cloudflare API:

```sh
curl -sS -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
  "https://api.cloudflare.com/client/v4/zones/<zone_id>/dns_records?type=CNAME&name=<cname_target>"
```

```sh
terraform import 'module.custom_hostnames.cloudflare_dns_record.cname_target' '<zone_id>/<dns_record_id>'
terraform import 'module.custom_hostnames.cloudflare_custom_hostname_fallback_origin.this' '<zone_id>'
```

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `zone_id` | yes | Cloudflare zone id of the zone that holds the custom hostnames. |
| `cname_target` | yes | The full host name customers point their domains at, in that zone. |
| `tunnel_id` | yes | Id of the tunnel that reaches the edge serving these hosts. |

Outputs: `cname_target`, `cname_target_content`.
