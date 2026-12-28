# bind

`bind-outputs.mjs` writes a stack's Terraform outputs into the deployment root's two input files: the committed, credential-free `secret-inputs.yaml` (endpoints) and an operator-held externals file kept outside every repository (credentials).

Node 20 or later, ESM, no dependencies. It only reads the JSON that `output -json` prints, which is identical from OpenTofu and Terraform. It runs no `init`, `plan` or `apply`.

## When to use it

Use it after `apply`, so nobody types endpoints or credentials by hand.

## Usage

```sh
terraform output -json \
  | node tooling/bind/bind-outputs.mjs \
      --secret-inputs <deployment root>/deployments/<d>/secret-inputs.yaml \
      --externals    "$HOME/.config/acme/externals.json"

# or from a saved document
node tooling/bind/bind-outputs.mjs --from outputs.json --secret-inputs ... --externals ...
```

`--secret-inputs` merges into the committed file: derived keys that are missing, empty (YAML `null` and `~` included) or `UNFILLED:` are filled in, everything else is preserved, and a key you declared with a different value is kept and reported, except a key the stack output owns (`postgres.privateEndpointAddress`, `objectStore.privateEndpointAddress`, `postgres.caCertificate`, and `objectStore.accessKey` under `--deployment-custody`), which is replaced and reported. A nested map or list under a key is kept as it is, and a value may be a block scalar (`caCertificate: |`). A file whose shape the merge cannot read is refused and left untouched. A file the binder wrote whole (its generated banner) is rewritten whole, and the report names each key that drops; a file in which you added a CA the stack has no value for is merged instead, and loses the banner. Under `--deployment-custody` it is merged instead, the outputs owning every derived key, and the banner is dropped (a custody run that writes a new file writes none): from then on every run merges, so the role names you added and `objectStore.accessKey` survive, and a derived value that later changes is kept and reported like any key you declared. A key the file declares and the stack gives no value for is kept and named. An `--externals` symbolic link is written through; a link to nothing is refused.

Run the deployment root's generator afterwards with `--externals` pointing at the externals file.

## Configuration

| Option | Meaning |
| --- | --- |
| `--from <file>` | read outputs from a file instead of stdin |
| `--secret-inputs <file>` | the `secret-inputs.yaml` to merge endpoints into |
| `--externals <file>` | the operator externals file to write credentials into |
| `--identity-client <key>` | the `realm_clients` key of the identity-api client (default `identity-api`) |
| `--deployment <name>` | the deployment being bound: the deployment whose own-deployment outputs bind (default: the stack's `deployment_name`). Naming another deployment than the stack's own refuses `substrate.blob_container_prefix` (see below) |
| `--consumed <output>[,...]` | a null output is an area consumed elsewhere, so its key is omitted instead of refused; `substrate.blob_container_prefix` declared here is omitted for a deployment that is not the stack's own |
| `--deployment-custody openbao` | the deployment keeps its secrets in OpenBao and Terraform authors its role passwords and object-store key (below). Needs both `--secret-inputs` and `--externals` |

The report on stderr lists what was written, omitted and ignored, and which credentials are operator steps.

## Mapping

| Stack output | Goes to | Key |
| --- | --- | --- |
| `substrate.postgres_host`, `postgres_port` | secret-inputs | `postgres.directHost`, `postgres.directPort` |
| `postgres_ca_certificate` | secret-inputs | `postgres.caCertificate` (PEM, public). The output owns this key, so a run after a CA rotation replaces it, except beside a `postgres.directHost` of your own that the stack does not report as its host (it differs, or the stack consumes the database and reports none): then your CA stays and the report says so. An empty, YAML null or `UNFILLED:` value declares no CA and no host. With no CA declared beside your host, the stack's is added only where it reports no host, and the report asks you to check it is that database's. Where your `directHost` is another name of the stack's server, write each new CA by hand, or set `directHost` to the stack's host. Where the output is null (UpCloud) the value you wrote stays. A managed-instance render takes the same value in its substrate document: `postgresCa` = `terraform output -raw postgres_ca_certificate`. Null on UpCloud: the value comes from its API, `GET https://api.upcloud.com/1.3/database/certificate`. |
| `substrate.postgres_private_ip` | secret-inputs | `postgres.privateEndpointAddress`, the address Azure allocated to the Postgres private endpoint. The output owns this key: a different value already in the file is replaced and the report names both. Omitted when null (no private endpoint) |
| `substrate.postgres_app_role` | secret-inputs | `postgres.role` |
| `substrate.keycloak_url` and `realm_name` | secret-inputs | `keycloak.issuer` (`<url>/realms/<realm>`) |
| `substrate.redis_host`, `redis_port` | secret-inputs | `redis.host`, `redis.port` |
| `realm_client_secrets[--identity-client]` | externals | `keycloak-identity-client-secret` |
| `redis_primary_key` | externals | `redis-password` |
| `custody_vault_urls`, `custody_broker_client_ids` | operator step | infra.yaml `hostCustody.credentialBroker.{vaultUrl,clientId}` (the report prints the `jq` block; nothing is written under `credentialCustody`) |
| `substrate.blob_account`, `blob_endpoint` | secret-inputs | `objectStore.azureAccount`, `objectStore.azureBlobEndpoint` (one account may serve several deployments) |
| `substrate.blob_endpoint` with no `blob_account` | operator step | an S3 endpoint (DigitalOcean, UpCloud): declare the deployment's S3 `objectStore` keys yourself |
| `blob_access_key_id`, `blob_secret_access_key` | not written without `--deployment-custody` | operator steps (see `--deployment-custody` below) |
| `substrate.blob_container_prefix` | secret-inputs | `objectStore.blobContainerPrefix`, only when `--deployment` is the stack's own `deployment_name`. For another deployment of a shared substrate it is refused: declare that deployment's own prefix in its `secret-inputs.yaml` and pass `--consumed substrate.blob_container_prefix` |
| `postgres_uri`, `kubeconfig_raw`, `blob_primary_access_key`, `substrate.gateway` | never written | operator steps |
| `substrate.blob_private_ip` | secret-inputs | `objectStore.privateEndpointAddress`, the address Azure allocated to the object-storage private endpoint. The output owns this key: a different value already in the file is replaced and the report names both. Omitted when null (no private endpoint) |
| `postgres_role_passwords` | ignored | role passwords are reconciled from the deployment's sealed secret (see `--deployment-custody` below) |

Every other stack output is ignored with a reason. An output the table does not know is refused by name, and a sensitive output is refused if it would land in the committed file. A root declares its own extra outputs as not-a-binding with an `xema_bind_root_local_outputs` output (a list of output names).

## With `--deployment-custody openbao`

These replace the rows above; without the option nothing changes. The externals file is written 0600 and renamed into place.

| Stack output | Goes to | Key |
| --- | --- | --- |
| `substrate.blob_endpoint` with no `blob_account`, `blob_region` | secret-inputs | `objectStore.endpoint`, `objectStore.region` (a value you declared is kept) |
| `blob_access_key_id` | secret-inputs | `objectStore.accessKey`. The output owns this key: it pairs with the secret key |
| `blob_secret_access_key` | externals | `object-store-secret-key` |
| `postgres_role_passwords[postgres.role]` | externals | `infra-issued-postgres-role` (refused when `postgres.role` is undeclared) |
| `postgres_role_passwords[postgres.provisionerRole]` | externals | `infra-issued-postgres-provisioner` |
| `postgres_role_passwords[temporal.postgresRole]` | externals | `infra-issued-temporal-postgres-role` (declare the role: it is not derived here) |
| `postgres_role_passwords[<postgres.sharedBiomeDatabase>_pool_admin]` | externals | `infra-issued-postgres-pool-admin` |

The role names are read from `--secret-inputs`. A declared role with no password in the output is refused; an undeclared provisioner or Temporal role, and an absent pool admin, are reported as omitted. The S3 and password outputs must be re-exported by the root. The names are the ones xema-deploy reads at `deploy-secrets/external/<name>`.

`objectStore.publicEndpoint` and `useSsl` are not written: declare them in `secret-inputs.yaml`.

## Tests

```sh
node --test 'tooling/bind/*.test.mjs'   # run by the workflow_dispatch lane .github/workflows/tests.yml, not by push CI
```
