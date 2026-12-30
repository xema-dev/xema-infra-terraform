# Example: UpCloud substrate root

A runnable root that calls [`stacks/upcloud/xema-substrate`](../../stacks/upcloud/xema-substrate) with placeholder values. Copy it into your own private root. Read the stack README first: it says what deletes data. `main.tf` pins the stack by release tag.

## Files

| File | Purpose |
| --- | --- |
| `main.tf` | calls `module "substrate"`, declares the partial `s3` backend and the outputs |
| `variables.tf` | the inputs passed through to the stack |
| `terraform.tfvars.example` | placeholder values (the stack always creates everything) |
| `backend.hcl.example` | Object Storage through the S3 backend |
| `ci/`, `tests-mock/` | this repository's CI only: plans each sample against the checkout; a copy does not need them |

## Usage

Requires OpenTofu or Terraform 1.11 or later, and `psql` on the machine that applies.

```sh
cp terraform.tfvars.example terraform.tfvars
cp backend.hcl.example      backend.hcl
# edit both, replacing every placeholder

export UPCLOUD_TOKEN=<api-token>
export AWS_ACCESS_KEY_ID=<state-bucket-key-id>
export AWS_SECRET_ACCESS_KEY=<state-bucket-secret-key>
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

There is no state-bucket module for UpCloud: create the Object Storage service, a versioned bucket and its key once, in the control panel or with `upctl`.

`api_allowed_addresses` and `postgres_allowed_addresses` have no default: write your own address and your runner's. The API cannot be opened to every address; `[]` keeps the database private.

`platform_databases` and `workload_namespaces` have no default; the tfvars example shows one answer.
