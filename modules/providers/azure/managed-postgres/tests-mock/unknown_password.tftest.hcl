# The count of module.tenancy must not depend on a password's value. Under mocks:
# no Azure account.
# Run as `tofu init -test-directory=tests-mock` (it installs the test root
# below), then `tofu test -test-directory=tests-mock`.

mock_provider "azurerm" {}
mock_provider "postgresql" {}

run "unknown_passwords_alone_plan_and_apply" {
  command = apply

  module {
    source = "./tests-mock/unknown-password"
  }
}
