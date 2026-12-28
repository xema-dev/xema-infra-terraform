# providers/upcloud/cluster

A UpCloud Managed Kubernetes cluster and its node groups. Implements the [`cluster` contract](../../../../docs/CONTRACTS.md#cluster).

## Usage

```hcl
module "cluster" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/upcloud/cluster?ref=vX.Y.Z"

  name                  = "acme-prod"
  region                = "de-fra1"
  kubernetes_version    = "1.34"
  control_plane_plan    = "<production plan from `upctl kubernetes plans`>"
  vpc_id                = module.network.network_id
  api_allowed_addresses = ["203.0.113.10/32"]
  node_pools            = { generic = { size = "<server plan>", node_count = 2 } }
}
```

## Differences from other clouds

- There are **no** `endpoint`, `kubeconfig_raw` or `cluster_ca_certificate` outputs: the provider serves the API address and credentials only through an ephemeral resource (OpenTofu or Terraform 1.11 or later), so they are never saved in state or plan. The root opens it and configures its providers from it:

  ```hcl
  ephemeral "upcloud_kubernetes_cluster" "this" {
    id = module.cluster.cluster_id
  }

  provider "kubernetes" {
    host                   = ephemeral.upcloud_kubernetes_cluster.this.host
    client_certificate     = ephemeral.upcloud_kubernetes_cluster.this.client_certificate
    client_key             = ephemeral.upcloud_kubernetes_cluster.this.client_key
    cluster_ca_certificate = ephemeral.upcloud_kubernetes_cluster.this.cluster_ca_certificate
  }
  ```

- `token` is `""`: UpCloud issues client certificates, not a bearer token.
- `running = false` sets the node groups to 0 nodes. The control plane, the disks and the load balancers stay billed.
- There is no node autoscaler: `min_nodes` and `max_nodes` are not applied.
- `api_allowed_addresses` is required and refuses a range shorter than `/8`.
- A changed `kubernetes_version` is not applied by a plan: upgrade in the UpCloud control panel.
- A changed `control_plane_plan`, `private_nodes`, network or zone replaces the cluster; a changed node pool `size`, `labels` or `taints` replaces that node group, deleting it first.
