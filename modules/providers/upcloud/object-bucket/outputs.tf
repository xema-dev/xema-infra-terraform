output "bucket" {
  description = "Bucket name."
  value       = upcloud_managed_object_storage_bucket.this.name
}

output "endpoint" {
  description = "S3 endpoint URL."
  value       = var.endpoint
}
