# Run as: tofu test -test-directory=tests-mock

mock_provider "upcloud" {}

variables {
  name                  = "acme-prod"
  region                = "de-fra1"
  kubernetes_version    = "1.34"
  control_plane_plan    = "plan"
  vpc_id                = "00000000-0000-0000-0000-000000000000"
  api_allowed_addresses = ["203.0.113.10/32"]
  node_pools            = { generic = { size = "size", node_count = 2 } }
}

run "running_keeps_the_nodes" {
  command = plan

  assert {
    condition     = output.node_counts["generic"] == 2
    error_message = "running = true must give the declared node count."
  }
}

run "paused_gives_zero_nodes" {
  command = plan

  variables {
    running = false
  }

  assert {
    condition     = output.node_counts["generic"] == 0
    error_message = "running = false must give 0 nodes."
  }
}

run "empty_address_list_is_refused" {
  command = plan

  variables {
    api_allowed_addresses = []
  }

  expect_failures = [var.api_allowed_addresses]
}

run "open_address_list_is_refused" {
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

run "a_slash_8_is_allowed" {
  command = plan

  variables {
    api_allowed_addresses = ["10.0.0.0/8"]
  }
}
