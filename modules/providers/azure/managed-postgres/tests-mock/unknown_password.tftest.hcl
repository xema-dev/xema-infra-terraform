# The count of module.tenancy must not depend on a password's value. Under mocks:
# no Azure account.
# Run as `tofu init -test-directory=tests-mock` (it installs the test root
# below), then `tofu test -test-directory=tests-mock`.

mock_provider "azurerm" {}
mock_provider "postgresql" {}

run "an_unknown_password_alone_plans_and_applies" {
  command = apply

  module {
    source = "./tests-mock/unknown-password"
  }
}
