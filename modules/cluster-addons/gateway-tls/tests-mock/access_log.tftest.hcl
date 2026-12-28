# The access log format reaches the cluster-config chart's values (main.tf), with the helm provider mocked.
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

run "chart_values_carry_the_access_log_format" {
  command = plan
  assert {
    condition     = yamldecode(helm_release.cluster_config.values[0]).gateway.accessLogFormat == "$request_method $uri $server_protocol \"-\""
    error_message = "the cluster-config chart's gateway.accessLogFormat must be the method, path without query string, protocol and Referer \"-\" format."
  }
}
