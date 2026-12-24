resource "upcloud_router" "this" {
  name   = "${var.name}-router"
  labels = var.tags
}

resource "upcloud_network" "this" {
  name   = var.name
  zone   = var.region
  router = upcloud_router.this.id
  labels = var.tags

  ip_network {
    address            = var.cidr
    dhcp               = true
    dhcp_default_route = var.private_nodes
    family             = "IPv4"
  }
}

resource "upcloud_gateway" "this" {
  count = var.private_nodes ? 1 : 0

  name     = "${var.name}-nat"
  zone     = var.region
  features = ["nat"]
  labels   = var.tags

  router {
    id = upcloud_router.this.id
  }

  depends_on = [upcloud_network.this]
}
