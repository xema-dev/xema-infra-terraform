# Example: Azure foundation root

A runnable root that calls [`stacks/azure/xema-foundation`](../../stacks/azure/xema-foundation): the resource group, the network and the management runner that [`examples/azure`](../azure) needs. Apply it first.

## Usage

```sh
cp terraform.tfvars.example terraform.tfvars
cp backend.hcl.example      backend.hcl
# edit both, replacing every placeholder
az login && az account set --subscription <id>
terraform init -backend-config=backend.hcl
terraform apply
terraform output network   # paste into examples/azure as `network`
```

`private_link_services` must cover every service the substrate makes private (the default covers `blob`, `redis`, `vault` and `acr`); add `postgres` when the substrate sets `postgres_network_access = "private_endpoint"`.

The runner comes without tools: install Terraform or OpenTofu, the Azure CLI, `kubectl` and `psql` on it before you apply the substrate from it.

`ci/` and `tests-mock/` are for this repository's CI only: a copy does not need them.
