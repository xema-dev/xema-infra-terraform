# Auto-grow raises the live disk above storage_mb. The plan must keep the live
# size: a smaller one would replace the server. The teardown of this file is
# refused by the server's prevent_destroy, which the runner reports and still
# passes.

mock_provider "azurerm" {}
mock_provider "postgresql" {}
mock_provider "random" {}

variables {
  name           = "acme-pg"
  region         = "westeurope"
  engine_version = "16"
  size           = "GP_Standard_D2ds_v5"
  network_access = "public"
}

run "the_disk_as_auto_grow_left_it" {
  command = apply

  variables {
    storage_mb = 65536
  }
}

run "a_smaller_storage_mb_keeps_the_live_disk" {
  command = plan

  variables {
    storage_mb = 32768
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.this.storage_mb == 65536
    error_message = "storage_mb must be ignored on an existing server."
  }
}
