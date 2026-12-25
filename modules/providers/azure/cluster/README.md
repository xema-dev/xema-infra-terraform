# providers/azure/cluster

An AKS cluster with a default node pool and any number of user pools (autoscaling and taints supported), plus the network it runs in: a node subnet and a subnet delegated to PostgreSQL Flexible Server. The OIDC issuer and workload identity are always on. Implements the [`cluster` contract](../../../../docs/CONTRACTS.md#cluster).

## When to use it

Use it to create the Kubernetes cluster of the Azure substrate.

## Usage

```hcl
module "cluster" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/azure/cluster?ref=v0.13.0"

  name               = "acme-dev-aks"
  region             = "westeurope"
  kubernetes_version = "1.31"
  default_pool_id    = "generic"

  node_pools = {
    generic = { size = "Standard_D4s_v5", node_count = 3 }
    workers = {
      size      = "Standard_D8s_v5"
      min_nodes = 1
      max_nodes = 5
      taints    = [{ key = "workload", value = "workers", effect = "NoSchedule" }]
    }
  }
}
```

- Credentials are client certificates; the `token` output is always `""`.
- Pool keys are AKS agent pool names (`^[a-z][a-z0-9]{0,11}$`). The default pool cannot carry taints.
- `kubernetes_version` is a minor alias (`"1.34"`) or a full version and is not ignored after create: changing it upgrades the control plane (extra node pools keep their version). Patches follow `automatic_upgrade_channel`; node images follow `node_os_upgrade_channel`. Both are `null` by default, which is Azure's own behaviour. Rules: [`cluster-upgrades`](../cluster-upgrades).
- `upgrade_settings` of the node pools are left to Azure and ignored in plans.
- A NetworkPolicy engine is always enforced: `network_policy_engine` is `cilium` (default) or `calico`. Changing it on an existing cluster recreates it.
- Each pool takes optional `zones`, `os_disk_size_gb` and `os_disk_type` (`Managed` or `Ephemeral`). Changing them on an existing pool replaces it.
- Private CA trust: `custom_ca_trust_certificates` (PEM, one per entry, at most 10) is added to every Linux node's trust store, not to pods. Changing the set replaces every node, one at a time. A CA in the node OS trust store is trusted for every TLS name the node reaches: container registries, public image hosts, and the control plane through the kubelet. Whoever holds its private key can intercept any of that traffic on every node. Use a CA created only for this purpose and name-constrained to what the nodes must trust: X.509 `nameConstraints` with a permitted DNS subtree, or an IP range, that covers only the private registry or endpoint.
- The `azurerm` provider is configured by the root. To adopt an existing cluster, see [`import-runbook.md`](../../../../docs/import-runbook.md).

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Cluster name. |
| `region` | yes | Azure location (e.g, "westeurope"). |
| `kubernetes_version` | yes | AKS control-plane version: a minor alias (e.g, "1.31") or a full version. |
| `node_pools` | yes | Node pools keyed by a stable pool id. |
| `default_pool_id` | yes | Which key in node_pools is the AKS default (system) pool. |
| `resource_group_name` | no | Existing resource group to create the cluster in. |
| `vnet_id` | yes | Virtual network the cluster's nodes live in (providers/azure/network's vnet_id). |
| `node_subnet_id` | yes | Subnet the node pools are placed in (providers/azure/network's aks_subnet_id). |
| `service_cidr` | no | Kubernetes Service CIDR. |
| `dns_service_ip` | no | Cluster DNS service IP (inside service_cidr). |
| `pod_cidr` | no | Pod CIDR for Azure CNI overlay. |
| `network_policy_engine` | no | The NetworkPolicy engine enforcing every Kubernetes NetworkPolicy on the cluster (Azure CNI overlay): - "ci... |
| `sku_tier` | no | AKS control-plane SKU tier: one of "Free", "Standard", "Premium". |
| `automatic_upgrade_channel` | no | `patch`, `rapid`, `stable`, `node-image`, or null (no automatic upgrade) (Azure's default). |
| `node_os_upgrade_channel` | no | `NodeImage`, `SecurityPatch`, `Unmanaged`, `None`, or null (Azure's NodeImage). |
| `maintenance_window_auto_upgrade` | no | Window for automatic cluster upgrades; null sets none. |
| `maintenance_window_node_os` | no | Window for node OS upgrades; null sets none. |
| `authorized_ip_ranges` | no | CIDRs allowed to reach the Kubernetes API server. Empty on a public cluster leaves it open to every address: the `api_is_restricted` check warns. |
| `outbound_type` | no | AKS egress: "loadBalancer" (default — AKS provisions its own public egress address), "userDefinedRouting... |
| `route_table_id` | no | Id of the route table associated with node_subnet_id. |
| `custom_ca_trust_certificates` | no | PEM CA certificates added to every node's OS trust store. |
| `private_cluster_enabled` | no | Expose the Kubernetes API only on a private address inside the VNet (no public endpoint). |
| `private_cluster_public_fqdn_enabled` | no | For a private cluster: also publish the API's PRIVATE address under a public DNS name, so clients on a VNet... |
| `private_dns_zone_id` | no | For a private cluster: the API's private DNS zone. null keeps the AKS default; "None" uses the API's public name (custom-DNS VNets); or a zone resource id. Changing it on an existing cluster REPLACES the cluster. |
| `entra_rbac` | no | Microsoft Entra ID authentication with Azure RBAC for Kubernetes authorization. |
| `auto_scaler_profile` | no | Cluster-autoscaler profile `{ expander, scale_down_unneeded, scale_down_delay_after_add, scale_down_utilization_threshold, balance_similar_node_groups }`, each optional. null (default) keeps Azure's defaults. `expander`: `least-waste`, `most-pods`, `priority` or `random`; durations like `"10m"`. |
| `enable_log_analytics` | no | Create a Log Analytics workspace and wire the AKS monitoring (oms_agent) add-on to it. |
| `log_analytics_retention_days` | no | Log Analytics retention in days (used only when enable_log_analytics). |
| `tags` | no | Tags applied to every created resource. |

Outputs: `cluster_id`, `endpoint`, `kubeconfig_raw`, `cluster_ca_certificate`, `token`, `client_certificate`, `client_key`, `oidc_issuer_url`, `kubelet_identity_id`, `cluster_identity_principal_id`, `resource_group_name`, `node_resource_group`, `log_analytics_workspace_id`, `assigned_role_names`.
