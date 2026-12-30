# Example: customer-owned consumer root

What a customer's private repository carries for the substrate.

| File | Purpose |
| --- | --- |
| `main.tf` | `module "substrate"` pinned to a released version, and the outputs `tooling/bind` reads |
| `variables.tf` | the inputs this deployment sets, including the `platform_databases` and `workload_namespaces` rosters |
| `terraform.tfvars.example` | placeholder values |
| `backend.hcl.example` | where the state lives |
| `ci/` | `source_override.tf.ci`, used by this repo's CI only |
| `tests-mock/` | plans the sample with mock providers, in this repo's CI only |

A consumer root must declare `platform_databases` and `workload_namespaces` as its own variables and pass them into the module call.

`api_allowed_addresses` and `postgres_allowed_addresses` have no default: write your own address and your runner's. `[]` leaves the API open to every address, and the plan warns; `null` leaves the database open to every address, and the plan warns.

## Validating this example offline

`main.tf` pins the stack by git ref, which `init` must fetch. To validate or test the checkout instead, copy the CI override first:

```sh
cp ci/source_override.tf.ci source_override.tf
tofu init -backend=false -test-directory=tests-mock
tofu validate
tofu test -test-directory=tests-mock -var-file=terraform.tfvars.example
rm source_override.tf
```

Remove the copy before you go on: while it is there, `plan` and `apply` use the checkout instead of the pinned release. The file is git-ignored, so `git status` does not show it.

## Usage

```sh
cp terraform.tfvars.example terraform.tfvars
cp backend.hcl.example      backend.hcl
export AWS_ACCESS_KEY_ID=...  AWS_SECRET_ACCESS_KEY=...
export TF_VAR_do_token=...    TF_VAR_keycloak_client_secret=...
tofu init -backend-config=backend.hcl
tofu apply -target=module.substrate.module.cluster   # greenfield only
tofu apply
```

`terraform` works the same in place of `tofu`. Then bind the outputs into the deployment root with [`tooling/bind`](../../tooling/bind).

Pin a released version and upgrade by changing the `?ref=`; the [CHANGELOG](../../CHANGELOG.md) lists the inputs each release adds. To avoid a runtime dependency on this repository, vendor the release tarball and use a relative `source` into it; the stacks reference their modules by relative path.
