# Every sample tfvars of this directory plans as published. Run once per sample
# (tooling/ci/test-examples.sh):
#   tofu test -test-directory=tests-mock -var-file=terraform.tfvars.example
#
# Two runs, because a mock replaces only the providers of the module under
# test, not those a called module configures: the first checks that the root
# takes the sample, the second that the stack plans its values.

mock_provider "upcloud" {
  mock_resource "upcloud_managed_object_storage" {
    defaults = {
      endpoint = [{ domain_name = "objects.example", type = "public", iam_url = "https://iam.example", sts_url = "https://sts.example", mode = "public" }]
    }
  }
  mock_resource "upcloud_network" {
    defaults = {
      id = "network-1"
    }
  }
  mock_resource "upcloud_kubernetes_cluster" {
    defaults = {
      id = "cluster-1"
    }
  }
  mock_resource "upcloud_managed_database_postgresql" {
    defaults = {
      id               = "database-1"
      service_host     = "private-db.example"
      service_port     = "11550"
      service_username = "upadmin"
      service_password = "mock"
      service_uri      = "postgres://upadmin:mock@private-db.example:11550/defaultdb"
      components = [
        { component = "pg", route = "dynamic", usage = "primary", host = "pg-dynamic-primary.example", port = 11561 },
        { component = "pg", route = "dynamic", usage = "replica", host = "pg-dynamic-replica.example", port = 11562 },
      ]
    }
  }
}
mock_provider "postgresql" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}

run "the_root_accepts_the_sample" {
  command = plan

  # Nothing of the called module is planned: only the root's own variables. Their
  # validations are not evaluated: -target drops them, and override_module still
  # evaluates the stack's locals, which fail on a mock.
  plan_options {
    target = [terraform_data.none]
  }
}

run "the_stack_plans_the_sample" {
  command = plan

  module {
    source = "../../stacks/upcloud/xema-substrate"
  }

  # The public route of a database is known only once it exists, and the
  # module warns when it cannot see it: planned private here.
  variables {
    postgres_allowed_addresses = []
  }
}
