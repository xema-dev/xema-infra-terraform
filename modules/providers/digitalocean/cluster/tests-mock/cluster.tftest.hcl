# Needs mock_provider (OpenTofu 1.8+, Terraform 1.7+): run as
#   tofu test -test-directory=tests-mock

mock_provider "digitalocean" {
  mock_resource "digitalocean_kubernetes_cluster" {
    defaults = {
      kube_config = [{ host = "h", raw_config = "r", token = "t", cluster_ca_certificate = "c", client_certificate = "", client_key = "", expires_at = "" }]
    }
  }
}

variables {
  api_allowed_addresses = ["203.0.113.10/32"]

  name               = "acme"
  region             = "fra1"
  kubernetes_version = "1.34."
  default_pool_id    = "generic"
  node_pools = {
    generic = { size = "s-4vcpu-8gb", node_count = 2 }
    workers = { size = "s-4vcpu-8gb", node_count = 1 }
  }
}

run "unset_inputs_keep_the_plan" {
  command = plan

  variables {
    api_allowed_addresses = []
  }

  expect_failures = [check.api_is_firewalled]

  assert {
    condition = (
      digitalocean_kubernetes_cluster.this.node_pool[0].node_count == 2 &&
      digitalocean_kubernetes_cluster.this.node_pool[0].auto_scale == false &&
      length(digitalocean_kubernetes_cluster.this.control_plane_firewall) == 0
    )
    error_message = "no new input, no change."
  }
}

run "paused_scales_every_pool_to_zero" {
  command = plan

  variables {
    running = false
  }

  assert {
    condition = (
      digitalocean_kubernetes_cluster.this.node_pool[0].auto_scale == true &&
      digitalocean_kubernetes_cluster.this.node_pool[0].min_nodes == 0 &&
      digitalocean_kubernetes_cluster.this.node_pool[0].max_nodes == 0 &&
      digitalocean_kubernetes_node_pool.additional["workers"].max_nodes == 0
    )
    error_message = "a paused cluster keeps its pools at 0 nodes."
  }
}

run "api_addresses_set_the_firewall" {
  command = plan

  variables {
    api_allowed_addresses = ["203.0.113.7/32"]
  }

  assert {
    condition     = digitalocean_kubernetes_cluster.this.control_plane_firewall[0].enabled
    error_message = "listed addresses must set the control plane firewall."
  }
}

run "an_open_range_is_refused" {
  command = plan

  variables {
    api_allowed_addresses = ["0.0.0.0/0"]
  }

  expect_failures = [var.api_allowed_addresses]
}

run "two_halves_are_refused" {
  command = plan

  variables {
    api_allowed_addresses = ["0.0.0.0/1", "128.0.0.0/1"]
  }

  expect_failures = [var.api_allowed_addresses]
}
