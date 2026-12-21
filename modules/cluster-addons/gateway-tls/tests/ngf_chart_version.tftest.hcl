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
  expect_failures = [var.ngf_chart_version]
}

run "version_1_x_is_refused" {
  command = plan
  variables {
    ngf_chart_version = "1.6.2"
  }
  expect_failures = [var.ngf_chart_version]
}
