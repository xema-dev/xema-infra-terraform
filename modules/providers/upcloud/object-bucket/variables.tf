variable "name" {
  description = "Bucket name."
  type        = string
}

variable "service_uuid" {
  description = "uuid of the Managed Object Storage service that holds the bucket."
  type        = string
}

variable "endpoint" {
  description = "S3 endpoint URL of that service, returned as the `endpoint` output."
  type        = string
  default     = ""
}

# Declared only to refuse what the shared object-bucket contract offers and UpCloud lacks.
# tflint-ignore: terraform_unused_declarations
variable "acl" {
  description = "Only \"private\": the UpCloud bucket resource has no access list."
  type        = string
  default     = "private"

  validation {
    condition     = var.acl == "private"
    error_message = "UpCloud buckets are private; acl other than \"private\" is not supported."
  }
}

# Declared only to refuse what the shared object-bucket contract offers and UpCloud lacks.
# tflint-ignore: terraform_unused_declarations
variable "versioning" {
  description = "Not supported on UpCloud: true is refused."
  type        = bool
  default     = false

  validation {
    condition     = !var.versioning
    error_message = "UpCloud buckets do not support versioning through this module."
  }
}

# Declared only to refuse what the shared object-bucket contract offers and UpCloud lacks.
# tflint-ignore: terraform_unused_declarations
variable "recovery_window_days" {
  description = "Not supported on UpCloud: any value is refused."
  type        = number
  default     = null

  validation {
    condition     = var.recovery_window_days == null
    error_message = "UpCloud buckets do not support a recovery window through this module; keep a copy elsewhere."
  }
}

# Declared only to refuse what the shared object-bucket contract offers and UpCloud lacks.
# tflint-ignore: terraform_unused_declarations
variable "cors_rules" {
  description = "Not supported on UpCloud: a non-empty list is refused."
  type        = list(any)
  default     = []

  validation {
    condition     = length(var.cors_rules) == 0
    error_message = "UpCloud buckets do not support CORS rules through this module."
  }
}
