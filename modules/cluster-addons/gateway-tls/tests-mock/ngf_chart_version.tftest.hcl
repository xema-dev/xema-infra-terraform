# The NGINX Gateway Fabric chart floor, with the helm provider mocked (no cluster).
mock_provider "helm" {}

variables {
  gateway_implementation = "nginx-gateway-fabric"
  route_namespaces       = ["apps"]
  acme_email             = "ops@example.test"
  tls_solver             = "http01"
  listeners = {
    app = { hostname = "app.example.com", certificate_mode = "managed" }
  }
}

run "default_version_is_accepted" {
  command = plan
}

run "newer_minor_and_major_are_accepted" {
  command = plan
  variables {
    ngf_chart_version = "2.10.0"
  }
}

run "floor_2_3_0_is_accepted" {
  command = plan
  variables {
    ngf_chart_version = "2.3.0"
  }
}

run "version_2_2_x_is_refused" {
  command = plan
  variables {
    ngf_chart_version = "2.2.9"
  }
  expect_failures = [helm_release.nginx_gateway_fabric]
}

run "version_1_x_is_refused" {
  command = plan
  variables {
    ngf_chart_version = "1.6.2"
  }
  expect_failures = [helm_release.nginx_gateway_fabric]
}

run "trailing_junk_is_refused" {
  command = plan
  variables {
    ngf_chart_version = "2.3.0junk"
  }
  expect_failures = [var.ngf_chart_version]
}

run "fourth_component_is_refused" {
  command = plan
  variables {
    ngf_chart_version = "2.3.0.1"
  }
  expect_failures = [var.ngf_chart_version]
}

run "prerelease_of_the_floor_is_refused" {
  command = plan
  variables {
    ngf_chart_version = "2.3.0-rc.1"
  }
  expect_failures = [helm_release.nginx_gateway_fabric]
}

run "prerelease_above_the_floor_is_accepted" {
  command = plan
  variables {
    ngf_chart_version = "2.3.1-rc.1"
  }
}

run "prerelease_of_a_later_minor_is_accepted" {
  command = plan
  variables {
    ngf_chart_version = "2.4.0-rc.1"
  }
}

run "customer_managed_gateway_may_name_an_older_chart" {
  command = plan
  variables {
    gateway_implementation = "customer-managed"
    customer_gateway       = { name = "g", namespace = "n", http_section_name = "http", https_section_names = ["https"] }
    listeners              = {}
    ngf_chart_version      = "2.2.0"
  }
}
