resource "upcloud_kubernetes_cluster" "this" {
  name                    = var.name
  zone                    = var.region
  network                 = var.vpc_id
  version                 = var.kubernetes_version
  plan                    = var.control_plane_plan
  control_plane_ip_filter = var.api_allowed_addresses
  private_node_groups     = var.private_nodes
  storage_encryption      = "data-at-rest"
  labels                  = var.tags

  lifecycle {
    # Upgrades are deliberate: a changed kubernetes_version is not applied by a
    # plan (the provider would replace the cluster).
    ignore_changes = [version]
  }
}

resource "upcloud_kubernetes_node_group" "this" {
  for_each = var.node_pools

  cluster    = upcloud_kubernetes_cluster.this.id
  name       = each.key
  plan       = each.value.size
  node_count = var.running ? each.value.node_count : 0
  labels     = each.value.labels

  dynamic "taint" {
    for_each = each.value.taints
    content {
      key    = taint.value.key
      value  = taint.value.value
      effect = taint.value.effect
    }
  }
}

check "autoscaling_not_applied" {
  assert {
    condition     = alltrue([for p in values(var.node_pools) : p.min_nodes == null && p.max_nodes == null])
    error_message = "UpCloud has no node autoscaler: min_nodes and max_nodes are not applied, node_count is used."
  }
}
