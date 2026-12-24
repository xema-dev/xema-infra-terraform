# No endpoint, kubeconfig or certificate outputs: UpCloud serves them only
# through the ephemeral resource upcloud_kubernetes_cluster, and an ephemeral
# value cannot be an output of a module that is validated on its own. The root
# opens that resource with cluster_id (README).

output "cluster_id" {
  description = "Cluster uuid (use as the import id)."
  value       = upcloud_kubernetes_cluster.this.id
}

output "token" {
  description = "Always \"\": UpCloud issues client certificates, not a bearer token."
  value       = ""
  sensitive   = true
}

output "vpc_id" {
  description = "Private network uuid the cluster lives in."
  value       = upcloud_kubernetes_cluster.this.network
}

output "node_counts" {
  description = "Node count of each node group, keyed by pool id."
  value       = { for k, g in upcloud_kubernetes_node_group.this : k => g.node_count }
}
