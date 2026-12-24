variable "name" {
  description = "Cluster name."
  type        = string
}

variable "region" {
  description = "UpCloud zone (e.g. \"de-fra1\")."
  type        = string
}

variable "kubernetes_version" {
  description = "Control-plane minor version (e.g. \"1.34\")."
  type        = string
}

variable "control_plane_plan" {
  description = "Control-plane plan name (`upctl kubernetes plans`). Use a production plan: the default plan of the provider is for development."
  type        = string
}

variable "node_pools" {
  description = <<-EOT
    Node groups keyed by a stable pool id (e.g. "generic"):
      - size       : UpCloud server plan (`upctl server plans`)
      - node_count : number of nodes while running
      - min_nodes, max_nodes : accepted for the cluster contract; UpCloud has no
        node autoscaler, so they are not applied (the plan warns)
      - labels     : kubernetes node labels
      - taints     : node taints { key, value, effect }
  EOT
  type = map(object({
    size       = string
    node_count = number
    min_nodes  = optional(number)
    max_nodes  = optional(number)
    labels     = optional(map(string), {})
    taints = optional(list(object({
      key    = string
      value  = string
      effect = string
    })), [])
  }))

  validation {
    condition     = length(var.node_pools) >= 1
    error_message = "At least one node pool is required."
  }

  validation {
    condition = alltrue([
      for p in values(var.node_pools) : alltrue([
        for t in p.taints : contains(["NoSchedule", "PreferNoSchedule", "NoExecute"], t.effect)
      ])
    ])
    error_message = "Taint effect must be one of NoSchedule, PreferNoSchedule, NoExecute."
  }
}

variable "vpc_id" {
  description = "Private network uuid the cluster is placed in (providers/upcloud/network)."
  type        = string
}

variable "running" {
  description = "False sets every node group to 0 nodes. The node groups, the control plane and every volume stay."
  type        = bool
  default     = true
}

variable "api_allowed_addresses" {
  description = "Addresses or CIDR ranges allowed to reach the Kubernetes API. Required; a range shorter than /8 is refused."
  type        = set(string)

  validation {
    condition     = length(var.api_allowed_addresses) > 0
    error_message = "api_allowed_addresses must name at least one address: the Kubernetes API is never left open."
  }

  validation {
    condition     = alltrue([for a in var.api_allowed_addresses : !can(regex("/0*[0-7]$", trimspace(a)))])
    error_message = "api_allowed_addresses must not contain a range shorter than /8: a few such ranges together open the Kubernetes API to the whole internet."
  }
}

variable "private_nodes" {
  description = "Nodes without public addresses; needs the NAT gateway of providers/upcloud/network (private_nodes = true)."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Labels applied to the cluster."
  type        = map(string)
  default     = {}
}
