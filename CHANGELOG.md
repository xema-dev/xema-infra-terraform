# Changelog

Consumers pin this module set by `?ref=vX.Y.Z`. Every entry below names what a
consumer root on the PREVIOUS tag must change to adopt the release — not what
was committed, but what a `main.tf` + tfvars have to say differently. The release commit sets
the `?ref=` of the roots under `examples/` to the new tag.

## v0.56.0 — a plan can no longer delete a data store because a list or a variable says so

**This changes behaviour: a plan that worked before can now be refused.** Data stores now have `prevent_destroy`, so removing one from a list or a variable, counting its module out, or `terraform destroy` fails the plan instead of deleting it.

**When you do want to delete one.** Copy what you need, then, in this order:

1. Find the address: `terraform state list`.
2. Take it out of the state: `terraform state rm '<address>'`.
3. Remove it from the inputs. Remove a module call only after the whole module is out of the state (`terraform state rm '<module>'`): the call carries the guard, so removing it while anything of the module is still in the state plans the deletion of the rest.
4. Delete it at the cloud provider. For a database do this before the apply: its owner cannot be dropped while it owns objects.
5. Plan and apply.

A Terraform state bucket holds the state of other roots: first destroy or move every root whose state is in it ([Azure](modules/providers/azure/state-bucket/README.md#removing), [DigitalOcean](modules/providers/digitalocean/state-bucket/README.md#removing)).

The exact commands are in each module's or stack's README, and in [Removing a database](modules/postgres-tenancy/README.md#removing-a-database). For a whole installation on UpCloud: `stacks/upcloud/xema-substrate/README.md` § Teardown.

**Adopt.** Pin the tag. With unchanged inputs nothing changes on the cloud side. A root's own `terraform test` that applies and then removes one of these stores is now refused too.

**What is guarded.**

- Databases created over SQL: Azure, UpCloud, DigitalOcean with `tenancy`, the Azure stack's consume mode, and a root that calls `modules/postgres-tenancy` directly.
- Databases DigitalOcean creates through its API without `tenancy`.
- The extension databases of the Azure and DigitalOcean stacks.
- The Azure storage account and its containers, and the UpCloud bucket.
- The Azure and DigitalOcean Terraform state buckets.

**Azure storage changes that replaced the account are now refused:** a `replication` change that Azure cannot convert in place (from `azurerm` 5.4.0 `LRS`↔`ZRS` and `GRS`↔`GZRS` convert), `immutable_audit` added to or removed from an existing account, and `immutable_audit.locked` set back to `false`. A changed `name`, `region` or resource group is refused the same way.

**Switching an existing DigitalOcean cluster to SQL tenancy** is now refused while its databases are in the state. The README gives the order.

DigitalOcean buckets and UpCloud's object storage service already refused while they hold data. Azure database servers and DigitalOcean database clusters have been guarded since v0.54.0. An UpCloud database has UpCloud's own termination protection instead, on by default, which a variable turns off (`postgres_termination_protection` in the stack, `termination_protection` in the module).

**Not covered:** UpCloud File Storage can still be deleted by a variable and keeps its caller guard (`stacks/upcloud/xema-substrate`, § One node). Nor does this guard Kubernetes clusters and their volumes, container registries, caches or key vaults; the list is not complete. The guard lives in the module's configuration: a module call deleted from the root, or an older pin, plans the deletion again.

## v0.55.0 — the examples plan as published and say who may connect

Nothing to adopt in a root that pins a stack. A root copied from `examples/azure`, `examples/digitalocean` or `examples/customer` now declares who may connect: copy the new variables (`cluster_authorized_ip_ranges`, or `api_allowed_addresses` and `postgres_allowed_addresses`) and write their values. The DigitalOcean stack's plan warns while the database has no firewall (`postgres_allowed_addresses = null`). For the same reason a `terraform test` of a DigitalOcean root that creates its database and sets no `postgres_allowed_addresses` now fails: set the input in the test.

**Customer example.** It pins `v0.55.0`, up from `v0.6.0`. A root copied from it earlier that moves its pin that far: `init -upgrade` raises the `digitalocean` provider to 2.115 or later, the shared-storage Helm release is updated, and a list in `postgres_allowed_addresses` creates a database firewall that shuts out every source not listed.

**Examples.** They pin their stack by release tag, and there are new ones for UpCloud and the Azure foundation. The DigitalOcean and UpCloud stacks and `cluster-addons/rwx-storage` require the `helm` provider 3.0 or later (their configuration already used its syntax): run `init -upgrade` if a lock file holds 2.x. The DigitalOcean stack's `kubernetes_version` default is now `1.36.`; an existing cluster is not changed.

**Azure example root.** Its `kubernetes_version` default went from `1.31` to `1.36`, and the cluster does not ignore a change. In a copied root that never set it: set `kubernetes_version` to the version your cluster runs (for example `"1.31"`) before you take the new `variables.tf`; otherwise the plan upgrades the control plane.

**DigitalOcean database sources.** An IPv6 address in `postgres_allowed_addresses` is now refused at plan; DigitalOcean's documentation says IPv6 rules currently cannot be added.

**Next major version.** `api_allowed_addresses` and `postgres_allowed_addresses` (DigitalOcean) and `cluster_authorized_ip_ranges` (Azure) become required in the stacks, and so does the Azure stack's `kubernetes_version`: an Azure private-cluster or consume root then writes `cluster_authorized_ip_ranges = []`, and a DigitalOcean consume root `api_allowed_addresses = []` and `postgres_allowed_addresses = null`.

The managed-postgres READMEs, § Removing, now keep a server apart from deleting it, with the state commands for handing one over to consume mode.

## v0.54.0 — the database server is never destroyed or replaced by a plan

Adopt: pin the tag; nothing changes on the server. A root that itself destroys a database server (`enable_managed_postgres` turned off, `terraform destroy`) now takes it out of the state first: the module README, § Removing.

**Azure.** `storage_mb` (`azure_sizing.postgres_storage_mb` in the stack) is now the size at creation. Auto-grow had raised a disk above the value in tfvars, and the next plan replaced the server. The variable no longer resizes; to make a disk larger by hand, and on every server with auto-grow off: `az postgres flexible-server update --resource-group <resource-group> --name <name> --storage-size <GiB>`.

**Azure and DigitalOcean.** The server or cluster has `prevent_destroy`: a plan that would destroy or replace it is refused. DigitalOcean's `storage_size_mib` still resizes in place. The UpCloud database is unchanged: `postgres_termination_protection` (on by default) already refuses its deletion.

## v0.53.0 — the binder writes the object storage's private address

Adopt: pin the tag and run the binder. A `xema-deploy` engine built from a commit that contains `04ba4fe6be90` reads the new key; an older one accepts it and ignores it.

**Object storage.** Where the stack publishes `blob_private_ip` (Azure, storage private endpoint), the binder now writes `secret-inputs.yaml` `objectStore.privateEndpointAddress` and owns that key, as it does `postgres.privateEndpointAddress`. A site that wrote the address by hand as `infra.yaml#minio.host` removes it and `minio.port` together afterwards (a port without a host is refused), once its engine reads the new key.

## v0.52.4 — File Storage: an output to guard it, no empty driver version

Nothing to adopt, unless a root set `rwx_file_storage_chart_version = ""`: name a version.

**UpCloud.** The stack outputs `file_storage_ids`. README § One node shows the guard an OpenTofu 1.12+ calling root can add against deleting the File Storage, and more of who reaches the files.

## v0.52.3 — shared storage installs again; a one-node UpCloud example

Nothing to adopt: the new inputs default to the previous behaviour, apart from the chart pin below.

**Shared storage.** The default chart repository of `cluster-addons/rwx-storage` answered 404, so a new install with shared storage on DigitalOcean or UpCloud failed. It is now `openebs-archive.github.io`, the same chart. An existing release is updated in place on the next apply, which also turns the chart's analytics off. The UpCloud stack now pins the chart to 0.11.0 (`rwx_chart_version`): an existing release on an older chart is raised to it by that apply. The DigitalOcean stack pins the same version by default, so an older release there is raised to 0.11.0 too. `cluster-addons/rwx-storage` has two new outputs, `release` and `storage_class`.

**UpCloud File Storage.** `rwx_backend = "file_storage"` keeps shared files on UpCloud File Storage through `csi-driver-nfs` (`rwx_file_storage_size_gib`, at least 250). Choose it at the first install: changing away from it, turning shared storage off or `destroy` deletes the service with every file, and the stack sets no guard, because HashiCorp Terraform does not accept a variable in `prevent_destroy`. `rwx_file_storage_chart_version` pins the driver.

**Cloudflare.** New module `providers/cloudflare/custom-hostnames`: the zone records Cloudflare for SaaS needs to serve customers’ own domains.

**UpCloud.** `stacks/upcloud/xema-substrate/one-node.tfvars.example` and README § One node describe the one-server installation. `providers/upcloud/managed-postgres` outputs `size`.

## v0.52.2 — the binder fills an empty database host and CA

No input changes; nothing to adopt.

**Binder.** A key the stack gives a value for, declared empty (`caCertificate:` with nothing after it, `""`, `null`, `~`) or as `UNFILLED:<id>`, is filled in. Before, a bare key made the merge refuse its whole section, and an empty or `UNFILLED:` `postgres.directHost` was kept as your own host, so no `postgres.caCertificate` was added beside it. Under `--deployment-custody openbao` such a role (`postgres.role`, for one) is read as undeclared, so the stack's app role is used.

**Docs (Azure).** The firewall rule inputs say that they are ignored for `private_endpoint` as for `private`, and that an over-wide range is refused on a private server too.

## v0.52.1 — the binder says how to keep a database CA current

No input changes; nothing to adopt.

**Binder.** Beside a `postgres.directHost` of your own, an empty or `UNFILLED:` `postgres.caCertificate` no longer counts as a CA you declared: the stack's is filled in where it reports no host. Where your host is another name of the stack's server, the report now says to write the CA by hand or to declare the stack's host. It no longer calls a host yours where it cannot tell.

**Docs (Azure).** The `public_firewall_rules` output is empty for `private_endpoint` as for `private`.

## v0.52.0 — the database CA stays current, and Azure firewall ranges are limited

Two inputs are stricter (minor). Read **Adopt** before upgrading.

**Database CA.** **Why:** a rotated CA was never taken over, and a consumed server had none. **Now:** `bind-outputs.mjs` owns `postgres.caCertificate`: a run after a CA rotation replaces it. It stays where the stack has none (UpCloud), and beside a `postgres.directHost` of your own that the stack does not report as its host, a consumed database included; where the stack reports another host, none is added. The Azure and DigitalOcean stacks output `postgres_ca_certificate` also for a database they only consume (DigitalOcean: `existing_database_cluster_id`, read with a token that has `database:read`; the id must be known at plan). The value does nothing until the deployment is rendered by an `xema-deploy` that reads `postgres.caCertificate` (on its `develop` since `74d28bffde`, in no tagged release yet). Not yet proven against a live server.

**Binder.** A value may be written as a block scalar (`caCertificate: |`). A run that rewrites a bannered file names the keys it drops.

**Firewall rules (Azure).** **Why:** `public_firewall_rules` accepted `0.0.0.0`-`255.255.255.255`. **Now:** a rule (module `public_firewall_rules`, stack `postgres_public_firewall_rules`) is an IPv4 range, the end not below the start, of a /8 at most, and `0.0.0.0`-`0.0.0.0` is refused.

**Passwords (Azure, UpCloud).** A `scoped_pool_admin_password` (Azure, UpCloud) or `pooler_auth_password` (Azure) with nothing that uses it was ignored silently; it now warns.

**Moved.** The Azure public roots are in `modules/providers/azure/postgres-public-roots/`, no longer in `managed-postgres/`.

**Adopt:**

- List narrower Azure firewall ranges. A server that relied on "allow Azure services" must name the addresses that reach it. The rules are checked on a private server too, which ignores them: remove or narrow them there.
- A `terraform test` of a root that passes one of those passwords with nothing that uses it now fails on the warning.
- On an Azure or DigitalOcean deployment a different `postgres.caCertificate` you wrote is replaced, unless it is beside a `postgres.directHost` of your own as above. On a consumed database check that an added CA is that database's, and after its rotation delete the key and run the binder again.
- DigitalOcean consume mode: `do_token` needs `database:read`, and `existing_database_cluster_id` must be known at plan.
- A source mirror or vendored copy of `providers/azure/managed-postgres` needs its new sibling `providers/azure/postgres-public-roots`.

## v0.51.0 — every cloud outputs its database CA, and a custody run's keys survive the next run

One new output (minor). Read **Adopt** before upgrading.

**Database CA.** **Why:** a workload that verifies its database (Temporal, from its first install) needs the CA, and no stack output it. **Now:** the Azure, DigitalOcean and UpCloud substrate stacks output `postgres_ca_certificate`, a public PEM bundle, and the modules `ca_certificate` (no longer sensitive). Azure: the two public roots Microsoft documents (`modules/providers/azure/managed-postgres/public-roots.pem`). DigitalOcean: the cluster's CA, now read in every `sql_sslmode`. UpCloud: null, because the provider exposes none; take it from `GET https://api.upcloud.com/1.3/database/certificate`. `bind-outputs.mjs` writes it to `secret-inputs.yaml#postgres.caCertificate`. Not yet proven against a live server.

**Binder.** A file merged under `--deployment-custody openbao` loses the generated banner, so a later run without the option merges it instead of rewriting it. A key whose output became null is kept and reported by name. An `--externals` symlink with no target is refused.

**Azure.** `pooler_auth` or `pooler_auth_grants` with no role or database is now applied. An empty `authorized_ip_ranges` on a public cluster plans with a warning (`check.api_is_restricted`).

**Adopt:**

- A root that re-exports the stack outputs adds `postgres_ca_certificate`, and binds with this release's binder: an older one refuses the output it does not know.
- On an Azure or DigitalOcean deployment the binder now adds `postgres.caCertificate`, which declares the CA to the deployment.
- A file that a v0.50.0 custody run merged still carries the banner: run the binder once more with `--deployment-custody openbao`, or delete the banner lines, before any run without it. From then on a changed derived value is reported and kept, except `privateEndpointAddress` and `objectStore.accessKey`.
- A `terraform test` of a root with an Azure public cluster and no `cluster_authorized_ip_ranges` fails on the warning until the list is set.

## v0.50.0 — OpenBao deployments get their Terraform-authored credentials, the SQL steps can verify the database certificate, and the UpCloud stack creates the pool admin

New inputs and options are off by default (minor). Read **Adopt** before upgrading: it lists what a root may have to change.

**Binder.** **Why:** a deployment that keeps its secrets in OpenBao reads the role passwords and the S3 secret key that Terraform set, and nothing delivered them. **Now:** `bind-outputs.mjs --deployment-custody openbao` writes them to the externals file and the S3 endpoint, region and access key id to `objectStore` (`tooling/bind/README.md`). Under the option, a file the binder wrote earlier is merged rather than rewritten, so the role names you added survive, and a nested map or list under a section is kept. The externals file is written 0600 and renamed into place.

**Verified TLS (DigitalOcean, UpCloud).** **Why:** `require` encrypts but checks no certificate, also over the public route. **Now:** DigitalOcean: `postgres_sslmode` (module `sql_sslmode`) `verify-ca` or `verify-full`, with the CA from `digitalocean_database_ca`, written under `.terraform/`. UpCloud: `postgres_sql_tls` (module `sql_tls`) `{ sslmode, ca_file }`, the CA supplied by you. `postgres-tenancy` takes `sql_connection.sslrootcert`. A verify mode without a CA path, and a CA path with `require`, are refused (the latter in `postgres-tenancy` too). Azure has no verify input yet and stays on `require`. Verify modes are not yet proven on a live cluster.

**Pool admin (UpCloud stack).** New and optional: `postgres_scoped_pool_admin` and `postgres_scoped_pool_admin_password`; `postgres_role_passwords` then carries the pool admin's too. The calling root generates the password, so one apply is enough. Not yet proven on a live database.

**Adopt:**

- **Providers.** The DigitalOcean database module and stack now need `hashicorp/external`, also with `require`, and every PostgreSQL module and stack needs `cyrilgdn/postgresql` `>= 1.27` (1.24 to 1.26 check the host name under `verify-ca`, `psql` does not). Put both in your provider mirror. A lock that holds `cyrilgdn/postgresql` below 1.27, or a root that pins it below 1.27, must move: raise the root's pin; delete that provider's block from `.terraform.lock.hcl` (a committed lock, or the uncommitted one of a persistent working directory); run plain `terraform init` (`init -upgrade` also moves your other providers) and keep or commit the lock. A read-only lock is updated this way first. A lock shared across platforms and filled from a mirror: refill it with `terraform providers lock -platform=<os_arch>` for each platform (with `-fs-mirror` or `-net-mirror`).
- Provider 1.27 reads `~/.postgresql/root.crt` as `psql` does: with such a file, `require` verifies the server against it.
- A root that re-exports `blob_region` (new on the DigitalOcean and UpCloud stacks) binds with the v0.50.0 binder or later: an older one refuses the output it does not know.
- `stacks/digitalocean/xema-substrate` with `buckets` or an extension's `object_buckets` needs `do_spaces_access_id` and `do_spaces_secret_key` as inputs, and is otherwise refused at plan. Keys given only as `SPACES_*` environment variables no longer pass: set `TF_VAR_do_spaces_access_id` and `TF_VAR_do_spaces_secret_key`.
- The Azure `authorized_ip_ranges` and `allowed_ssh_cidrs` (and the stack inputs that feed them) refuse a range shorter than `/8`, as the DigitalOcean and UpCloud ones do since v0.48.0.
- `postgres-tenancy` `sql_connection.sslmode` accepts `require`, `verify-ca` and `verify-full` only.
- A DigitalOcean cluster with an empty `api_allowed_addresses` now plans with a warning: its Kubernetes API has no firewall. Nothing is refused, but a `terraform test` of your root fails on the warning until the list is set.
- A PostgreSQL module given `extension_template` (on Azure and UpCloud also `scoped_pool_admin`) and no role or database used to ignore it; it now applies it, or refuses what it cannot.
- With `pooler_auth_grants`, the first apply replaces that step once: it now also runs again when `connecting_role` changes. The grants converge.

## v0.48.0 — allowed ranges shorter than /8 are refused, and a consumed DigitalOcean cluster joins the database firewall

A root has to change only if it allows a range shorter than `/8` (minor).

**Allowed ranges (all four DigitalOcean and UpCloud cluster and database modules).** **Why:** only `/0` was refused, so `0.0.0.0/1` with `128.0.0.0/1` opened the Kubernetes API or the database to everyone. **Now:** `api_allowed_addresses`, `trusted_sources`, `public_allowed_addresses`, UpCloud `private_cidrs` and the stack inputs that feed them refuse a prefix shorter than `/8`. **Adopt:** list narrower ranges.

A root on `stacks/digitalocean/xema-substrate` with `enable_cluster = false`, `postgres_allowed_addresses` set and either `cluster_name` set or an in-cluster area enabled: the next apply adds the consumed cluster to the database firewall (it was missing). With `cluster_name` set and no in-cluster area, that root now reads the cluster at plan: the plan fails if the token cannot read it, and the root's state now keeps its `kube_config`, a cluster credential. With only `deployment_name` set and no in-cluster area no cluster is admitted, and the plan warns. `postgres_allowed_addresses = []` is now accepted with a consumed cluster named by `cluster_name`.

`providers/upcloud/managed-postgres` warns, naming the route, when public addresses are set and the service lists no public primary (SQL then uses the private host), and outputs `storage_gib` and `termination_protection`.

Documentation: changing `connecting_role` with `pooler_auth` needs a manual grant before and a revoke after (`modules/postgres-tenancy/README.md`); a refused switch to DigitalOcean `tenancy` may already have changed role passwords; `running = false` on DigitalOcean depends on a private preview.

## v0.47.0 — UpCloud substrate, and pause, API firewall, database and bucket inputs on DigitalOcean

No root has to change (minor): every new input is off by default.

A root on `stacks/digitalocean/xema-substrate` or the DigitalOcean modules: the `digitalocean/digitalocean` provider floor is now `>= 2.115`, and the stack and `providers/digitalocean/managed-postgres` also require `cyrilgdn/postgresql` and `hashicorp/random`, so run `init -upgrade` once. New and optional: `deployment_name`, `running`, `api_allowed_addresses`, `cluster_ha`, `create_vpc`, `postgres_storage_gib`, `postgres_allowed_addresses`, `postgres_sql_tenancy` (and its inputs), `buckets`; the module `providers/digitalocean/network`. With `buckets`, the stack outputs `blob_endpoint`, the key outputs and `substrate.blob_endpoint`. `running = false` is not yet proven on a live cluster.

**Setting `postgres_sql_tenancy = true` (the module's `tenancy`) on an existing DigitalOcean cluster deletes its databases and users, with their data,** unless you first take them out of state: follow [Switching an existing cluster](modules/providers/digitalocean/managed-postgres/README.md#switching-an-existing-cluster-to-tenancy). A new cluster needs nothing.

New: `stacks/upcloud/xema-substrate` and `modules/providers/upcloud/` (network, cluster, managed-postgres, object-bucket). Needs OpenTofu or Terraform 1.11 or later and `psql`.

`tooling/bind`: an S3 `substrate.blob_endpoint` (no `blob_account`) is now an operator step and is never written as `objectStore.azureBlobEndpoint`; `blob_access_key_id` and `blob_secret_access_key` are operator steps.

## v0.46.0 — the postgresql provider's sessions ignore a database's search_path

A root using `modules/postgres-tenancy`, `providers/azure/managed-postgres` or `stacks/azure/xema-substrate` adds one step per database and needs `psql` wherever it has a SQL connection (minor); extensions and grants do not move or change. **Why:** the provider signs in to each database as the admin to grant in it and to create extensions, and calls built-ins unqualified, so a database's owner could set a `search_path` that ran its own functions as the admin. **Now:** before any grant or extension, `psql` runs `ALTER ROLE <connecting role> IN DATABASE <database> SET search_path = pg_catalog`, which the owner cannot override, in every managed database, the extension template and the stack's extension databases, and creates the declared extensions there (in `public`, or the schema the control file names); the `postgresql_extension` resources keep their addresses and state. It runs again when a database is replaced, when its extensions, the connecting role or the host, port or database of the SQL connection change, or when a release changes the statements. **The first plan and apply after the upgrade still refresh the existing grants and extensions, and make any grant change of that apply, before the pin exists**; to close that window, run the statement yourself first, once for each database, from the maintenance database. **Limits:** an owner with `CREATEDB` can recreate its database without the pin, and a pin removed outside Terraform is not detected. **Adopt:**

- Every session of the admin (`connecting_role`) in a managed database now starts with `search_path=pg_catalog`: SQL you run there as that role must name its schema.
- A `postgresql_extension` of your own, created through that role in such a database, must set `schema` (for example `schema = "public"`), or it lands in `pg_catalog`. Existing extensions stay where they are.
- A root with `role_ownership = "unowned"` and a `sql_connection` (the Azure stack and `managed-postgres` always have one) now needs `psql` on the apply host and `connecting_password`; without the password, or with an empty one, the plan is refused. A `postgres-tenancy` root with no `sql_connection` pins nothing and the plan warns.
- Every other `psql` step of `modules/postgres-tenancy` (ownership markers, server version check, pool admin fence, pooler auth, pooler auth grants) is replaced once by this upgrade, and afterwards also runs again when its server, its target database or its SQL changes (pooler auth also when `connecting_role` changes); until now such a change updated the plan and ran nothing. The statements converge, so this one run changes nothing on an unchanged server. As on every run, `pooler_auth` revokes the login creators its own SQL does not list: a root that owns the pooler must list every deployment behind it before this apply.

`providers/azure/managed-postgres` also creates the server's `azure.extensions` allow-list before its tenancy.

## v0.45.1 — the Azure stack reads no pool admin secret it does not use

No root has to change (patch).

### Inputs with no Postgres tenancy neither fail the plan nor go unreported

A root using `stacks/azure/xema-substrate` needs no change (patch): only a root with `enable_managed_postgres = false` and an empty `platform_databases` is affected. **Why:** the plan said `postgres_scoped_pool_admin` does nothing there, yet still read its password from Key Vault, so a missing secret failed the plan; and `postgres_pooler_auth_password` set alone was ignored without a word. **Now:** the secret is read only where a tenancy uses it, and the warning names `postgres_pooler_auth_password` too.

## v0.45.0 — a deployment grants its own login creators on the pooler auth database

No root has to change (minor): every new input is off by default and an existing root plans nothing new.

### Every psql step of postgres-tenancy ignores the database's search_path

A root using `modules/postgres-tenancy` or `stacks/azure/xema-substrate` needs no change (patch): only the steps' environment changes, so an existing root plans nothing new and a step that already ran does not run again. **Why:** the `scoped_pool_admin` step connects to the application database as `connecting_role` and called `hashtext` and `pg_advisory_xact_lock` by unqualified name. The database's owner can set a `search_path` on it, so a function of the same name created by that owner could run in the administrator's session. **Now:** that step starts with `search_path=pg_catalog`, as the pooler auth steps already do, and so do the role marker, the server version check and the extension template marker.

### The Azure stack warns about Postgres inputs it does not apply

A root using `stacks/azure/xema-substrate` needs no change (patch). **Why:** with `enable_managed_postgres = false` and an empty `platform_databases` the stack manages no tenancy, so `postgres_scoped_pool_admin`, `postgres_pooler_auth`, `postgres_pooler_auth_grants` and `postgres_extension_template` were ignored without a word. **Now:** the plan prints a warning that names them. Nothing else changes.

### A deployment grants its own login creators on the pooler auth database

A root using `stacks/azure/xema-substrate` needs no change (minor): off by default, a plan on an existing root shows nothing new (a root with `postgres_pooler_auth` set plans nothing new either). **Why:** the pooler's apply granted only the creators that existed when it last ran, so a deployment applied later had its logins refused at the pooler. **Now:** `modules/postgres-tenancy`, `providers/azure/managed-postgres` (`pooler_auth_grants`) and the Azure stack (`postgres_pooler_auth_grants`) take `{ owner, database, sql }` and run it in the deployment's own apply, after its roles, pool admin and `pooler_auth`; a missing auth database or creator is printed as a `WARN` line in the apply. `pooler_auth` now waits for the roles and the pool admin, and prints its own warnings the same way. Both steps start every session with `search_path=pg_catalog`, so nothing set on a database or role can shadow a name. **Adopt:** pass the `postgres_pooler_auth_grants` of xema-deploy's Terraform roster when it carries one.

### The create_writer_role flip is documented in an order that works

No consumer change (documentation only). **Why:** the v0.44.0 text told an existing account flipping `create_writer_role` from true to false to define the external role first from the `audit_writer_role` output, but that name is the module's own role name, so the two conflict. **Now:** the module README ("Immutable audit store") gives the order: define the external role under another name (for example `<name>-audit-writer-external`) in the privileged root, assign it, confirm the writer works, remove the module role's assignment, then flip; for false to true, flip, assign the module's role, confirm, then remove the external assignment and role. It also shows the output passed to the privileged root as an input and that its lists go in the `permissions` block with a `scope`. **Adopt:** nothing; an account already flipped by the old order should follow the README.

## v0.44.0 — audit accounts refuse public read and default to no account key

A root using `immutable_audit` may see its account key turn off (minor); every other root plans nothing new. **Why:** an audit store readable anonymously, or writable with the account key outside Entra role assignments, defeats its purpose. **Now:** with `immutable_audit` set, `providers/azure/object-bucket` refuses `acl = "public-read"` and `shared_access_key_enabled = true`, and `shared_access_key_enabled` is now `null` by default (true for any other account, false for an audit account). `gateway-tls` applies its NGINX Gateway Fabric 2.3.0 floor only when it installs NGF (a customer-managed Gateway may name an older chart), and `ngf_chart_version` refuses trailing text such as `2.3.0junk` or a fourth component; a pre-release of 2.3.0 itself (`2.3.0-rc.1`) is refused as it orders before 2.3.0, a pre-release of a later version is accepted. **Adopt:** an audit account's writer must authenticate with its Entra identity, not the account key (`primary_access_key` is no longer usable); nothing else changes. When flipping `create_writer_role` from true to false, define and assign the external role first; from false to true, delete or rename the external `<name>-audit-writer` role first.

## v0.43.0 — the audit-writer role can be defined in another root

No consumer change (minor): `immutable_audit.create_writer_role` defaults to `true`, so a root on v0.42.0 plans nothing new. **Why:** the module defined the role in the account's root, and a pipeline identity with only Contributor (no `Microsoft.Authorization` write) got the account and then a 403 on the role at every later apply. **Now:** `create_writer_role = false` creates no role definition (`audit_writer_role_definition_id` is null), and the new output `audit_writer_role` (`name`, `actions`, `data_actions`, `not_actions`, `not_data_actions`, `assignable_scopes`; null unless `immutable_audit` is set) holds exactly what the module would have created. **Adopt:** if the account's pipeline cannot create role definitions, set `create_writer_role = false`, define the role in a privileged root from that output, and assign it by that root's `role_definition_resource_id` (module README, "Immutable audit store").

## v0.42.0 — the Azure object-bucket can be an immutable audit store

No consumer change (minor): off by default; with `immutable_audit` unset a plan shows nothing new. **Why:** an audit trail needs storage that nobody, an administrator included, can overwrite or delete before its retention ends. **Now:** `providers/azure/object-bucket` takes `immutable_audit = { retention_days, locked, allow_protected_append_writes }`: Azure version-level immutability with a default time-based retention on every blob version, and a custom role `<name>-audit-writer` (containers read; blob data read, write and `immutableStorage/runAsSuperUser/action`; no delete) with output `audit_writer_role_definition_id`. It needs `versioning = true` and may be combined with `recovery_window_days` (the earlier refusal of that pair stays for every other account: it protects the erasure delay, it is not an Azure limit). Unlocked by default, so a test environment can be torn down; `locked = true` is irreversible and needs a second apply (an in-place update; the provider refuses it on a create). Until it is set, the writer role can shorten or clear version policies. **Adopt:** to use it, create a new dedicated account (Azure enables version-level immutability only at account creation, so an existing account is replaced) with `versioning = true`, assign the role output with `azurerm_role_assignment`, and set `locked = true` in dev first, then prod (module README, "Immutable audit store").

## v0.41.0 — the Gateway's access log carries no query string and no Referer

A root using `modules/cluster-addons/gateway-tls` with `gateway_implementation = "nginx-gateway-fabric"` needs no change (minor): the next apply updates the Gateway's NginxProxy and the NGINX data plane picks up the new log format. **Why:** NGINX Gateway Fabric's default access log line carries the full request line (query string included), the client address, the Referer and the user agent, which can hold personal data (GDPR). **Now:** the NginxProxy sets `spec.logging.accessLog.format` to `$request_method $uri $server_protocol "-"`: method, path without query string, protocol, and a literal `-` for the Referer, for every install (needs NGF chart 2.3.0 or later; the pinned default is 2.7.2). A customer-managed Gateway is the customer's and is untouched. `ngf_chart_version` now refuses a version below 2.3.0 at plan time. **Adopt:** nothing; a root pinning NGF 2.2.x or older must raise `ngf_chart_version` to 2.3.0 or later; log consumers that parsed the old default line must read the new four-field line.

## v0.40.0 — the Azure stack takes the deployment's Postgres role options

A root using `stacks/azure/xema-substrate` needs no change (minor): off by default, a plan on an existing root shows nothing new. **Why:** the org provisioner's `connection_limit = 7` was fixed in the stack and the app role was unlimited, so a deployment could not size either to its pool. **Now:** the stack takes `postgres_role_options` (`map({ create_database, create_role, connection_limit })` keyed by full role name, default `null`), merged over the stack's own options per role and per attribute; a role or attribute it leaves unset keeps today's value (org provisioner `connection_limit` 7, the app role unlimited). `postgres-tenancy` and `managed-postgres` output `role_settings`, the settings each role is created with. **Adopt:** pass the `postgres_role_options` of xema-deploy's substrate roster; nothing else changes.

## v0.39.0 — a Terraform-provisioned Postgres converges the pooler auth objects

A root using `stacks/azure/xema-substrate` needs no change (minor): off by default, a plan on an existing root shows nothing new. **Why:** the self-hosted Postgres host door creates the pooler auth objects (`<role>_pooler_auth`, its database and NOLOGIN owner, `xema_pooler.credentials` and its writers, `pgbouncer.get_auth`) only for a sql-bootstrap deployment, so on a Terraform-provisioned server the org database pool answered `POOLER_CREDENTIAL_UNAVAILABLE`. **Now:** `stacks/azure/xema-substrate` takes `postgres_pooler_auth` (`{ auth_user, owner, database, connection_limit, bootstrap_sql, database_sql }`, default `null`) and the sensitive `postgres_pooler_auth_password`; `modules/postgres-tenancy` and `managed-postgres` take `pooler_auth` and `pooler_auth_password`. Set, `postgres-tenancy` runs xema-deploy's rendered SQL with psql as `connecting_role`: `bootstrap_sql` on `postgres` (not in one transaction), then `database_sql` in the auth database after `SET ROLE <owner>`; the password reaches psql through the environment, never argv. The step is replaced when either SQL or the password changes; it needs `postgres_role_ownership = "installation"`. **Adopt:** pass `postgres_pooler_auth` and `postgres_pooler_auth_password` from xema-deploy's Terraform roster (`terraform-roster.auto.tfvars.json`); put the auth_user line in the pooler's userlist.

## v0.38.0 — the Azure stack outputs the private-endpoint addresses Azure allocated

A root using `stacks/azure/xema-substrate` needs no change (minor): two new keys in the `substrate` output, nothing planned differently. **Why:** a deployment reaching Postgres through a private endpoint had that endpoint's address committed by hand, and it drifted when Azure allocated another. **Now:** `substrate.postgres_private_ip` and `substrate.blob_private_ip` carry the private endpoints' `private_ip_address` (null when the endpoint does not exist; null on DigitalOcean). `tooling/bind` writes `postgres_private_ip` to `secret-inputs.yaml` `postgres.privateEndpointAddress`, a key the output owns: a different value already in the file is replaced and reported, never kept. `blob_private_ip` is ignored (no deployment reader yet). The binder also classifies the `rwx_recovery_window_days` and `rwx_snapshot_age_command` outputs, which it refused as unknown. **Adopt:** nothing; re-run the binder after apply.

## v0.37.0 — the Azure stack can create the org database pool's extension template

A root using `stacks/azure/xema-substrate` needs no change (minor): off by default, a plan on an existing root shows nothing new. **Why:** the org database pool creates org databases as `CREATE DATABASE … TEMPLATE <deployment>_extension_template`, and on a Terraform-provisioned server nothing created that template, so the first org database failed with `template database "<deployment>_extension_template" does not exist`. **Now:** `stacks/azure/xema-substrate` takes `postgres_extension_template` (`{ name, extensions }`, default `null`); set, `postgres-tenancy` creates the database from template0 as a template (so the org provisioner, which owns nothing, may clone it), owned by the admin, with the extensions created in it, CONNECT revoked from PUBLIC and the installation's marker as its comment. `postgres-tenancy` and `managed-postgres` take `extension_template` and output it. **Adopt:** pass the `postgres_extension_template` of xema-deploy's Terraform roster (`terraform-roster.auto.tfvars.json`); each extension must be in the server's `azure.extensions`.

## v0.36.0 — the Azure stack can create the org database pool's provisioner role

A root using `stacks/azure/xema-substrate` needs no change (minor): off by default, a plan on an existing root shows nothing new. A root calling `modules/providers/azure/managed-postgres` directly must pass `connect_grants` (see **Breaking** below). **Why:** a deployment's first org database pool needs `secret-inputs.yaml#postgres.orgProvisionerRole` and a Postgres role `<app>_org_provisioner` with LOGIN CREATEDB CREATEROLE, and a customer had to write the password and the role in its own root. **Now:** `stacks/azure/xema-substrate` takes `postgres_org_provisioner_role` (`"enabled"` or `"disabled"`, default `"disabled"`); enabled, `postgres-tenancy` creates `<deployment>_org_provisioner` with the installation's ownership marker as its comment and connection limit 7 (xema-deploy's `ORG_PROVISIONER_CONNECTION_LIMIT`), and its generated password is in `postgres_role_passwords`. `postgres-tenancy` and `managed-postgres` `role_options` gain `create_role` (default false). **Adopt:** set `postgres_org_provisioner_role = "enabled"`, declare `postgres.orgProvisionerRole: <deployment>_org_provisioner` in the deployment's `secret-inputs.yaml`, and route `postgres_role_passwords["<deployment>_org_provisioner"]` into the deploy-secrets group `postgres-org-provisioner`, key `password`.

**Breaking** for a root that calls `modules/providers/azure/managed-postgres` directly (not through `stacks/azure/xema-substrate`, which passes its own): the module now takes `connect_grants` (`role => set(database)`, default `{}`). Before, every role got CONNECT on every database; now a role absent from the map gets none, and loses CONNECT on the next apply. **Adopt:** pass the old behaviour explicitly: `connect_grants = { for role in var.roles : role => var.databases }` (with the module's own `roles` and `databases` values).

## v0.35.1 — the Azure shared-storage class names the node subnet

A consumer sees one plan difference: the StorageClass is replaced (same name; parameters are immutable in Kubernetes). **Why:** with no subnet named, Azure Files NFS tried to add a Microsoft.Storage service endpoint to every subnet of the vnet, including AzureBastionSubnet, and the claims stayed Pending. **Now:** `stacks/azure/xema-substrate` adds `vnetResourceGroup`, `vnetName` and `subnetName` (taken from `network.aks_subnet_id`) to the class parameters; `rwx_storage_class_parameters` still wins on the same key. `cluster-addons/rwx-storage` outputs `storage_class_parameters`. **Adopt:** nothing; apply. Existing bound claims are unaffected, Pending ones bind on the replaced class.

## v0.35.0 — deleted files in object storage can be recovered for a set number of days

No consumer change (minor): off by default; an existing account or bucket is updated in place when set, nothing is recreated. **Why:** nothing deleted from a deployment's object storage could be recovered, and an erased person's file needs a known end. **Now:** both `object-bucket` modules take `recovery_window_days` (whole number 1-365, default `null`). Azure sets blob and container soft delete; DigitalOcean enables versioning and expires noncurrent versions. The number is the recovery window and the erasure delay. On Azure it is refused with `versioning = true` (versions have no end). The Azure stack takes it for the platform account as `blob_recovery_window_days`, and extension `object_buckets` claims take `recovery_window_days`. It does not protect against losing the account or bucket: keep a copy elsewhere. **Adopt:** nothing; set the input to turn it on. Before relying on the number, delete the old blob versions of an Azure account that ever ran `versioning = true`, and do not unset it on DigitalOcean until the window has passed (module READMEs, "Recovery window").

Also in v0.35.0: scheduled snapshots of the shared storage, off by default (no consumer change; with the inputs unset a plan shows nothing new and the StorageClass never changes). **Why:** a deployment's shared workspace storage could not be recovered after a file or share was deleted by mistake. **Now:** `cluster-addons/rwx-storage` takes `recovery_window_days` (1-190, default `null`), `snapshot_every_hours` (default 24), `snapshot_namespaces`, `snapshot_claim_labels` and `snapscheduler_chart_repository` / `_chart_version` / `_images`; set, it installs snapscheduler 3.5.0 (upstream, unmodified, AGPL-3.0) and one snapshot schedule per namespace that expires snapshots after the window, and outputs `recovery_window_days`, `snapshot_class_name` and `snapshot_age_command` (a read-only check, per claim, of the newest ready and oldest snapshot). The Azure stack passes them as `rwx_recovery_window_days`, `rwx_snapshot_every_hours`, `rwx_snapshot_namespaces` and the same `snapscheduler_*` names, with outputs `rwx_recovery_window_days` and `rwx_snapshot_age_command`; the DigitalOcean stack takes `rwx_recovery_window_days` only to refuse it by name. The window is also the erasure delay (plus the account's soft delete days when a whole share is deleted). Azure Files only. Snapshots are in the same storage account: they do not protect against losing the account or region, and nobody is alerted unless the deployment schedules `snapshot_age_command`. Both snapscheduler images are pinned by digest for chart 3.5.0; another `snapscheduler_chart_version` is refused at plan unless `snapscheduler_images` gives both `controller` and `rbac_proxy`, each with a digest. The restore steps in the module README are not yet proved on a real share. **Adopt:** nothing; set `rwx_recovery_window_days` and `rwx_snapshot_namespaces` to turn it on.

## v0.34.0 — the Azure stack refuses a Postgres `max_connections` below what the deployment needs

Consumer change only if you want the check; a plan may now be refused. **Why:** a created server whose `max_connections` is lower than the deployment's connection demand fails at run time, not at plan. **Now:** `stacks/azure/xema-substrate` takes `postgres_required_connections` (default `null`, checks nothing; the value comes from the deploy tool's `postgres-tfvars` command). When it is set, managed Postgres is enabled and `postgres_parameters` sets a numeric `max_connections` below it, the plan is refused with both numbers; the stack knows no SKU default, so an unset `max_connections` is never refused. The release also adds `cluster_auto_scaler_profile` (default `null`, no plan difference) and sizing guidance in the stack README. **Adopt:** nothing; to check, pass `postgres_required_connections`, and raise `max_connections` or the SKU if the plan refuses.

## v0.33.1 — the tenant role keeps the memberships it gains at run time

A consumer may see a plan difference once. **Why:** `postgres-tenancy` roles are granted the per-database roles by org-database-pool at run time; the provider reads them back, and a later plan revoked them (error 2BP01 while objects depend on them). **Now:** `postgresql_role.this` ignores `roles` after create, so a plan never revokes those memberships; password and `connection_limit` stay managed. **Adopt:** nothing. A plan on an existing root may show the state update once as the lifecycle takes effect; it changes no membership.

## v0.33.0 — the pool administrator keeps the memberships it gains at run time

A consumer using `scoped_pool_admin` may see plan differences. **Why:** PostgreSQL 16 gives the pool admin ADMIN membership of every role the pool creates, and any update of the provider's role resource revoked them all. **Now:** `postgres-tenancy` creates the pool admin once and ignores `roles`, `password` and `connection_limit` afterwards, so it never updates; it grants it no role and a check warns if it holds `pg_signal_backend`. A new `psql` step sets the password (read from its environment, never argv) and the connection limit in one transaction, and is replaced when the password or the limit changes. **Adopt:** nothing to change. `psql` must still be on the PATH of the apply host; expect the fence step to be replaced once on the first apply.

## v0.32.1 — the management runner's test carries no personal data

No consumer change (patch). `providers/azure/management-runner`'s maintenance-window test used a real SSH public key
with a personal comment; it is a throwaway test key now. The test also decodes the rendered cloud-init as YAML, so a
template slip that breaks the document fails it. Consumers who vendor the module should take this tag instead of
v0.32.0.

## v0.32.0 — the management runner applies pending restarts when idle

No consumer change: on by default for new VMs; an existing VM keeps its VM and gets the window only when its cloud-init is applied in place (README). **Why:** v0.30.0 stops automatic reboots, so kernel and library restarts stayed pending indefinitely. **Now:** `providers/azure/management-runner` has `maintenance_window` (default daily 03:00, 180 minutes): a systemd timer runs a script that waits while a GitHub Actions job runs, then restarts pending services or reboots for a kernel. The outcome is in the journal and `/var/lib/xema-maintenance/last.json`. **Adopt:** nothing; to move or disable it set `maintenance_window`.

## v0.31.0 — a sized Azure example

No consumer change (examples, plus one relaxed validation). **Why:** `examples/azure` left the network policy engine, secret boundaries, RBAC mode, scoped Postgres plane, extensions and sizing implicit, so a new customer rediscovered each. **Now:** `examples/azure/terraform.tfvars.example` states each decision with its reason, the example root passes `cluster_network_policy_engine`, `manage_role_assignments`, `postgres_scoped_pool_admin`, `postgres_extensions` and `postgres_parameters` through and outputs `required_role_assignments` and `secret_stores`,. `postgres_extensions` accepts hyphenated names such as `uuid-ossp`; previously refused.

## v0.30.0 — the management runner is never rebooted or replaced mid-run

No consumer change (minor). **Why:** an automatic security update could reboot the runner VM or restart its services, and a
changed `custom_data` (the module's cloud-init or `extra_cloud_init`) replaced the VM; either ends a deployment run in
progress. **Now:** `providers/azure/management-runner`'s cloud-init writes `Unattended-Upgrade::Automatic-Reboot "false"` and
sets needrestart to list mode (security updates still install; libraries and kernels take effect at a planned reboot), and the
VM ignores later `custom_data` changes: cloud-init runs at first boot only, so a new VM gets the current document and a
running VM is never replaced by a change to it. **Adopt:** nothing to change; an existing runner keeps its VM. To give it the
two settings now, write the same two files in place (README, "Changing cloud-init"); to apply any later cloud-init change to
a running VM, do the same, or replace it on purpose with `terraform apply -replace=…` when no run is on it.

## v0.29.0 — the scoped Postgres plane's pool admin on Azure (XEMA-13169)

No consumer change: unset is the previous behaviour (minor, additive). **Why:** a deployment that arms the org-database-pool
scoped plane (`seedFacts.orgDatabasePoolScopedPlane`) needs `<shared biome database>_pool_admin` and that database's fence;
the self-hosted Postgres host door creates them (xema-deploy door.sh § 6), and on Azure nothing did, so such a deployment could
not arm and its members shared one role. **Now:** `modules/postgres-tenancy` gains `scoped_pool_admin`
(`{ database, connection_limit = 5 }`) and `scoped_pool_admin_password`: the role LOGIN CREATEROLE NOSUPERUSER NOCREATEDB
NOREPLICATION NOBYPASSRLS, a member of no role, `CONNECT, TEMPORARY, CREATE` WITH GRANT OPTION on the database, and a `psql`
step under `SET ROLE` to the database owner that sets UTC, revokes PUBLIC `CREATE` on schema `public` and creates
`xema_pooler.credentials` for the pool admin. PostgreSQL 16 or later is required (below 16 CREATEROLE is cluster-wide): a
`psql` step refuses an older server before the role is created, and `providers/azure/managed-postgres`, which passes both
inputs through, refuses `engine_version` below 16 at plan. A password set without `scoped_pool_admin` warns (a check) and
creates nothing.
`stacks/azure/xema-substrate` gains `postgres_scoped_pool_admin` (`{ database, password_key_vault_id, password_secret_name }`):
`database` is a logical `platform_databases` name, and the password is read from the deployment's Key Vault, where the
secrets phase minted it. **Adopt (to arm):** set `postgres_scoped_pool_admin` with `password_secret_name` = xema-deploy's
`vaultObjectName` for `<ns>/postgres-pool-admin-credentials#password`, and apply this stack (or the tenancy root that
instantiates it) after the deployment's secrets phase has run. The password is never generated here (the secrets phase is
its one writer) and, like every role password of this module, reaches the server as plaintext `ALTER ROLE … PASSWORD`
through the provider and sits in state. The pooler `auth_user` read grant is not made.

## v0.28.0 — the deployer reads events (XEMA-13494)

No consumer change (minor, additive): `cluster-addons/deployer-identity` grants the deployer Role read-only `get`, `list` and
`watch` on `events` in the core and `events.k8s.io` groups, in every namespace it manages. A rollout watch can then report a
release's warning events (FailedScheduling, BackOff, FailedMount) instead of getting `Forbidden`. A root that granted
events itself through `extra_rules` may drop that entry.

## v0.27.0 — CORS rules on object-bucket (HAM-286)

No consumer change: unset is the previous behaviour (minor, additive). `providers/azure/object-bucket` and
`providers/digitalocean/object-bucket` gain `cors_rules` (default `[]`: no rules), so a browser can upload and download through
presigned PUT/GET straight to object storage. Each rule is `{ allowed_origins, allowed_methods, allowed_headers?, exposed_headers?, max_age? }`;
plan fails for an origin that is not `"*"` or a `scheme://host[:port]` without a path, a lower-case or unsupported method, or a negative or
fractional `max_age`. The rules live in the module's configuration, so an apply keeps them. `stacks/azure/xema-substrate` gains
`blob_cors_rules` (platform account); both substrate stacks' extension `object_buckets` claims gain an optional `cors_rules`.
**Azure:** rendered as `cors_rule` blocks in `blob_properties` of the storage account; at most 5 rules; methods DELETE GET HEAD MERGE POST OPTIONS
PUT PATCH. The azurerm provider requires at least one item in each rule's `allowed_headers` and `exposed_headers`, so the module requires them
non-empty (e.g. `["*"]`, `["ETag"]`) rather than inventing a placeholder. **DigitalOcean:** the separate
`digitalocean_spaces_bucket_cors_configuration` resource (absent when no rules); methods GET PUT DELETE POST HEAD; `max_age = 0` leaves the
preflight cache unset. The resource exists since provider 2.30, so the `>= 2.34` floor is unchanged.

## Unreleased — explicit `unowned` Postgres roles (XDO-7136)

No consumer change: the new input defaults to the previous behaviour (minor, additive). `modules/postgres-tenancy` and
`providers/azure/managed-postgres` gain `role_ownership`, and `stacks/azure/xema-substrate` gains `postgres_role_ownership`
(closed set `"installation"` default | `"unowned"`). **Why:** a tenant that is not a Xema installation (a shared Temporal
server's role) can have no ownership marker, and v0.25.0 refused to plan it. **Now:** `"unowned"` requires the marker to be
null (refused if set), stamps no role, runs no `psql`, and `sql_connection` / `connecting_password` become optional in
`postgres-tenancy` (required, by precondition, under `"installation"`); `role_ownership_markers` is empty. Unowned roles are
never adopted by any installation: `xema installation import` always refuses them as foreign. It is an opt-out, not a fallback.

## Unreleased — every Postgres role carries its installation's ownership marker (XEMA-7136)

**Consumer change.** `modules/postgres-tenancy` requires `ownership_marker`, `sql_connection` and `connecting_password`,
and writes `COMMENT ON ROLE <role> IS '<ownership_marker>'` on every role it manages, with `psql` (the provider cannot set a
comment), so `psql` must be on the PATH of the host running the apply. `providers/azure/managed-postgres` gains
`ownership_marker` (required with `roles` or `databases`) and `sql_host`; `stacks/azure/xema-substrate` gains
`postgres_ownership_marker` (default null; the plan fails by name when the stack creates a role without it), which the deployment engine's roster now emits.
**Why:** `xema installation import` refuses a role without the marker as foreign, so roles this stack created could never be
taken into custody. **Adopt:** pass the marker the deployment engine emits; the first apply plans one `terraform_data.role_marker`
per role and changes nothing else.

## Unreleased — settable PostgreSQL server parameters (Azure, XEMA-5655)

No consumer change: the new input defaults to the previous behaviour. `providers/azure/managed-postgres`
gains `parameters` (`map(string)`, default `{}`), one server configuration per entry;
`azure.extensions` is refused there. `stacks/azure/xema-substrate` threads it as
`postgres_parameters`. A root that holds its own `azurerm_postgresql_flexible_server_configuration`
for a name moves it to this map and imports or `moved`s the state entry, or the two fight over the value.

## v0.24.2 — a database owner can CREATE in `public` on Azure Flexible Server (XEMA-5612)

Fix. Nothing to change to adopt; a root with `database_owners` plans one new grant per owned database, in place.
**Bug:** Azure Flexible Server gives schema `public` to `azure_pg_admin`, so an owner role from `modules/postgres-tenancy` (and `providers/azure/managed-postgres`, which calls it) failed its first `CREATE TABLE` with 42501, although the apply was green.
**Now:** every role in `database_owners` gets `CREATE, USAGE` on its database's `public`. `connecting_role` must be a member of the schema's owner, or the apply fails with 42501; the Azure admin is one of `azure_pg_admin`. On a server below PostgreSQL 15, or one where `public` was removed, this grant can fail the apply.
**What a consumer must change:** nothing, unless a database's `public` is absent or its owner is a role `connecting_role` isn't a member of.

## v0.24.1 — BIND refuses a shared substrate's container prefix for another deployment (XEMA-5463)

Fix. No stack, module or tfvars change; only `tooling/bind/bind-outputs.mjs`.
**Bug:** BIND mapped `substrate.blob_container_prefix` to `objectStore.blobContainerPrefix` for every deployment it bound. The stack derives that prefix from its own `deployment_name`, so with one shared substrate (e.g. `acme-shared`) serving several deployments (`acme-dev`, `acme-prod`), each of them bound `acme-shared`'s containers and would have read and written the same data.
**Now:** the prefix binds only when `--deployment` is unset or equals the stack's `deployment_name`. For another deployment, BIND refuses, naming both deployments. `--consumed substrate.blob_container_prefix` turns the refusal into a reported omission. `substrate.blob_account` and `blob_endpoint` still bind: sharing an account is fine.
**What a consumer must change:** a single-deployment substrate changes nothing. When you bind a deployment of a shared substrate that is not the stack's own, declare `objectStore.blobContainerPrefix` for that deployment in its `deployments/<d>/secret-inputs.yaml`, and add `--consumed substrate.blob_container_prefix` to its BIND command. xema-deploy refuses an Azure object store with no prefix, so the platform never falls back to a default. A secret-inputs file already bound with the shared prefix keeps that value: the merge never overwrites an owner key. Check each such file and replace the shared prefix by hand. The data already under the shared containers stays there and is not moved.

## v0.24.0 — optional standalone cert-manager (XEMA-5449)

Additive; nothing to change to adopt. A root that leaves the new input unset plans no change, and an existing gateway TLS cert-manager keeps its release (a `moved` block carries state to the new module address; no re-install).
**Stack `stacks/azure/xema-substrate`:** new `install_cert_manager` (bool, default `false`) installs cert-manager with no gateway TLS issuer behind it: CRDs installed, Gateway API support off, no `ClusterIssuer`, no `Gateway`. It lets a substrate with `customer_supplied` certificates, or with `enable_gateway_tls = false`, run a chart that creates cert-manager `Issuer` and `Certificate` objects (the Xema Temporal chart). Exactly one instance: with `enable_gateway_tls` the `gateway-tls` module owns it (installed for an issuer, or for this input) and the option changes nothing when an issuer exists; without it the stack installs it. New output `cert_manager_installed`. Tests: `tests-mock/cert_manager.tftest.hcl`.
**Modules:** new `cluster-addons/cert-manager` holds the one cert-manager definition (chart, pin, values). `cluster-addons/gateway-tls` calls it (its `cert_manager_chart_*`, `cert_manager_namespace` and `cert_manager_service_account_name` now default to `null`, meaning the `cert-manager` module's defaults, same values as before), takes `install_cert_manager` and outputs `cert_manager_installed`. State address `module.gateway_tls[0].helm_release.cert_manager[0]` becomes `module.gateway_tls[0].module.cert_manager[0].helm_release.this`, moved automatically.

## v0.23.0 — externally managed RBAC mode

Additive; nothing to change to adopt. A root that leaves the new input unset plans no change.
**Stack `stacks/azure/xema-substrate`:** new `manage_role_assignments` (bool, default `true`). Set to `false`, the stack creates no `azurerm_role_assignment` at all: not the cluster identity's Network Contributor grants, the registry AcrPull, the DNS-01 DNS Zone Contributor, the vault deployer and reader grants, nor the External Secrets store grants. New output `required_role_assignments`: a list of `{ scope, role_definition_name, principal_id, principal_type }` (`principal_type` is what the resource sets, `null` where it sets none), every grant the enabled modules would make, whatever the input says. An owner of RBAC applies that list elsewhere. A `principal_id` of an identity the stack creates is known only after that identity exists, so grant in a second step. Existing gates (`grant_deployer_secrets_officer`, the empty seed list) still decide whether a grant is listed; the deployer-propagation wait is skipped when no grant is made.
**Modules `providers/azure/cluster`, `providers/azure/container-registry`, `providers/azure/dns`, `providers/azure/secrets-backend`, `cluster-addons/external-secrets`:** the same `manage_role_assignments` input (default `true`), the `required_role_assignments` output and a `role_assignments_created` count. In this mode the identity applying the stack needs no RBAC Administrator role; `assigned_role_names` is for the separate privileged root only. Tests: `tests-mock/role_assignments.tftest.hcl` in each and in the stack.

## v0.22.0 — optional extra cloud-init for the management runner

Additive; nothing to change to adopt. A root that leaves the new input unset plans no change: `custom_data` stays byte-identical.
**Module `providers/azure/management-runner`:** new `extra_cloud_init` (string, default `""`), a cloud-config document merged with the module's own at first boot; lists such as `bootcmd`, `write_files` and `packages` are appended. Setting or changing it changes `custom_data` and replaces the VM. The module now requires the `hashicorp/cloudinit` provider (`>= 2.4.1`); a root running `terraform init` picks it up.

## v0.21.0 — opt-in VNet service endpoints for the key vaults and storage account (HAM-92)

Additive; nothing to change to adopt. A root that leaves the new inputs unset plans no change: the default stays private endpoints.
**Stack `stacks/azure/xema-substrate`:** new `key_vault_network_access` (`"private"` default, or `"service_endpoint"`), new value `"service_endpoint"` for `backing_services_network_access`, and new `service_endpoint_subnet_ids` (list of subnet ids, default `[]`, required when either mode is `service_endpoint`). In `service_endpoint` mode the operator vault, every `secret_store_boundaries` vault and the storage account get no private endpoint and no `privatelink` DNS zone need. Their `public_network_access_enabled` is `true`, because service endpoints are evaluated on the public endpoint. Their network ACL is `default_action = Deny`, bypass `None`, with only `service_endpoint_subnet_ids` admitted. The stack does not manage those subnets: the caller enables the `Microsoft.KeyVault` and `Microsoft.Storage` service endpoints on them (typically the cluster and management subnets) before applying, and runs Terraform from an admitted subnet. The cache (no VNet service endpoint) keeps its private endpoint under `backing_services_network_access = "service_endpoint"`; PostgreSQL (`postgres_network_access`) and the registry are unaffected. Switching an existing deployment destroys the affected private endpoints.
**Modules `providers/azure/secrets-backend` / `providers/azure/object-bucket`:** new `network_acls` / `network_rules` (`{ virtual_network_subnet_ids }`, default `null` = no ACL block). Set, they need `public_network_access_enabled = true` (refused at plan otherwise). Tests: `tests-mock/` in both modules and in the stack (CI now also runs stack `tests-mock/`).

## v0.20.0 — Azure-managed upgrades, ESO identities independent of Kubernetes (XEMA-3782)

Needs a change in a root whose `kubernetes_version` differs from the version in state (see below), or passes `automatic_upgrade_channel = ""`. Otherwise a root plans no change except one new built-in `terraform_data.namespaces_ready` (a state entry only; it touches neither Azure nor Kubernetes). No resource address moves; no state migration.
**Module `providers/azure/cluster`:**
- `kubernetes_version` reaches the cluster as given (a minor alias such as `"1.34"`, or a full version) and is no longer ignored after create, nor is the default pool's `orchestrator_version`: a bump is a real upgrade. State from a previous tag holds the full patch version the old lookup resolved (e.g. `1.34.11`). Before applying, run a plan: if it shows `kubernetes_version` moving from that value to the alias, set the root to the exact version in state (never lower than the live cluster) for this first apply, then move to the alias. Extra node pools are not moved by a minor bump (their version is not set here). The `azurerm_kubernetes_service_versions` lookup is gone.
- `automatic_upgrade_channel` defaults to `null` (Azure's default, no automatic upgrade) and no longer accepts `""`. New: `node_os_upgrade_channel` (`null` = Azure's NodeImage), `maintenance_window_auto_upgrade` and `maintenance_window_node_os` (default `null`, no window). Rules live in the provider-free `providers/azure/cluster-upgrades` submodule, with tests.
- `upgrade_settings` of the default pool and of extra pools is in `ignore_changes`: azurerm reads Azure's 10% default into state and sends nil, so every apply planned a cluster update.
**Module `cluster-addons/external-secrets`:** new `namespaces_ready` (any, default `null`). Only the `helm_release.secret_store` releases wait for it; the identities, federated credentials and role assignments depend on nothing in Kubernetes. **Stack `stacks/azure/xema-substrate`:** the module-level `depends_on = [module.workload_namespaces]` is replaced by `namespaces_ready`; new `cluster_automatic_upgrade_channel`, `cluster_node_os_upgrade_channel`, `cluster_maintenance_window_auto_upgrade`, `cluster_maintenance_window_node_os`.
**Module `providers/azure/secrets-backend`:** `soft_delete_retention_days` defaults to `null` (Azure's 90 days) for new vaults; an existing vault keeps its value (the field is in `ignore_changes`, since Azure cannot update it).

## v0.19.0 — private DNS for AKS on custom-DNS networks (HAM-5)

Additive; nothing to change to adopt. A root that leaves the new inputs unset plans no change.
**Module `providers/azure/cluster`:** new `private_dns_zone_id` (null, `"System"`, `"None"` or a private DNS zone resource id; default null keeps the AKS default). `"None"` needs `private_cluster_enabled` and `private_cluster_public_fqdn_enabled`: the nodes then use the API's public name, whose public record holds the private IP. A network on custom DNS otherwise fails node bootstrap with `VMExtensionError_K8SAPIServerDNSLookupFail` (NXDOMAIN for `<name>.privatelink.<region>.azmk8s.io`), even with the public FQDN enabled. The rules are in the provider-free `providers/azure/private-dns-zone` helper, with tests.
**Stack `stacks/azure/xema-substrate`:** `cluster_private` gains `private_dns_zone` (optional string), passed to `private_dns_zone_id`.
**Module `cluster-addons/coredns-custom` (new), stack `cluster_dns_forward_zones`:** a list of DNS zones (default `[]`, creates nothing). A `coredns-custom` ConfigMap in `kube-system` gives CoreDNS one server block per zone, forwarding to Azure DNS (`168.63.129.16`), so pods resolve private endpoints (`privatelink.vaultcore.azure.net`, `privatelink.postgres.database.azure.com`, `privatelink.blob.core.windows.net`) when the network's own DNS cannot. Each zone must be linked to the cluster's network. Rendering and zone rules are in the provider-free `server-blocks` submodule, with tests.

## v0.18.0 — overridable chart and image sources for offline registries (HAM-80)

Additive; nothing to change to adopt. A root that leaves the new inputs unset plans no change: the defaults are the repositories and versions that were hard-coded, and no values are added.
**Module `cluster-addons/external-secrets`:** `chart_repository` (default `https://charts.external-secrets.io`) and `images` (map keyed `controller`, `webhook`, `cert_controller` of `{ repository, tag, digest }`, default `{}`).
**Module `cluster-addons/gateway-tls`:** `ngf_chart_repository` (default `oci://ghcr.io/nginx/charts`), `ngf_images` (keys `controller`, `nginx`), `cert_manager_chart_repository` (default `https://charts.jetstack.io`), `cert_manager_images` (keys `controller`, `webhook`, `cainjector`, `acmesolver`, `startupapicheck`).
The chart repository may be an `oci://` path. Every image entry needs a `sha256:<64 hex>` digest and a tag: a tags-only override is refused at plan. cert-manager renders the chart's `digest` key; External Secrets and NGINX Gateway Fabric have no digest key, so the module sets the tag value to `<tag>@<digest>` (the charts render `repository:tag`).
**Stack `stacks/azure/xema-substrate`:** pass-through `external_secrets_*`, `ngf_*` and `cert_manager_*` (`chart_repository`, `chart_version`, `images`); null/empty keeps the module defaults. The chart-version inputs (`chart_version`, `ngf_chart_version`, `cert_manager_chart_version`) are now `nullable = false`: an explicit `null` means the pinned default, not the latest chart. The image rules and the values they render to live in provider-free `images-plan` submodules with tests. `rwx-storage` is unchanged (its chart is caller-chosen; use `chart_values`).

## Unreleased — private CA trust on AKS nodes (Azure)

Additive; nothing to change to adopt. A root that leaves the new inputs unset plans no change. The `azurerm >= 5.0` floor is unchanged, because 5.0.0 already has the field.
**Module `providers/azure/cluster`:** new `custom_ca_trust_certificates = list(string)`, default `[]`. It holds PEM CA certificates, which are added to every
Linux node's OS trust store through AKS custom CA trust (`custom_ca_trust_certificates_base64`). Pods do not see them. Each entry holds one certificate, and the list holds at most 10.
Changing the set replaces every node, one at a time. The node-pool `custom_ca_trust_enabled` flag is not used: AKS retired it, and azurerm 5.x removed it.
Refused at plan (provider-free, `providers/azure/node-ca-trust/tests`): more than 10 certificates, more than 35000 bytes of PEM content in total, or an entry that is not
exactly one LF-terminated PEM certificate (a bundle, a key, CRLF).
**Security:** A CA in the node OS trust store is trusted for every TLS name the node reaches: container registries, public image hosts, and the control plane through the kubelet. Whoever holds its private key can intercept any of that traffic on every node. Use a CA created only for this purpose and name-constrained to what the nodes must trust: X.509 `nameConstraints` with a permitted DNS subtree, or an IP range, that covers only the private registry or endpoint.
The 35 KB limit is the one AKS documents for the PEM certificate content (https://learn.microsoft.com/azure/aks/custom-certificate-authority), counted as 35000 bytes with entries joined by a blank line.
**Stack `stacks/azure/xema-substrate`:** pass-through input `cluster_custom_ca_trust_certificates`, default `[]`.

## Unreleased — identity-api owns all realm policy; identity-realm keeps only the shell (BREAKING for module consumers)

BREAKING, no shim. `modules/identity-realm` keeps only the realm shell (`realm_name`, `enabled`, `display_name`) and its
clients/roles/mappers. The inputs `access_token_lifespan`, `login_with_email_allowed`, `registration_allowed`, `reset_password_allowed`,
`ssl_required`, `sso_session_idle_timeout` and `sso_session_max_lifespan` are removed, and the `keycloak_realm` ignores those attributes (`lifecycle.ignore_changes`). identity-api is the single owner of realm policy: it
reconciles seven settings at boot, holding the realm at the default when a key is unset: `accessTokenLifespanSeconds` (default 300), `loginWithEmailAllowed` (true), `registrationAllowed` (false), `resetPasswordAllowed` (true), `sslRequired` (`external`), `ssoSessionIdleTimeoutSeconds` (1800) and `ssoSessionMaxLifespanSeconds` (36000). They are set in identity-api's configuration at `REALM_POLICIES.<realm>.realmSettings.<key>`. The values are integer seconds, not Go durations (`5m` is `300`). Minimum version: the first identity-api release that contains develop commit c31d929e. The pass-through
variable `realm_access_token_lifespan` is removed from `stacks/digitalocean/xema-substrate`, `stacks/azure/xema-substrate` and
`examples/customer`. A consumer root must delete `realm_access_token_lifespan` (and any of the removed inputs passed to the module) from its `main.tf` and tfvars, and set the values in identity-api's configuration
instead. Terraform no longer plans a change for any of these settings.

## Unreleased — one Gateway, many hosts and apex domains, a certificate per listener (BREAKING)

BREAKING, no shim. **Module `cluster-addons/gateway-tls`:** `gateway_hostname` and `gateway_tls_secret_name` are gone; the new
`listeners = map(object({ hostname, certificate_mode, secret_name = optional }))` declares one HTTPS listener per hostname, keyed by
listener name (the HTTPRoute `sectionName`), each with its own certificate. `certificate_mode` is `managed` (the module renders a
cert-manager `Certificate` from the ClusterIssuer into `<gateway_name>-<key>-tls`; `secret_name` refused) or `customer_supplied`
(`secret_name` required: the customer's `kubernetes.io/tls` Secret in `gateway_namespace`; nothing issued). The Gateway no longer
carries `cert-manager.io/cluster-issuer` (the gateway-shim issues nothing); the port-80 listener has no hostname and serves every
host. cert-manager and the ACME ClusterIssuer are installed only when something is issued (a managed listener, or a
customer-managed Gateway): `acme_email` and `tls_solver` default to `null`, are required exactly then and refused otherwise, and the
output `cluster_issuer_name` is `null` without an issuer. Refused at plan (provider-free, `gateway-tls/tls-plan/tests`): duplicate hostnames, a customer_supplied listener without a
valid secret, a managed one with one, an unknown mode, a managed wildcard with `http01`, a managed hostname outside the
`dns01-azure` zone, a customer Secret equal to a managed one, the reserved name `http`, more than 63 listeners. `customer_gateway`'s
`https_section_name` is `https_section_names` (a set; each a DNS-1123 label other than `http`, the rule listener keys follow). `dns01_azure.hosted_zone_name` is `hosted_zone_names` (a set): one DNS-01 solver per zone, selected by `dnsZones`, so each apex issues from its own zone. Output `gateway_parent_ref` is `gateway_parent_refs` (keyed by listener).
**Stack `stacks/azure/xema-substrate` / `examples/azure`:** `gateway_hostname` is `gateway_listeners` (same shape as `listeners`);
output `gateway_parent_ref` is `gateway_parent_refs`; `substrate.gateway.parent_ref` is `substrate.gateway.parent_refs`. `acme_email` and `tls_solver`
default to `null` (were `""` and `"http01"`): a root with a managed listener sets both; one with only customer_supplied listeners sets neither. A root that
set `gateway_hostname = "h"` sets `gateway_listeners = { <name> = { hostname = "h", certificate_mode = "managed" } }` and takes its
deployment's `gateway.parentRef` from `parent_refs["<name>"]` (`tooling/bind` prints the block for a named listener).

**Upgrading an existing `enable_gateway_tls` install** (nginx-gateway-fabric), in this order:

1. **Remove the old Certificate and Secret first, by hand.** The previous listener certificate was a `Certificate` named
   `gateway_tls_secret_name` (default `gateway-tls`) in `gateway_namespace`, created by cert-manager's gateway-shim from the
   Gateway's annotation — not by Terraform or Helm, so no plan destroys it. Removing the annotation does not delete it either (the
   shim only acts on annotated Gateways, and the Certificate is owned by the Gateway, which is kept), so it would keep renewing
   into that Secret — including over a customer_supplied Secret of the same name. Before applying, run
   `kubectl -n <gateway_namespace> delete certificate <gateway_tls_secret_name>` and then
   `kubectl -n <gateway_namespace> delete secret <gateway_tls_secret_name>`.
2. **Plan a window: HTTPS is down until ACME issues.** A managed listener's Secret is now `<gateway_name>-<key>-tls`, a new and empty
   Secret, so its host serves no valid certificate until cert-manager issues it (minutes with a healthy solver). A customer_supplied
   listener has no gap if its Secret exists in `gateway_namespace` before the apply.
3. **Keep the listener key `https`, or move the routes.** HTTPRoutes attached with `sectionName: https` detach unless the listener
   that serves their host keeps the key `https` (`gateway_listeners = { https = { hostname = "<old gateway_hostname>",
   certificate_mode = "managed" } }` keeps them attached). Any other key: update each deployment's `gateway.parentRef.sectionName`
   to it in the same window.

## Unreleased — bind classifies the substrate's kubelet/registry fields; root-local outputs declared by the root

No input or resource change; nothing to adopt except the BIND tool. `tooling/bind` now classifies `substrate.kubelet_identity_object_id`,
`substrate.container_registry_login_server`, `substrate.container_registry_id` (and the same top-level outputs) as not-a-binding, so a
root on `stacks/azure/xema-substrate` v0.16.0 no longer gets "unknown stack output(s)" for them. A consumer root's own outputs are
declared not-a-binding with a root output `xema_bind_root_local_outputs = ["name", ...]` (see `tooling/bind/README.md`), no edit to the
vendored table; names colliding with a stack output are refused. A test now fails here if any stack output or `substrate` field lacks a
disposition.

## v0.16.0 — a Key Vault per secret trust boundary, an operator vault, one identity per boundary namespace (BREAKING)

BREAKING, no shim; measured from v0.15.0.

**Stack `stacks/azure/xema-substrate`.** The single `secret_stores`-serving vault and its "at most one entry" limit are gone. New
input `secret_store_boundaries = map(object({ namespaces, vault_name = optional }))`, keyed by boundary name: for EACH boundary the
stack creates its own Key Vault (RBAC, purge protection on, public access off), its private endpoint in the foundation's
private-endpoint subnet and `vault` private DNS zone, and passes `{ namespaces, key_vault_id, vault_uri }` to
`cluster-addons/external-secrets`. Vault names derive as `<deployment_name>-<boundary>-kv`; a derived name outside 3-24
letters/digits/single hyphens (starting with a letter) is refused, never truncated: set that boundary's `vault_name`. The provider-free
`modules/providers/azure/vault-names` validates names and refuses duplicates, including a boundary equal to the operator vault.
Every boundary namespace must be in `workload_namespaces` (refused at plan, provider-free check in `external-secrets/boundaries`;
skipped when `enable_workload_namespaces = false`), and the add-on now waits for the namespaces, so a first apply on a fresh
cluster no longer fails with "namespace not found". New output `secret_store_name`, `secret_stores`; removed input `secret_stores`.

**Operator vault.** The remaining stack vault is the OPERATOR vault (break-glass/infra secrets, never projected into the cluster):
it holds `key_vault_secrets` and the created Postgres admin password, has no identity or SecretStore and is never given to the
add-on. Seeding it now waits for its private endpoint (explicit dependency). Renamed: input `key_vault_name` -> `operator_vault_name`;
outputs `key_vault_name`/`key_vault_id`/`key_vault_uri` -> `operator_vault_name`/`operator_vault_id`/`operator_vault_uri`;
`substrate.key_vault_*` -> `substrate.operator_vault_*`; `substrate.external_secrets_client_id` and
`substrate.cluster_secret_store_name` -> `substrate.secret_stores` and `substrate.secret_store_name`.

**Add-on `cluster-addons/external-secrets`.** No more cluster-wide `ClusterSecretStore/platform` (one vault, one identity, every
namespace). It takes `secret_stores = map(object({ namespaces, key_vault_id, vault_uri }))` keyed by boundary and creates, per
(boundary, namespace), ONE user-assigned managed identity `<deployment_name>-eso-<boundary>-<namespace>` (Azure refuses concurrent
federated-credential writes on one identity and caps 20 per identity) with a single federated credential for
`system:serviceaccount:<namespace>:secret-store`, `Key Vault Secrets User` on ONLY that boundary's vault, and a namespaced
`SecretStore` in the namespace using that identity. An identity name outside Azure's 3-128 limit or allowed characters is refused,
never truncated. No two boundaries may share a namespace or a vault. Required new inputs: `region`, `resource_group_name`,
`oidc_issuer_url`; removed: `cluster_secret_store_name`, `secret_store_backend`, `azure_key_vault_store`, `service_account_name`;
output `cluster_secret_store_name` -> `secret_store_name`. `modules/assigned-roles` gains an `external-secrets` entry (gated by
`enable_secrets_backend`; `Key Vault Secrets User`). `examples/azure` follows.

**Migration.**
- After the upgrade the old vault is the OPERATOR vault: unreadable by any cluster identity. ExternalSecrets stop syncing until the
  boundary vaults are seeded (by the consumer) and manifests switch to `secretStoreRef: { kind: SecretStore, name: platform }`.
- Purge protection is now ALWAYS on (it was prod-only). Enabling it on an existing dev vault is IRREVERSIBLE.
- Renaming a boundary destroys that boundary's vault (soft-deleted for 7 days; recreating the same name recovers the old secrets).
- A root with `backing_services_network_access = "public"` and no `network` now fails plan: the vaults are always private and need
  the foundation's `network` and `vault` private link zone.
- A `moved` block (`module.private_endpoint["vault"]` -> `module.operator_vault_private_endpoint[0]`) keeps a running operator vault's private endpoint instead of recreating it; drop it at v0.17.

### Also in this release: Azure substrate stack passes `network_policy_engine` through

No consumer change is required (patch-level). `stacks/azure/xema-substrate` gains `cluster_network_policy_engine`
(`"cilium"` default | `"calico"`), passed to `modules/providers/azure/cluster` as `network_policy_engine`, so a stack consumer
can select Calico. The closed list is validated by the cluster module's `network-policy-engine` submodule (an invalid value is
refused at plan). The default is unchanged. Changing it on an existing cluster recreates the cluster.

## v0.15.0 — AKS enforces NetworkPolicy by default

No consumer change is required to adopt it, but a consumer with an EXISTING AKS cluster gets a plan that RECREATES it: the
cluster now sets `network_data_plane = "cilium"` and `network_policy = "cilium"` (Azure CNI overlay with the Cilium
dataplane), because AKS with no policy engine silently ignored every NetworkPolicy. `modules/providers/azure/cluster` gains
`network_policy_engine` (`"cilium"` default | `"calico"`; no `"none"`). Land it before the first apply of a
new cluster; on a live one, choose a maintenance window.

## v0.14.5 — container registry sets the AzureServices network bypass explicitly

No consumer change is required. `modules/providers/azure/container-registry` now sets `network_rule_bypass_option =
"AzureServices"` instead of relying on the azurerm default (the value is unchanged, so no plan diff). `az acr import` into
the network-restricted registry works only with this bypass, and it is how a customer installation receives Xema images, the
engine image and the edition by exact digest.

## v0.14.3 — optional Postgres provisioner role (Azure substrate); BIND skips absent custody

No consumer change is required. `stacks/azure/xema-substrate` gains `postgres_provisioner_role` (`"enabled"` | `"disabled"`,
default `"enabled"`, i.e. today's behaviour). `"disabled"` skips the second `<deployment>_provisioner` role (CREATEDB), for a
consumer such as a Temporal server's database that never provisions databases at runtime: only the app role is created and
granted, the role is absent from the `postgres_roles` and `postgres_role_passwords` outputs, and
`substrate.postgres_provisioner_role` is `null`. In `tooling/bind/bind-outputs.mjs`, a deployment with no entry in
`custody_vault_urls` / `custody_broker_client_ids` is now skipped for that row (omitted loudly) instead of refused, so a root
with no custody (e.g. example-shared) binds; a non-map, a sensitive output or a malformed entry is still refused.

## v0.14.2 — BIND binds per-deployment credential custody

No consumer change is required. `tooling/bind/bind-outputs.mjs` classifies `custody_vault_urls` and
`custody_broker_client_ids` (maps keyed by deployment name: the custody vault endpoint URL and the workload-identity
client id the credential broker runs as) into secret-inputs `credentialCustody.vaultUrl` / `credentialCustody.brokerClientId`,
selecting the entry by `--deployment <name>` (default: the root's `deployment_name` output). Absent or null maps are omitted
loudly. `deployment_name` is classified `ignore`: it is a key, not a binding.

## v0.14.1 — `vm_id` output on the management runner (Azure)

No consumer change is required. `providers/azure/management-runner` gains the `vm_id` output (resource id of the
runner VM), and `stacks/azure/xema-foundation` includes it as `vm_id` in its `management_runner` output object.

## v0.14.0 — management runner denies VNet-wide inbound (Azure)

Behaviour change. `providers/azure/management-runner` now always adds an inbound DenyAll NSG rule (priority 4096)
above Azure's default `AllowVnetInBound`, and keeps only `AzureLoadBalancer` (110) and the `allowed_ssh_cidrs` SSH
rule (100) as allows. Inbound from the VNet and any routed customer network is denied by default, so add
`allowed_ssh_cidrs` for any SSH you need (including from inside the network). There is no input to disable it. The
module gains outputs `network_security_group_id` and `network_security_group_name` for attaching further rules
(use priorities 120-4095). Applying updates the NSG in place.

## v0.13.1 — `key_vault_id` output (Azure substrate)

No consumer change is required. `stacks/azure/xema-substrate` gains the `key_vault_id` output (`null` when
`enable_secrets_backend = false`). Reference the vault by it instead of constructing the id from `key_vault_name`:
the output carries a real dependency on vault creation, which a name-built id lacked and raced on a fresh apply.

## v0.13.0 — optional node pool OS disk (Azure)

No consumer change is required: the new inputs are optional and unset (`null`) keeps today's behaviour.

- `providers/azure/cluster`: optional `os_disk_size_gb` and `os_disk_type` ("Managed" or "Ephemeral") on every
  node pool, system and user. `Ephemeral` requires `os_disk_size_gb` (the disk must fit the VM cache); other
  values fail validation. Changing either on an existing pool replaces it.
- `stacks/azure/xema-substrate` (`node_pools[*].os_disk_size_gb`, `os_disk_type`) passes them through. Module
  README refs read `?ref=v0.13.0`.

## v0.12.1 — optional `postgres_zone` (Azure substrate)

No consumer change is required: the new input is optional and unset (`null`) keeps today's regional placement.

- `stacks/azure/xema-substrate`: optional `postgres_zone` ("1", "2" or "3"; `null` by default), passed to
  `providers/azure/managed-postgres` as `zone`. Set it before the first apply: changing it later replaces
  the server. Other values fail validation. Module README refs read `?ref=v0.12.1`.

## v0.12.0 — zone pinning (Azure) and the last `_v1` kubernetes moves

No consumer change is required: every new input is optional and unset keeps Azure's own zone choice,
so configuration only tightens. Pin a zone when the subscription marks one `NotAvailableForSubscription`
for a VM family (the resource SKUs API shows it).

- `providers/azure/management-runner`: optional `zone` ("1", "2" or "3"; empty by default).
- `providers/azure/cluster`: optional `zones` on every node pool, system and user (each "1", "2" or "3";
  unset by default). Changing `zones` on an existing pool replaces it.
- `stacks/azure/xema-foundation` (`management_runner.zone`) and `stacks/azure/xema-substrate`
  (`node_pools[*].zones`) pass them through. Values outside 1|2|3 fail validation.
- `cluster-addons/rwx-storage`, `secrets`, `workload-namespaces` and `shared-templates-volume` move to
  `kubernetes_storage_class_v1`, `_secret_v1`, `_namespace_v1`, `_persistent_volume_v1` and
  `_persistent_volume_claim_v1`. `moved {}` blocks migrate state with no destroy and no state surgery;
  `tofu validate` is free of deprecation warnings. Imports (module READMEs, `docs/import-runbook.md`) now
  name the `_v1` addresses, and module README refs read `?ref=v0.12.0`.

## Unreleased — `assigned_role_names`: the stack publishes the roles it assigns

A bootstrap no longer hand-copies the role list into its RBAC-Administrator ABAC condition (v0.10.0's
registry module assigned `AcrPull` and no copy had it). New `modules/assigned-roles` (no providers, no
resources) returns a static, sorted, de-duplicated `assigned_role_names` from `enable_cluster`,
`enable_container_registry`, `enable_dns`, `enable_secrets_backend`; the azure substrate stack outputs the
same list. The cluster, container-registry, dns and secrets-backend modules each output
`assigned_role_names`. CI (`tooling/check-assigned-roles.mjs`, `tofu test`) fails when any
`role_definition_name` is missing from the list. A bootstrap should derive its ABAC condition from
the module (modules/assigned-roles/README.md) and drop its copy.

## Unreleased — deployer-identity on the `_v1` kubernetes resources

No consumer change: `moved {}` blocks migrate existing state (`kubernetes_namespace`,
`_service_account`, `_secret`, `_role`, `_role_binding`, `_cluster_role`, `_cluster_role_binding` to
their `_v1` forms, and the `kube-system` data source) with no destroy, and `tofu validate` is free
of deprecation warnings. Imports now name the `_v1` addresses.

## Unreleased — optional container registry and the kubelet identity (Azure)

Adopting it needs nothing of a consumer root except one thing: the foundation's
`private_link_services` default now includes `acr`, so a re-plan of the foundation adds the
`privatelink.azurecr.io` zone and its VNet link (a root that sets the list itself must add `acr`
before enabling the registry). Everything else defaults to the previous behaviour.

- `stacks/azure/xema-substrate`: `enable_container_registry` (default `false`) and
  `container_registry_name` create a Premium, admin-off, public-endpoint-off registry
  (`modules/providers/azure/container-registry`) behind a private endpoint, with `AcrPull` for the
  kubelet identity. New outputs `container_registry_login_server`, `container_registry_id`,
  `kubelet_identity_object_id`, and the same three keys in `substrate`. The CI identity that pushes
  images is not created: grant `AcrPush` to your own CI principal.
- `providers/azure/network` and `providers/azure/private-endpoint`: `acr` joins the closed service set.

## Unreleased — settable PostgreSQL extensions (Azure)

No consumer change: the new input defaults to the previous behaviour. `managed-postgres`
gains `extensions` (`list(string)`, default `[]`, entries `^[a-z][a-z0-9_]*$`); non-empty
writes the `azure.extensions` server parameter as the sorted, distinct, comma-joined list,
empty creates no parameter. `stacks/azure/xema-substrate` threads it as `postgres_extensions`.

## Unreleased — Gateway API replaces ingress-nginx (BREAKING)

**Breaking, no compatibility alias.** `cluster-addons/ingress-tls` is deleted; its
replacement is `cluster-addons/gateway-tls`. A consumer root on the previous tag must:

- Swap the module source `.../cluster-addons/ingress-tls` for `.../cluster-addons/gateway-tls`.
  Gone: `ingress_nginx_*`, `ingress_class_name`, `ingress_default_class`, `ingress_replica_count`,
  `ingress_service_annotations`, `ingress_load_balancer_ip`, and the outputs
  `ingress_service_name`, `ingress_namespace`, `ingress_class_name`. New: `gateway_implementation`
  (`nginx-gateway-fabric` | `customer-managed`), `customer_gateway`, `gateway_hostname`,
  `route_namespaces`, `gateway_infrastructure_annotations`, `data_plane_*`, `ngf_*`, and
  `max_request_body_mib` (default 256, the `ClientSettingsPolicy` body ceiling); output
  `gateway_parent_ref` (`{ name, namespace, section_name }`). Pinned: Gateway API CRDs v1.6.1
  (standard channel, vendored), NGINX Gateway Fabric chart 2.7.2, cert-manager v1.21.2 with
  `enableGatewayAPI`. The HTTP-01 solver is now a Gateway `HTTPRoute`; `dns01-azure` is unchanged.
- In `stacks/azure/xema-substrate` and `examples/azure`: `enable_ingress_tls` is `enable_gateway_tls`,
  `ingress_service_annotations` is `gateway_infrastructure_annotations`, `ingress_load_balancer_ip`
  is `gateway_load_balancer_ip`; `gateway_hostname` is required with `nginx-gateway-fabric` and
  `workload_namespaces` become the namespaces whose `HTTPRoute`s may attach. New output
  `gateway_parent_ref`. The `substrate.ingress` key is `substrate.gateway`
  (`{ parent_ref, cluster_issuer_name }`); the DigitalOcean stack's is `null`.
- `tooling/bind/bind-outputs.mjs` reports `substrate.gateway` as an operator step (the
  `gateway.parentRef` block for `deployments/<d>/values.yaml`); it is never written to
  `secret-inputs.yaml`.

## Unreleased — Azure modules can live inside an existing landing zone

No consumer change: every new input defaults to the previous behaviour. Proven by
planning the same greenfield root (network, cluster, Postgres, management runner)
over the previous and the new modules: 24 resources (a private endpoint included), identical attributes; the only
address that moves is the runner's public IP (`azurerm_public_ip.this` ->
`this[0]`), carried by a `moved` block.

What a root composing the primitives inside an enterprise landing zone (a network,
routing and DNS owned by someone else) can now say:

- `providers/azure/cluster`
  - `outbound_type` — AKS's own egress setting. `userDefinedRouting` creates no
    AKS egress; the node subnet's existing route (e.g. `0.0.0.0/0` to a firewall)
    decides. Requires `route_table_id`, on which the cluster identity is granted
    Network Contributor — a permission, never ownership of the route table.
  - `private_cluster_enabled` / `private_cluster_public_fqdn_enabled` — API only on
    a private address; optionally published under a public DNS name so resolvers
    that cannot see Azure private zones (a VNet on custom DNS) still reach it.
  - `entra_rbac` — Microsoft Entra ID authentication with Azure RBAC, local
    (certificate) accounts off by default when set.
- `providers/azure/managed-postgres` — `private_dns_zone_id`: consume an existing
  private DNS zone instead of creating and linking one.
- `providers/azure/managed-postgres` — `network_access = "private_endpoint"`: no
  public access and no VNet injection, reached through a private endpoint in a
  subnet that needs no delegation (a customer-owned subnet stays untouched).
- `providers/azure/private-endpoint` — service `postgres` (`postgresqlServer`), and
  `register_dns_record` (default true): false leaves the endpoint's A record to the
  network's owner, e.g. a landing zone that registers private endpoints in its
  central zones by policy. `providers/azure/network` accepts `postgres` in
  `private_link_services` (`privatelink.postgres.database.azure.com`).
- `providers/azure/management-runner` — `public_ip_enabled` (default true) and an
  optional `allowed_ssh_cidrs`: a private-only VM on a network whose default route
  goes to a firewall, where a public IP would answer asymmetrically.

Every primitive already accepted an existing `resource_group_name`.

- `providers/azure/state-bucket` — `shared_access_key_enabled` (default true): false
  leaves Entra ID as the only way to the state (backends set `use_azuread_auth`).
- Role assignments to the modules' own managed identities (cluster network and route
  table, the key-vault reader, the DNS-01 identity) declare `principal_type =
  "ServicePrincipal"`, so a deployer whose role-assignment right is limited to
  service principals (an ABAC condition) can make them.
- **Behaviour change:** `providers/azure/secrets-backend` grants the Terraform
  principal Key Vault Secrets Officer only when there are secrets to seed
  (`secret_names` non-empty) — the purpose its own description states; its
  propagation wait was already gated that way. A root seeding nothing no longer
  leaves a standing data-plane role behind.
- **`cluster-addons/external-secrets` (new), split out of `cluster-addons/ingress-tls`.**
  The External Secrets Operator and its `ClusterSecretStore` are their own add-on:
  workloads need their secrets whatever serves inbound traffic — an ingress
  controller from this module set, a cloud provider's managed one, or none yet.
  `ingress-tls` keeps ingress-nginx, cert-manager and the `ClusterIssuer`, and loses
  `external_secrets_*`, `secret_store_backend`, `azure_key_vault_store`,
  `cluster_secret_store_name` and that output. The Azure stack installs the new
  add-on whenever `enable_secrets_backend` is set — **behaviour change:** no longer
  only together with `enable_ingress_tls`. Its outputs are unchanged.
- `stacks/azure/xema-substrate` passes all of it through, each input defaulting to
  today's behaviour (the stack's cloud phase planned before and after: 38
  resources, identical attributes):
  - `resource_group_name` — ONE existing resource group for everything the stack
    creates (a landing zone that grants a deployment exactly one);
  - `cluster_outbound_type`, `cluster_private` (`public_fqdn`), `cluster_entra_rbac`,
    `cluster_address_ranges` (service/DNS/pod ranges — on a landing zone they must
    avoid the corporate address plan; the module defaults sit in `10.100.0.0/16`);
  - `network.route_table_id` (optional) — the route table `userDefinedRouting` uses;
  - `postgres_network_access = "private_endpoint"` — the stack composes the
    server's private endpoint beside the others, in `network.private_dns_zone_ids["postgres"]`.
  - With `cluster_entra_rbac.local_account_disabled`, the stack's kubernetes/helm
    providers authenticate through `kubelogin` with the caller's Azure CLI identity;
    kubelogin must be on PATH where the stack runs.

## v0.7.1 — bind fixtures use the reserved placeholder shape

No consumer change: `tooling/bind/fixtures/*.json` only. The recorded
`kube_system_namespace_uid` sample was `11111111-2222-3333-4444-555555555555`,
the one GUID in these fixtures outside their own placeholder convention
(`xxxxxxxx-0000-4000-8000-xxxxxxxxxxxx`, used by every other id beside it). A
consumer that vendors this tree and sweeps it for committed identifiers cannot
tell that value from a real one; it is now `11111111-0000-4000-8000-555555555555`.
`bind-outputs.test.mjs`: 20/20.

## v0.7.0 — the first RELEASE with artifacts

v0.7.0 carries the two sections below (`azure-private-foundation` and
`postgres-tenancy`), and it is the first tag published as a release: the whole
tree as a deterministic archive, `MANIFEST.sha256` (every file's sha256) and
`SHA256SUMS` (`tooling/release/build-release.sh`, run by
`.github/workflows/release.yml` on every `v*` tag).

**How a consumer should take a release from now on:** pin the MANIFEST's digest
as the release's identity (it is the same wherever the release is rebuilt) and
the published archive's digest to verify its download, in its own lock, keep the artifacts in storage it controls
(its own registry, its own storage, or unpacked in its own repository), and
verify an unpacked tree with `sha256sum -c MANIFEST.sha256`. A deployment
consuming a release that way plans and applies without this repository, this
organisation or GitHub. A `?ref=` git source still works, and is a dependency on
this repository at every `init`.

### `azure-private-foundation` (BREAKING for Azure roots)

**Every Azure backing service can be private, and the network moves into a
foundation that is applied first.** PostgreSQL was already VNet-private; the
cache, the storage account and the key vault now are too
(`backing_services_network_access = "private"`, the default), each behind a
private endpoint. There is no VPN: a **management runner** — one small VM in the
VNet, SSH keys only, inbound SSH from an allowlist — is where the substrate's
data-plane resources are applied from, and the Kubernetes API stays public,
narrowed by `cluster_authorized_ip_ranges`.

New:
- `modules/providers/azure/network` — VNet, subnets `aks` / `postgres` /
  `private-endpoints` / `management`, one private DNS zone per private-link
  service (`blob | redis | vault`), linked to the VNet.
- `modules/providers/azure/private-endpoint` — one endpoint for one service,
  registered into its private DNS zone.
- `modules/providers/azure/management-runner` — the runner VM.
- `stacks/azure/xema-foundation` — resource group + network + runner. Its
  `network` output is the substrate's `network` input, unchanged.
- `modules/providers/azure/cache` gains an `id` output (the endpoint's target).

What an Azure consumer root on the previous tag must change:

```hcl
# NEW root, applied FIRST (from anywhere):
module "foundation" {
  source = "github.com/xema-dev/xema-infra-terraform//stacks/azure/xema-foundation?ref=vX.Y.Z"

  deployment_name = "acme-prod"
  region          = "germanywestcentral"
  management_runner = {
    ssh_public_keys   = ["ssh-ed25519 AAAA..."]
    allowed_ssh_cidrs = ["203.0.113.10/32"]
  }
}

# The substrate root, applied FROM THE RUNNER:
module "substrate" {
  # ...
  network                      = <the foundation's `network` output>
  cluster_authorized_ip_ranges = [<your IPs>, <the runner's public_ip_address>]
  # backing_services_network_access = "public" keeps the old reachability
}
```

- **Removed** from `stacks/azure/xema-substrate`: `existing_vnet_id`,
  `existing_delegated_subnet_id` — both are `network` now, in every mode.
- **Removed** from `modules/providers/azure/cluster`: `vnet_address_space`,
  `aks_subnet_prefix`, `postgres_subnet_prefix` (the network module owns them)
  and the `vpc_id` / `delegated_subnet_id` outputs. **Added, required:**
  `vnet_id`, `node_subnet_id`.
- The cluster's resource group now defaults to the network's (the foundation's).
- **State:** a root that already applied the old cluster module holds a VNet and
  two subnets under `module.cluster`; adopting this means `moved` blocks to the
  foundation's addresses or a fresh environment. Measured 2026-09-26: the live
  roots (xema-deploy `terraform/live/xema-prod` on the DigitalOcean stack at
  `v0.5.0`, `cloudflare-edge` at a pinned sha) use no Azure module, and no Azure
  root has been applied, so nothing live is affected.

### `postgres-tenancy`

**`CREATE EXTENSION` stops being a shell on the box.** A new module does
databases, login roles, grants and extensions INSIDE a PostgreSQL server the
module does not own — the counterpart to `providers/<cloud>/managed-postgres`,
which does the same through a cloud control plane for a server it created.

Nothing existing changes: it is additive, and no stack consumes it (the Azure
and DigitalOcean stacks keep doing their own tenancy through their control
planes, with their own state addresses). A consumer whose server is a box's
Postgres, or a Flexible Server another team owns, calls it from its root:

```hcl
module "tenancy" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/postgres-tenancy?ref=vX.Y.Z"

  databases       = ["acme_biomes", "acme_openfga"]
  roles           = ["acme_app"]
  database_owners = { acme_biomes = "acme_app", acme_openfga = "acme_app" }
  connect_grants  = { acme_app = ["acme_biomes", "acme_openfga"] }
  extensions      = { acme_biomes = ["vector", "pg_trgm"] }
}
```

`vector` is not a trusted extension, so a database owner cannot create it and
an application's own migration cannot either — which is why it was being
created with a shell on the host. A server that refuses fails the apply naming
the extension, deliberately: an application booting against a database missing
its extension fails later and further away.

A role granted a database it OWNS receives `CONNECT, TEMPORARY, CREATE`; any
other role receives `CONNECT`. The provider's grant is declarative, so an owner
granted CONNECT alone LOSES CREATE and TEMPORARY — proven against PostgreSQL
18.6 by applying this module and the bootstrap SQL it replaces to two identical
servers and diffing the catalogs: the SQL leaves `<role>=CTc/<role>`, the
CONNECT-only form left `<role>=c/<role>`.

Role passwords are GENERATED and exposed through `role_passwords` (sensitive);
a password supplied as an input has been written somewhere before it reaches
state. Every object is importable, so a server whose databases were created by
a hand-run SQL file adopts without recreating anything — note that an import
does not read a password back, so the first apply after one is a rotation.

## UNRELEASED — `cluster-addons/deployer-identity`

**The RBAC bootstrap stops being a hand step.** A deployment's namespaces, the
least-privileged ServiceAccount its pipeline deploys as, that account's token
and the cluster-identity facts a deploy verifies before it writes are now a
module, applied by the same run that creates the cluster. What used to be
`kubectl apply -f bootstrap/00-namespaces-and-deployer-rbac.yaml` with a
cluster-admin kubeconfig on somebody's laptop — once per deployment, re-applied
from a runbook whenever a grant changed — is a flag and one declared namespace.

### To adopt

Nothing changes for a consumer that does not opt in: `enable_deployer_identity`
defaults to **false**, so `init -upgrade` on this version creates no
ServiceAccount and no token.

```hcl
enable_deployer_identity       = true
deployer_namespace             = "acme-prod"          # what the deployment DECLARES
deployer_additional_namespaces = ["acme-prod-infra"]  # no implicit suffix is derived
# DigitalOcean stack only — it names every resource explicitly rather than
# deriving them from one deployment name:
deployer_deployment_name       = "acme-prod"
```

Then, once per deployment:

```sh
tofu output -raw deployer_kubeconfig   # or: terraform output -raw
```

### New outputs

| output | |
| --- | --- |
| `deployer_kubeconfig` | sensitive; the value a deployment's `kubeconfigRef` names. Null when the area is disabled |
| `substrate.cluster_identity` | non-secret: `server`, `ca_certificate_sha256` (sha256 of the DECODED CA), `kube_system_namespace_uid` |

`cluster_identity` carries no context name on purpose. A context name is a local
kubeconfig ALIAS — the same cluster is `cluster-a` in one operator's file and
`default` in another's — so a consumer comparing aliases refuses a correct
cluster and admits a wrong one that happens to share the name. The three facts
above cannot be satisfied by a rename.

### Adopting an existing hand-applied bootstrap

Every object is importable, so a cluster bootstrapped by hand moves under
Terraform with no re-apply and no downtime; `manage_namespaces = false` leaves
namespace ownership wherever it already is. Import ids are in the module README.

## v0.6.1 — 2026-09-16 (tag `v0.6.1` = `7735dac`, cut from `develop` like `v0.6.0`; promotion to `main` is PR #1)

**`tooling/bind/bind-outputs.mjs --secret-inputs` MERGES.** Aimed at the
committed `deployments/<d>/secret-inputs.yaml` — the file every procedure
names — v0.6.0 REPLACED it with the derived fragment: measured on the first
customer, 55 hand-written lines became 12. It now adds the derived keys the
file lacks (at the end of their section; a missing section is appended),
preserves every byte the owner wrote, and KEEPS a key the owner declared with
a different value than the stack's, reporting the disagreement (`merged: KEPT
— …`) instead of absorbing it. A prior fragment of its own (first line = the
generated banner) or an absent file is still written whole; a file whose
shape the merge cannot read (a nested mapping or list inside a section the
stack writes) is refused by line and left untouched. Nothing a consumer root's
`main.tf` or tfvars say changes. Pinned by three new cases in
`tooling/bind/bind-outputs.test.mjs`.

## v0.6.0 — UNRELEASED (tagged by the coordinator after promotion)

**Breaking: the stacks stop knowing the application.** Two inputs that used to
default to one deployment's roster are REQUIRED with no default; a stack
invoked without them refuses to plan. The substrate is capability-shaped —
Kubernetes, Postgres, DNS, a realm — and which databases and namespaces exist
is the consumer's fact, derived from what it deploys.

### Breaking inputs

| where | change |
| --- | --- |
| `stacks/digitalocean/xema-substrate` | `postgres_databases` → **`platform_databases`** (renamed, now REQUIRED, `set(string)`, verbatim; `[]` when `enable_managed_postgres = false`) |
| `stacks/digitalocean/xema-substrate` | **`workload_namespaces`** now REQUIRED (`set(string)`, DNS-1123 labels); its seven-namespace default is deleted |
| `modules/cluster-addons/workload-namespaces` | **`namespaces`** now REQUIRED; its default is deleted |
| `modules/cluster-addons/shared-templates-volume` | inputs **renamed**: `orchestrator_namespace` → `owner_namespace`, `orchestrator_pvc_name` → `owner_pvc_name`, `workers_namespace` + `workers_pvc_name` → `consumer_mounts` (`map(namespace => claim)`); `name_prefix` REQUIRED; resource addresses are now `owner` and `consumer[<ns>]` (`terraform state mv` or re-import); the `shared_templates_pool_slug` output is deleted. This module is UNTAGGED — it landed on `main` after v0.5.0 and its only consumers pin it by SHA, which is what this row is for |
| `modules/providers/cloudflare/edge` | **`websocket_paths`** REQUIRED (`set(string)`, each starting with `/`; `[]` declares none); a plan turning `websockets_enabled` off while paths are declared is refused. Also untagged-since-v0.5.0, consumed by SHA |

### Added

- **`stacks/azure/xema-substrate`** — the second full substrate: AKS,
  Flexible Server, Azure DNS, a blob account, plus three optional primitives
  the DigitalOcean stack lacks (`secrets-backend` = Key Vault + External
  Secrets identity, `cache` = Azure Cache for Redis, and the cloud-agnostic
  **`cluster-addons/ingress-tls`** addon: ingress-nginx, cert-manager +
  `ClusterIssuer`, External Secrets + `ClusterSecretStore`). One
  `deployment_name` derives every name. `platform_databases` and
  `workload_namespaces` are REQUIRED there too.
- **The `substrate` output** on BOTH stacks — the binding contract, one map of
  non-secret facts with the same keys on every cloud (`docs/CONTRACTS.md §
  Binding contract`). The DigitalOcean stack also gains `postgres_databases`.
- **`realm_access_token_lifespan`** (both stacks, `identity-realm`) —
  optional, default `""` (inherits Keycloak's 5m). Set it so the lifespan is
  intent.
- **Engine policy as data.** OpenTofu is the default execution engine and
  HashiCorp Terraform is supported on customer mandate; the modules are one
  standard-HCL set for both. `terraform-portable` is every module's unrecorded
  default; the exception is `locals { xema_engine_profile = "opentofu-native" }`
  in a module's `versions.tf`. `tooling/check-engine-profile.mjs` fails an
  undeclared module that uses an OpenTofu-only construct, naming it; CI
  validates every module on both engines (`docs/CONTRACTS.md § Engine and
  authoring profile`). The first two-engine run fixed
  `providers/azure/cluster`'s `endpoint` output (derived from the sensitive
  `kube_config`; now `nonsensitive()`, which both engines accept).
- **`tooling/bind/bind-outputs.mjs`** — BIND made mechanical: `tofu output
  -json` or `terraform
  output -json` → the deployment root's `secret-inputs.yaml` fragment
  (endpoints) and its operator externals file (credentials, 0600, refused
  inside any git work tree). One explicit table; an unknown output is
  refused by name. `tooling/bind/README.md`.
- **`examples/customer/`** — the minimal customer-owned consumer root:
  module version + tfvars, never a forked stack.
- `docs/CONTRACTS.md` — the capability matrix (EXISTING | MANAGED | NOT
  REQUIRED per capability, and which module provides MANAGED) and the three
  ownership modes with the mode 2→3 handoff as an ordered list of bindings.

### Migrating a consumer root from `?ref=v0.5.0`

Derived from `git diff v0.5.0 v0.6.0 -- stacks/digitalocean/xema-substrate/variables.tf`.
In the root's tfvars (or `-var`):

1. **Rename `postgres_databases` to `platform_databases`.** Same type and
   meaning. If your root passed nothing (it took the default `[]`), you must
   now pass it explicitly: the databases you deploy, or `[]` when
   `enable_managed_postgres = false`.
2. **Pass `workload_namespaces` explicitly.** If your root relied on the
   default, the seven names it used to get were `xema-prod`, `shared-prod`,
   `xema-infra`, `xema-opencode-workers`, `xema-biome-sidecars`,
   `xema-biome-apis`, `xema-image-builders` — pass the roster YOU run
   (`kubectl get ns` on the live cluster is the honest source), so the plan
   is `0 to add, 0 to change, 0 to destroy`.
3. Optionally set **`realm_access_token_lifespan`** (e.g. `"5m"`). A root that
   already passed it against a pin that lacked it — the known consumer does —
   stops erroring on an unsupported argument.
4. If your `main.tf` passes each input through explicitly (the
   `examples/digitalocean` shape), rename the argument in the module block
   too: `postgres_databases = …` → `platform_databases = …`.
5. Read the `substrate` output instead of individual facts where you bind a
   consumer; the individual outputs are unchanged and still there.
6. Roots consuming `shared-templates-volume` or `cloudflare/edge` by SHA:
   apply the rename row above (`state mv` for the volume module's addresses)
   and declare `websocket_paths`.

Then `terraform plan` on the existing deployment MUST report **0 to add, 0 to
change, 0 to destroy** before you apply.

## v0.5.0 — 2026-06-22

- `identity-realm`: ignore operator-owned realm configuration (adopt, don't
  strip).

## v0.4.0 and earlier

See the git tags; no changelog was kept before v0.6.0.
