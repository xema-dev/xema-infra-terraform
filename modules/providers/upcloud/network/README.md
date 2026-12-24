# providers/upcloud/network

A private network and its router on UpCloud, with an optional NAT gateway.

## Usage

```hcl
module "network" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/upcloud/network?ref=vX.Y.Z"

  name   = "acme-prod"
  region = "de-fra1"
}
```

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Network name. |
| `region` | yes | UpCloud zone. |
| `cidr` | no | IPv4 range, default `10.0.0.0/24`. |
| `private_nodes` | no | NAT gateway and default route for nodes without public addresses (default `false`; billed). |
| `tags` | no | Labels. |

Outputs: `network_id`, `router_id`, `cidr`. The `upcloud` provider is configured by the root.
