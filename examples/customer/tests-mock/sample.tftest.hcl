# Every sample tfvars of this directory plans as published. Run once per sample
# (tooling/ci/test-examples.sh):
#   tofu test -test-directory=tests-mock -var-file=terraform.tfvars.example
#
# Two runs, because a mock replaces only the providers of the module under
# test, not those a called module configures: the first checks that the root
# takes the sample, the second that the stack plans its values.

mock_provider "digitalocean" {
  mock_data "digitalocean_kubernetes_cluster" {
    defaults = {
      id = "consumed-cluster"
    }
  }
  mock_resource "digitalocean_kubernetes_cluster" {
    defaults = {
      kube_config = [{ host = "h", raw_config = "r", token = "t", cluster_ca_certificate = "Yw==", client_certificate = "", client_key = "", expires_at = "" }]
    }
  }
}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "keycloak" {}
mock_provider "postgresql" {}

# What a customer supplies as TF_VAR_*, not in the sample.
variables {
  do_token               = "fake-token"
  keycloak_client_secret = "fake-secret"
}

run "the_root_accepts_the_sample" {
  command = plan

  # Nothing of the called module is planned: only the root's own variables.
  plan_options {
    target = [terraform_data.none]
  }
}

run "the_stack_plans_the_sample" {
  command = plan

  module {
    source = "../../stacks/digitalocean/xema-substrate"
  }
}
