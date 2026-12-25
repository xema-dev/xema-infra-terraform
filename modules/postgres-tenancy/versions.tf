terraform {
  required_version = ">= 1.6"
  required_providers {
    postgresql = {
      source = "cyrilgdn/postgresql"
      # The floor is 1.27 for TLS: 1.24 to 1.26 check the host name under
      # `verify-ca` when the host is a DNS name, unlike psql, so the provider
      # and the psql steps would disagree on the same `sslmode`.
      #
      # Do not lower it below 1.24 either (MEASURED, PostgreSQL 16 as a
      # non-superuser): 1.22, even with the membership main.tf grants, cannot
      # DROP a role it created (`could not reassign owned by role … permission
      # denied to reassign objects`); 1.23 failed the same CREATE DATABASE as
      # 1.22 without that membership and was not re-measured with it. 1.24 and
      # 1.27 apply, plan empty and destroy clean.
      version = ">= 1.27"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5"
    }
  }
}
