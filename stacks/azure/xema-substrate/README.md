# stacks/azure/xema-substrate

Composes the full Xema substrate on Azure from the per-cloud primitives and the cloud-agnostic addons: AKS, PostgreSQL Flexible Server, DNS, blob storage, Key Vault with External Secrets, optional Redis and container registry, ReadWriteMany storage, namespaces, the Gateway and TLS edge, and the Keycloak realm.

Every name is derived from one input, `deployment_name`. The stack names no service or application.

## When to use it

Use it to stand up (or, in consume mode, extend) a deployment's substrate on Azure. Consume it from a root such as [`examples/azure`](../../../examples/azure); the root owns the backend and provider credentials. Azure authentication is the provider's own chain (`az login`, `ARM_*`, managed identity, OIDC).

## Usage

Apply in this order:

| Step | What | Run from |
| --- | --- | --- |
| 0 | [`providers/azure/state-bucket`](../../../modules/providers/azure/state-bucket), once | anywhere |
| 1 | [`stacks/azure/xema-foundation`](../xema-foundation) (network, private DNS zones, management runner) | anywhere |
| 2 | this stack | the management runner |

Pass the foundation's `network` output unchanged to this stack's `network` input, and add the runner's public IP to `cluster_authorized_ip_ranges`.

On a fresh cluster, apply in phases, because the `kubernetes`, `helm` and `postgresql` providers connect to resources this stack creates:

```sh
terraform apply -target=module.cluster -target=module.postgres \
                -target=module.dns -target=module.blob -target=module.secrets_backend
terraform apply                       # in-cluster resources and roles
terraform apply                       # again with enable_identity_realm = true, once Keycloak answers at keycloak_url
```

With `manage_role_assignments = false` none of the phase commands below that target a role assignment or rely on the stack granting roles work: use [Externally managed RBAC](#externally-managed-rbac) instead.

The External Secrets identities need no Kubernetes: `-target=module.external_secrets[0].azurerm_role_assignment.store` (the identities come with it) and `...azurerm_federated_identity_credential.store` can join the first phase.

With the default `postgres_network_access = "private"`, apply from inside the VNet (the runner), or use `"public"` with `postgres_public_firewall_rules`. Consume mode and the import path ([`docs/import-runbook.md`](../../../docs/import-runbook.md)) skip the phases.

## Derived names

For `deployment_name = "acme-dev"` (3-20 characters, lowercase, single hyphens):

| Resource | Name |
| --- | --- |
| resource group, cluster | `acme-dev-rg`, `acme-dev-aks` |
| Postgres server, operator vault, Redis | `acme-dev-pg`, `acme-dev-kv`, `acme-dev-redis` |
| storage account | `acmedevblob` (hyphens removed) |
| Keycloak realm, blob container prefix | `acme-dev` |
| databases | `acme_dev_<name>` for each name in `platform_databases` |
| roles | `acme_dev` (app), `acme_dev_provisioner` (CREATEDB; omitted with `postgres_provisioner_role = "disabled"`), `acme_dev_org_provisioner` (LOGIN CREATEDB CREATEROLE; only with `postgres_org_provisioner_role = "enabled"`, its password in `postgres_role_passwords`, for the deploy-secrets group `postgres-org-provisioner` key `password`) |
| namespaces | not derived; `workload_namespaces` is passed by full name |

`environment` (`dev` or `prod`) decides irreversible settings, such as the backup retention window. Four names are unique across all Azure tenants and can be overridden when taken: `operator_vault_name`, `storage_account_name`, `postgres_server_name`, `redis_cache_name` (and `secret_store_boundaries.<b>.vault_name` for boundary vaults).

## Configuration

Main inputs. All are in [`variables.tf`](variables.tf).

| Input | Required | Description |
| --- | --- | --- |
| `deployment_name` | yes | derives every name |
| `environment` | yes | `dev` or `prod` |
| `region`, `apex_domain` | yes | Azure location and DNS zone |
| `network` | when the stack creates anything in the VNet | the foundation's `network` output |
| `platform_databases` | yes | unprefixed logical database names; each becomes `<deployment_name as _>_<name>` |
| `workload_namespaces` | yes | full namespace names (DNS-1123) |
| `rwx_recovery_window_days`, `rwx_snapshot_every_hours`, `rwx_snapshot_namespaces` | no (off) | scheduled snapshots of the shared-storage (RWX) claims, kept for the days given, which is also the erasure delay; refused unless `enable_rwx_storage` and every namespace is in `workload_namespaces`. Read the [`rwx-storage` README](../../../modules/cluster-addons/rwx-storage/README.md) for what it does and does not recover. Output `rwx_snapshot_age_command` is the read-only check to schedule |
| `snapscheduler_chart_repository`, `snapscheduler_chart_version`, `snapscheduler_images` | no | where the snapshot operator (snapscheduler 3.5.0, upstream and unmodified, AGPL-3.0) comes from; same shape as `external_secrets_*`, an image override needs a digest; empty images means the module's digest-pinned 3.5.0 images, and another chart version needs both images (`controller`, `rbac_proxy`) with a digest |
| `enable_cluster`, `enable_managed_postgres`, `enable_dns`, `enable_object_storage`, `enable_secrets_backend`, `enable_rwx_storage`, `enable_workload_namespaces`, `enable_gateway_tls`, `enable_identity_realm` | no (default `true`) | gate each area; a disabled area is consumed, never destroyed |
| `enable_cache`, `enable_container_registry`, `enable_deployer_identity` | no (default `false`) | optional areas |
| `cluster_name`, `cluster_resource_group_name` | consume mode | the existing cluster to read |
| `cluster_auto_scaler_profile` | no | cluster-autoscaler tuning: `{ expander, scale_down_unneeded, scale_down_delay_after_add, scale_down_utilization_threshold, balance_similar_node_groups }`, each optional; null keeps Azure's defaults |
| `kubernetes_version`, `node_pools`, `default_pool_id`, `cluster_authorized_ip_ranges`, `cluster_network_policy_engine` | no | cluster shape |
| `cluster_automatic_upgrade_channel`, `cluster_node_os_upgrade_channel`, `cluster_maintenance_window_auto_upgrade`, `cluster_maintenance_window_node_os` | no | AKS upgrade channels and windows; null is Azure's default |
| `cluster_private` | no | `{ public_fqdn, private_dns_zone }`: a private API. `private_dns_zone = "None"` with `public_fqdn = true` is the fix for a network on custom DNS (nodes use the API's public name) |
| `cluster_dns_forward_zones` | no | zones CoreDNS forwards to Azure DNS (`coredns-custom` ConfigMap), so pods resolve private endpoints on a custom-DNS network; see [`coredns-custom`](../../../modules/cluster-addons/coredns-custom) |
| `postgres_ownership_marker` | when the stack creates a role | `xema-deploy:managed deployment=<installation>`, written as every Postgres role's comment so `xema installation import` recognises the roles. Emitted by the deployment engine's roster (`--terraform-roster`) with `deployment_name` and `platform_databases`. `psql` must be on the PATH of the host running the apply. `psql` also pins `search_path=pg_catalog` for the server admin in every database the postgresql provider signs in to, extension `managed_databases` included ([`postgres-tenancy`](../../../modules/postgres-tenancy)): any session of the admin there, a `postgresql_extension` of your own included, must name its schema |
| `postgres_role_ownership` | no | `"installation"` (default) or `"unowned"`. `"unowned"` is the explicit opt-out for a tenant that belongs to no Xema installation: the marker must then be null (refused if set) and no role is stamped (`psql` still runs, to pin the provider's sessions in each database). Unowned roles are never adopted by any installation: `xema installation import` always refuses them as foreign |
| `postgres_extension_template` | no | `{ name, extensions }` (default null: nothing): the org database pool's extension template `<deployment>_extension_template` and the extensions it carries (each in the server's `azure.extensions`), from xema-deploy's Terraform roster (`postgres_extension_template`, in `terraform-roster.auto.tfvars.json`). Created on a created and a consumed server alike (modules/postgres-tenancy). The name must be the application role's |
| `postgres_scoped_pool_admin` | no | `{ database, password_key_vault_id, password_secret_name }` (default null: nothing): creates `<deployment>_<database>_pool_admin` and fences that database for the org-database-pool scoped plane (modules/postgres-tenancy). `database` is a logical `platform_databases` name; the password is read from the deployment's Key Vault, where its secrets phase wrote it (xema-deploy `vaultObjectName` for `<ns>/postgres-pool-admin-credentials#password`), so the secrets phase runs before this apply |
| `postgres_engine_version`, `postgres_network_access`, `postgres_extensions`, `postgres_parameters`, `postgres_zone`, `postgres_provisioner_role` | no | database server shape; `postgres_zone` must be set before the first apply |
| `existing_postgres_server_id`, `existing_postgres_host`, `existing_postgres_admin_login`, `existing_postgres_admin_password_key_vault_id` | consume mode | the existing server |
| `backing_services_network_access` | no | `private` (default) turns off the public endpoints of cache and storage and adds private endpoints; `public`; or `service_endpoint` (opt-in): the storage account gets no private endpoint, public access on, network rules `Deny` admitting only `service_endpoint_subnet_ids`; the cache keeps its private endpoint |
| `key_vault_network_access` | no | `private` (default): one private endpoint per key vault, public access off; `service_endpoint` (opt-in): no vault private endpoint, public access on, ACL `Deny` / bypass `None` admitting only `service_endpoint_subnet_ids`. Terraform must then run from an admitted subnet |
| `service_endpoint_subnet_ids` | with `service_endpoint` | subnet ids admitted in `service_endpoint` mode (cluster + management subnet). The stack does not manage them: enable the `Microsoft.KeyVault` / `Microsoft.Storage` service endpoints on each subnet first. Postgres, the cache and the registry are unaffected |
| `secret_store_boundaries` | no | map of boundary name to `{ namespaces, vault_name? }`; each gets its own vault, identity and `SecretStore` |
| `key_vault_secrets` | no | sensitive; secrets seeded into the operator vault (pass via `TF_VAR_*`) |
| `gateway_listeners`, `acme_email`, `tls_solver`, `gateway_implementation`, `customer_gateway` | with `enable_gateway_tls` | one HTTPS listener per hostname; see [`gateway-tls`](../../../modules/cluster-addons/gateway-tls) |
| `cluster_issuer_name`, `secret_store_name` | no | in-cluster names (defaults `letsencrypt`, `platform`), returned as outputs of the same name |
| `external_secrets_chart_repository`, `external_secrets_chart_version`, `external_secrets_images` | no | Offline sources for the External Secrets Operator: chart repository (HTTPS or `oci://`), version, and per-image `{ repository, tag, digest }` (digest required). Null/empty keeps the module defaults. |
| `ngf_chart_repository`, `ngf_chart_version`, `ngf_images` | no | The same for NGINX Gateway Fabric (images `controller`, `nginx`). |
| `cert_manager_chart_repository`, `cert_manager_chart_version`, `cert_manager_images` | no | The same for cert-manager (images `controller`, `webhook`, `cainjector`, `acmesolver`, `startupapicheck`). |
| `install_cert_manager` | no (default `false`) | Install cert-manager on its own: CRDs, Gateway API support off, no `ClusterIssuer`, no `Gateway`. For a workload that creates cert-manager `Issuer`/`Certificate` objects itself (the Xema Temporal chart) on a substrate whose gateway TLS installs none (`customer_supplied` listeners only, or `enable_gateway_tls = false`). With gateway TLS and an issuer cert-manager is installed anyway, with Gateway API support on: this input changes nothing there. One instance in every combination; output `cert_manager_installed` |
| `keycloak_url`, `keycloak_client_id`, `keycloak_client_secret` | with `enable_identity_realm` | Keycloak connection |
| `realm_clients`, `realm_roles`, `realm_protocol_mappers` | no | leave empty when your identity service reconciles them on boot |
| `extensions` | no | claims for dedicated resources: `object_buckets`, `managed_databases`, `dns_records` (see [`docs/extensions.md`](../../../docs/extensions.md)) |

A consumer root must also declare `platform_databases` and `workload_namespaces` as its own variables and pass them into the module call; [`examples/customer`](../../../examples/customer) shows the shape.

## Sizing for about 20 concurrent users

A starting point, not a guarantee. "Repo" means [`examples/azure/terraform.tfvars.example`](../../../examples/azure/terraform.tfvars.example) or the input defaults; "estimate" means a number to confirm by measuring.

**Nodes** (`node_pools`)

| Setting | Value | Basis |
| --- | --- | --- |
| VM size | `Standard_D4s_v5` (4 vCPU, 16 GiB) | repo: the `generic` pool default and example |
| Autoscaler | `min_nodes = 3`, `max_nodes = 10` | min 3 is the repo default `node_count`; 10 is the ceiling a production deployment currently runs (3 to 10 nodes) |
| Scale-down | `cluster_auto_scaler_profile = { scale_down_unneeded = "5m" }`, optionally `expander = "least-waste"` | `scale_down_unneeded` shortens how long an idle node waits before removal; unset keeps Azure's default (10m). Whether 5m is right is an estimate: watch for scale-up/scale-down flapping in the cluster autoscaler status (`kubectl -n kube-system get cm cluster-autoscaler-status -o yaml`) and lengthen it if nodes churn |

How many nodes 20 users need depends on the workload's pod requests, which this stack does not know. Measure: sum the CPU and memory requests of the pods under peak load and divide by a node's allocatable capacity (`kubectl describe node`); `max_nodes` is that count plus headroom.

**PostgreSQL** (`azure_sizing.postgres_sku_name`)

| SKU | vCore / memory | Default `max_connections` | Use |
| --- | --- | --- | --- |
| `B_Standard_B2s` (default) | 2 / 4 GiB | 429 | burstable; fine while CPU credits last |
| `GP_Standard_D2ds_v5` | 2 / 8 GiB (General Purpose, Intel) | 859 | no credit model; sustained CPU |

The connection numbers are from Microsoft's table in [Limits in Azure Database for PostgreSQL flexible server](https://learn.microsoft.com/en-us/azure/postgresql/flexible-server/concepts-limits#maximum-connections). 15 of them are reserved, so user connections are 414 and 844. The default is set when the server is created and does not follow a later SKU change: after switching, set `postgres_parameters = { max_connections = "859" }` (a static parameter, so it restarts the server).

The stack keeps B2s. The signal to switch is Azure Monitor's `cpu_credits_remaining` metric on the server staying near 0 under load (also watch `cpu_percent`), because a burstable server is then throttled to its baseline. Changing the SKU restarts the server. No table in this repo maps a SKU to a connection demand: `postgres_sku_name` is a free string passed to Azure.

**Azure OpenAI capacity** (outside this stack: you create the deployment)

Tokens per minute (TPM) per user is an estimate, not a repo figure, because it depends on the prompts. Compute it as: requests per user per minute x (average prompt tokens + average completion tokens). Required TPM is that times the users who are active at once (not all 20), plus headroom. Measure it from the deployment's Azure Monitor metrics (`ProcessedPromptTokens`, `GeneratedCompletionTokens`, and `AzureOpenAIRequests` with a 429 count) during a test with real users, then set the deployment's TPM quota to the observed peak with headroom. Quota and rate-limit behaviour: [Azure OpenAI quotas and limits](https://learn.microsoft.com/en-us/azure/ai-services/openai/quotas-limits).

## Secret boundaries and the operator vault

Each `secret_store_boundaries` entry gets its own Key Vault (RBAC, purge protection, public access off) with a private endpoint (or, with `key_vault_network_access = "service_endpoint"`, the service-endpoint ACL instead), and `cluster-addons/external-secrets` creates the per-namespace identities and `SecretStore`s. A namespace may belong to one boundary only.

The operator vault holds break-glass and infrastructure secrets (`key_vault_secrets`, the created Postgres admin password). It is never projected into the cluster, has no identity or `SecretStore`, and only the principal running Terraform can write to it. Because every vault is private, run Terraform from inside the foundation's network.

## Externally managed RBAC

With `manage_role_assignments = false` the stack creates no role assignment. Its `required_role_assignments` output lists every grant it would make (`scope`, `role_definition_name`, `principal_id`, `principal_type`), for an owner of RBAC to apply. `principal_type` is what the resource sets (`"ServicePrincipal"` for identities the stack creates) and `null` where it sets none (the vault deployer and the registry pull grant). The list is the same whatever the input; a `principal_id` of an identity the stack creates is known once that identity exists. The default `true` keeps today's behaviour. The identity applying the stack needs no RBAC Administrator role in this mode; `assigned_role_names` is for the privileged root's condition only.

Bring-up sequence:

1. Apply only the identities and key vaults the grants point at (these addresses still exist in this mode; drop those of areas you disable):
   ```sh
   terraform apply -var manage_role_assignments=false \
     -target=module.cluster[0].azurerm_user_assigned_identity.cluster \
     -target=module.dns[0].azurerm_user_assigned_identity.dns01 \
     -target=module.secrets_backend[0].azurerm_key_vault.this \
     -target=module.secrets_backend[0].azurerm_user_assigned_identity.reader \
     -target=module.boundary_vault \
     -target=module.external_secrets[0].azurerm_user_assigned_identity.store
   ```
2. The separate privileged root grants every tuple of `terraform output required_role_assignments` (`scope`, `role_definition_name`, `principal_id`, `principal_type`). The registry's AcrPull grant targets the kubelet identity, which exists only after the cluster does: grant it after step 4.
3. Wait for the grants to propagate. Azure RBAC can take minutes; nothing in the stack waits in this mode.
4. Run the full `terraform apply` (with the in-cluster phases as above, minus the role-assignment target).

## Consume mode

With `enable_managed_postgres = false`, the stack ensures the databases and roles inside the existing server over SQL, as `existing_postgres_admin_login`. It reads the admin password from Key Vault (`existing_postgres_admin_password_key_vault_id`, secret `postgres_admin_password_secret_name`, default `postgres-admin-password`), which an instance that created the server wrote to its operator vault. Run it where `existing_postgres_host` resolves (an in-VNet runner linked to the server's private DNS zone); otherwise apply stops with `no such host`.

With `enable_cluster = false` the cluster is read by name, so a single `terraform apply` is enough.

## Outputs

The `substrate` output is a non-secret map with one meaning per key on every cloud, described in [`docs/CONTRACTS.md`](../../../docs/CONTRACTS.md#binding-contract). A key is `null` when its area is disabled or consumed. Credentials are separate sensitive outputs (`postgres_uri`, `postgres_role_passwords`, `blob_primary_access_key`, `redis_primary_key`, `realm_client_secrets`, `kubeconfig_raw`). Other outputs include `gateway_parent_refs`, `secret_stores`, `operator_vault_id`, `cluster_issuer_name` and `secret_store_name`. Reference the operator vault by `operator_vault_id`.

Details: [`docs/CONVENTIONS.md`](../../../docs/CONVENTIONS.md), [`docs/CONTRACTS.md`](../../../docs/CONTRACTS.md).

## Removing data

The extension databases (`managed_databases`), the storage accounts and their containers have `prevent_destroy`, so removing a claim or a container is refused. Buckets and containers: [Removing](../../../modules/providers/azure/object-bucket/README.md#removing). An extension database, after a dump, in this order (prefix the addresses with `module.substrate.` in a root that calls the stack):

1. `terraform state rm 'azurerm_postgresql_flexible_server_database.extension["<extension>/<claim>"]'`
2. Remove the claim from the inputs.
3. Drop the database: `az postgres flexible-server db delete --resource-group <rg> --server-name <server> --database-name <name>`. Before the apply: its owner role cannot be dropped while it owns objects.
4. Plan and apply.
