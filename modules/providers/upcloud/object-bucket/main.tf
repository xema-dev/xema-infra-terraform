resource "upcloud_managed_object_storage_bucket" "this" {
  name         = var.name
  service_uuid = var.service_uuid
}
