# providers/digitalocean/network

A DigitalOcean VPC for a cluster and its database. Without one, DigitalOcean places them in the region's default VPC.

```hcl
module "network" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/digitalocean/network?ref=vX.Y.Z"

  name   = "acme-prod"
  region = "fra1"
}
```

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | VPC name. |
| `region` | yes | DigitalOcean region. |
| `cidr` | no | IPv4 range; empty (default) lets DigitalOcean choose. |

Outputs: `vpc_id`, `cidr`. The `digitalocean` provider is configured by the root.
