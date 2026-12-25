# The count of module.tenancy must not depend on a password's value. Under mocks:
# no Azure account.

mock_provider "azurerm" {}
mock_provider "postgresql" {}

run "an_unknown_password_alone_plans_and_applies" {
  command = apply

  module {
    source = "./tests-mock/unknown-password"
  }
}
