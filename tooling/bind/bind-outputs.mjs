#!/usr/bin/env node
// ═══════════════════════════════════════════════════════════════════════════
// BIND — the substrate's Terraform outputs, written into the two files the
// deployment root already reads. Node >= 20, ESM, zero dependencies.
//
//   terraform output -json \
//     | node tooling/bind/bind-outputs.mjs \
//         --secret-inputs <deployments/<d>/secret-inputs.yaml> \
//         --externals     <a path OUTSIDE any git work tree>
//
// `--secret-inputs` MERGES. Aimed at the committed secret-inputs.yaml — the
// file every procedure names — it adds the derived keys the file lacks, fills
// those declared empty or `UNFILLED:`, and keeps every other key the owner
// declared, byte for byte, comments included; a key
// the owner declared with a DIFFERENT value than the stack's is kept and
// reported (an explicit key wins over a derived one, and the disagreement is
// printed rather than absorbed). Until v0.6.1 it REPLACED the file with the
// derived fragment — 55 lines to 12, measured on the first customer — so the
// documented "bind the outputs into secret-inputs.yaml" destroyed the hand
// file it named. A file that is a prior fragment of this script's own (its
// first line is the generated banner) is rewritten whole, as before (not under
// --deployment-custody, which merges and drops the banner); a file whose shape
// this merge cannot read is refused naming the line, never overwritten.
//
// WHAT IT IS
// ==========
// The third of the four internal phases — PROVISION / CONFIGURE-ALLOCATE /
// BIND / DEPLOY. PROVISION is `terraform apply`; DEPLOY is the deployment root
// (xema-deploy) applying charts. Between them sat a MANUAL step: read the stack
// outputs off `terraform output`, type the hosts into the committed
// `secret-inputs.yaml`, and type the credentials into the operator's externals
// file. This script is that step, made mechanical.
//
// It introduces NO contract. Both files it writes already exist in the
// deployment root's own shape:
//
//   secret-inputs.yaml   COMMITTED, credential-free: `<section>.<key>` scalars,
//                        the input surface `generate-deployment-secrets.mjs`
//                        renders `{{section.key}}` templates from.
//   externals            UNCOMMITTED: a flat `{ '<external name>': value }` map,
//                        one entry per `{{external:<name>}}` / OPERATOR_SUPPLIED
//                        credential in that generator's secret surface, passed
//                        with `--externals`.
//
// The ONE table below (`DISPOSITIONS`) says, per stack output, which of the two
// files a value goes to — or that it goes to neither, and why. The four
// dispositions are a closed set:
//
//   fragment   a non-secret fact → one `<section>.<key>` of the secret-inputs
//              fragment. REFUSED at runtime if the output is marked sensitive,
//              whatever the table says: the fragment is committed, and a
//              credential in it is the legacy plaintext tree coming back.
//   external   a credential → one entry of the externals file, under the NAME
//              the generator's surface reads. Nothing else may go there: an
//              entry under a name the generator does not read is a value with
//              no reader, and it would sit in a 0600 file looking bound.
//   operator   a credential an OPERATOR uses by hand (the admin database URI
//              that runs the database bootstrap, the kubeconfig) — read from
//              `terraform output -raw <name>` at that moment, NEVER written to
//              disk by this script. Named on stderr so the step is not
//              forgotten.
//   ignore     a fact neither file consumes today, with the reason. Named on
//              stderr so a reader can see it was classified, not dropped.
//
// An output the table does not know is REFUSED by name — a new stack output
// must be classified before this script will run over a document that carries
// it, because a silent drop is precisely the failure the manual step had. A
// `fragment` / `external` output that is null (its area disabled, consumed
// elsewhere, or not modelled on that cloud) is REFUSED naming the stack
// output, unless the table marks it `whenNull: omit` (an optional fact) or the
// operator declares the area consumed with `--consumed <output>`; either way
// the omission is printed.
//
// WHAT IT DELIBERATELY DOES NOT BIND — read this before "fixing" it
// ----------------------------------------------------------------
// This is the rule without --deployment-custody openbao (the option is below).
// The deployment root MINTS the Postgres role password itself
// (`shared-postgres-credentials.password` is a GENERATED key of its secret
// surface, not an external), and its database bootstrap script tells the
// operator to create the role WITH that minted password. The stack's
// `postgres_uri` is the ADMIN credential that bootstrap runs under; it is not
// the role password and no externals name receives it. So the join for the
// role password does not exist in either repository today, and this script
// refuses to invent one: `postgres_uri` is `operator`, printed with the command
// it is for. The Azure `postgres_role_passwords` are `ignore`: they were
// `operator` — "reconcile by hand with ALTER ROLE" — while two authorities
// competed for one password, and that competition is over. Role passwords are
// DECLARED in the deployment's sealed secret surface and RECONCILED into
// Postgres by a scripted path; the stack's value is whatever it set at creation
// and is overwritten by the next reconcile. A hand-run ALTER ROLE leaves no
// receipt, so a divergence from it surfaces as an authentication failure rather
// than as a conflict — which is why it is removed rather than documented better.
// The Azure blob account binds to its own Azure keys (`objectStore.azureAccount`,
// `objectStore.azureBlobEndpoint`, `objectStore.blobContainerPrefix`), never to
// the S3-shaped `objectStore.endpoint`. The account KEY (`blob_primary_access_key`)
// is operator-only and is not bound.
//
// The container PREFIX is a fact of ONE deployment: the stack derives it from
// its own `deployment_name`, and a shared substrate (one stack, several
// deployments) names only its own. So it binds only when the deployment being
// bound (`--deployment`) is the stack's own `deployment_name`. For any other
// deployment it is REFUSED, and `--consumed substrate.blob_container_prefix`
// omits it loudly so the owner declares `objectStore.blobContainerPrefix`
// themselves. Until v0.24.1 every deployment bound the shared stack's prefix,
// so acme-dev and acme-prod would have read and written acme-shared's
// containers. The account and endpoint stay shared: one account may hold
// several deployments' containers.
//
// --deployment-custody openbao
// ----------------------------
// Where the deployment keeps its secrets in OpenBao and Terraform creates its
// database roles and object storage, Terraform is the author of those
// passwords, and the generator reads them as externals instead of minting
// them. So, with this option only, the role passwords (matched to the roles
// the deployment's own secret-inputs.yaml names) and the S3 secret key go to
// the externals file, and the S3 endpoint, region and access key id to
// `objectStore` (bindOpenBaoCustody). Without it everything above holds.
//
// USAGE
//   terraform output -json | node tooling/bind/bind-outputs.mjs --secret-inputs F --externals X
//   node tooling/bind/bind-outputs.mjs --from outputs.json --secret-inputs F --externals X \
//        [--identity-client <realm_clients key>] [--deployment <name>] [--consumed <output>[,<output>]]
//        [--deployment-custody openbao]
// ═══════════════════════════════════════════════════════════════════════════

import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export class BindError extends Error {}

/** Where an output's value goes. Closed set. */
export const Disposition = Object.freeze({
  Fragment: 'fragment',
  External: 'external',
  Operator: 'operator',
  Ignore: 'ignore',
});

/** Who holds the deployment's secrets, where it changes what is bound. Closed set. */
export const DeploymentCustody = Object.freeze({ OpenBao: 'openbao' });

/** What a null `fragment` / `external` value means. Closed set. */
export const WhenNull = Object.freeze({
  Refuse: 'refuse',
  Omit: 'omit',
});

/** The realm_clients key of the identity-api client, unless --identity-client says otherwise. */
export const DEFAULT_IDENTITY_CLIENT = 'identity-api';

const f = (target, whenNull = WhenNull.Refuse, note = null) => ({ disposition: Disposition.Fragment, target, whenNull, note });
// A fragment row whose value names the STACK's own deployment: bound only when
// the deployment being bound is the stack's `deployment_name`, refused
// otherwise unless declared --consumed (then omitted loudly).
const fo = (target, whenNull = WhenNull.Refuse, note = null) => ({ disposition: Disposition.Fragment, target, whenNull, note, ownDeploymentOnly: true });
// A fragment row whose target the OUTPUT owns: a differing value already in the
// committed file is replaced (and reported), never kept. For an address the
// platform allocates, a hand-typed copy is the drift this row exists to end.
const fw = (target, whenNull = WhenNull.Refuse, note = null) => ({ disposition: Disposition.Fragment, target, whenNull, note, outputOwned: true });
// A fragment row whose target only fits when ANOTHER output is set too. With
// that one null the value means something else: it is reported as an operator
// step (`otherwise`) and never written under this target.
const fif = (target, onlyWith, otherwise, whenNull = WhenNull.Refuse, note = null) => ({ disposition: Disposition.Fragment, target, whenNull, note, onlyWith, otherwise });
const x = (name, whenNull = WhenNull.Refuse, note = null) => ({ disposition: Disposition.External, name, whenNull, note });
const op = (reason) => ({ disposition: Disposition.Operator, reason });
const ign = (reason) => ({ disposition: Disposition.Ignore, reason });

/**
 * The consumer root's own outputs, declared not-a-binding by the root itself:
 * a root output `xema_bind_root_local_outputs = ["name", ...]` (list of
 * strings, not sensitive). Validated: every name must be a top-level output of
 * the document, and must not be a stack output name (a DISPOSITIONS row, the
 * `substrate` map included) — a root cannot reclassify the stack's outputs.
 */
function readRootLocal(doc) {
  const decl = doc[ROOT_LOCAL_OUTPUT];
  if (decl === undefined) return new Set();
  if (decl === null || typeof decl !== 'object' || !('value' in decl)) throw new BindError(`output '${ROOT_LOCAL_OUTPUT}' is not a terraform output entry ({ sensitive, type, value })`);
  if (decl.sensitive) throw new BindError(`output ${ROOT_LOCAL_OUTPUT} is marked sensitive; it lists output names only — refusing`);
  const list = decl.value;
  if (!Array.isArray(list) || !list.every((n) => typeof n === 'string' && n !== '')) throw new BindError(`output ${ROOT_LOCAL_OUTPUT} must be a list of non-empty output names`);
  const set = new Set();
  for (const n of list) {
    if (set.has(n)) throw new BindError(`${ROOT_LOCAL_OUTPUT} lists '${n}' twice`);
    set.add(n);
    if (n === ROOT_LOCAL_OUTPUT) throw new BindError(`${ROOT_LOCAL_OUTPUT} cannot list itself`);
    if (n === 'substrate' || n in DISPOSITIONS) throw new BindError(`${ROOT_LOCAL_OUTPUT} lists '${n}', which is a stack output name — a root-local output must not collide with one`);
    if (!(n in doc)) throw new BindError(`${ROOT_LOCAL_OUTPUT} lists '${n}', which is not an output of this root`);
  }
  return set;
}

/**
 * THE TABLE. One row per stack output, and per key of the `substrate` binding
 * map (`substrate.<key>`, the cross-cloud contract in docs/CONTRACTS.md). Every
 * stack's outputs are here; a key one cloud always leaves null is `omit`.
 *
 * Top-level outputs that duplicate a `substrate.*` key are `ignore`d as
 * duplicates so the map is the one source read.
 */
export const DISPOSITIONS = Object.freeze({
  // ── the binding contract map ─────────────────────────────────────────────
  'substrate.postgres_host': f('postgres.directHost'),
  'substrate.postgres_port': f('postgres.directPort'),
  postgres_ca_certificate: fw('postgres.caCertificate', WhenNull.Omit, 'the stack creates and consumes no Postgres server, or its provider exposes no CA (UpCloud: GET /1.3/database/certificate)'),
  'substrate.postgres_private_ip': fw('postgres.privateEndpointAddress', WhenNull.Omit, 'no Postgres private endpoint on this deployment (postgres_network_access is not private_endpoint, or this cloud has none)'),
  'substrate.postgres_app_role': f('postgres.role', WhenNull.Omit, 'DigitalOcean and UpCloud model no app role (postgres_roles is a flat input); declare postgres.role yourself'),
  'substrate.keycloak_url': f('keycloak.issuer', WhenNull.Refuse, 'joined with substrate.realm_name as <keycloak_url>/realms/<realm_name>'),
  'substrate.realm_name': f('keycloak.issuer', WhenNull.Refuse, 'joined with substrate.keycloak_url'),
  'substrate.redis_host': f('redis.host', WhenNull.Omit, 'no managed cache on this cloud, or enable_cache = false'),
  'substrate.redis_port': f('redis.port', WhenNull.Omit, 'no managed cache on this cloud, or enable_cache = false'),

  'substrate.deployment_name': ign('the deployment root has its own deployment.yaml#name; the stack does not decide it'),
  'substrate.environment': ign('no secret-inputs key reads an environment axis'),
  'substrate.region': ign('the cloud region is not a deployment input; objectStore.region is the object store\'s region, not the cloud\'s'),
  'substrate.tenant_id': ign('the External Secrets identities are bound by the external-secrets addon, not by the deployment root'),
  'substrate.cluster_name': ign('the deployment root targets a kube-context, not a cluster name'),
  'substrate.cluster_resource_group_name': ign('an Azure placement fact; nothing in the deployment root reads it'),
  'substrate.oidc_issuer_url': ign('the cluster OIDC issuer feeds federated identities inside the stack, not the deployment root'),
  'substrate.storage_class_name': ign('a StorageClass name is a chart value (infra.yaml / values overlays), not a secret input'),
  'substrate.namespaces': ign('the namespace roster is the deployment root\'s own deployment.yaml; the stack only ensured it'),
  'substrate.cluster_identity': op(
    'the three facts a deploy verifies before it writes, for deployment.yaml#clusterIdentity. NOT merged: that file is a rich document (lists, nested maps, a block scalar) and this script\'s merge is a two-level mapping writer that refuses shapes it cannot prove the end of. Print the block and paste it once: `terraform output -json substrate | jq -r \'"clusterIdentity:", "  server: \\(.cluster_identity.server)", "  caCertificateSha256: \\(.cluster_identity.ca_certificate_sha256)", "  kubeSystemNamespaceUid: \\(.cluster_identity.kube_system_namespace_uid)"\'`. Null when enable_deployer_identity = false',
  ),
  'substrate.postgres_provisioner_role': ign('the deployment root has no provisioner-role input; its pooler and app legs both use postgres.role'),
  'substrate.postgres_databases': ign('database NAMES are the deployment root\'s secret-inputs (postgres.*Database), derived from its own roster; the stack only ensured them'),
  'substrate.blob_account': f('objectStore.azureAccount', WhenNull.Omit, 'Azure only: an S3-shaped cloud has no blob account (null)'),
  'substrate.blob_private_ip': fw('objectStore.privateEndpointAddress', WhenNull.Omit, 'no object-storage private endpoint on this deployment (storage has none, or this cloud has none)'),
  'substrate.blob_endpoint': fif(
    'objectStore.azureBlobEndpoint',
    'substrate.blob_account',
    'the S3 endpoint of the stack\'s buckets (no blob account, so it is not an Azure endpoint). NOT merged: declare the S3-shaped objectStore keys of the deployment from this value and the `buckets` output, and supply blob_access_key_id / blob_secret_access_key to the deploy\'s external credentials (--deployment-custody openbao binds all of it)',
    WhenNull.Omit,
    'no platform object storage on this stack (null)',
  ),
  'substrate.blob_container_prefix': fo('objectStore.blobContainerPrefix', WhenNull.Omit, 'Azure only: an S3-shaped cloud has no blob container prefix (null)'),
  'substrate.operator_vault_name': ign('Operator vault: break-glass/infra secrets, never projected into the cluster; the per-boundary SecretStores the external-secrets addon installs read their own vaults, and the deployment root binds none'),
  'substrate.operator_vault_uri': ign('same as operator_vault_name'),
  'substrate.secret_store_name': ign('a manifest reference (ExternalSecret.secretStoreRef.name), not a secret input'),
  'substrate.secret_stores': ign('per-boundary identities are bound by the external-secrets addon, not by the deployment root'),
  'substrate.kubelet_identity_object_id': ign('a role-assignment principal (e.g. AcrPull on a registry the stack does not own), granted by the consumer root in Terraform; no secret-inputs key reads it'),
  'substrate.container_registry_login_server': ign('an image registry host is a chart value (infra.yaml / values overlays), not a secret input'),
  'substrate.container_registry_id': ign('the scope the consumer root grants AcrPush to its own CI principal on, in Terraform; no secret-inputs key reads it'),
  'substrate.dns_zone': ign('the deployment root derives hostnames from its own domain declarations (deployment-domains), not from a zone apex input'),
  'substrate.dns_name_servers': ign('a registrar delegation fact for the operator; the deployment root does not read it'),
  'substrate.gateway': op(
    'the Gateway listeners HTTPRoutes attach to (parent_refs, one per HTTPS listener, keyed by listener name), for deployments/<d>/values.yaml#gateway.parentRef: the listener serving that deployment\'s hosts. NOT merged: that is a nested mapping in the values file, not a two-level secret-inputs scalar, and a parentRef is no secret input. Print the block for the listener and paste it once: `terraform output -json substrate | jq -r --arg l <listener> \'.gateway.parent_refs[$l] | "gateway:", "  parentRef:", "    name: \\(.name)", "    namespace: \\(.namespace)", "    sectionName: \\(.section_name)"\'`. Null when enable_gateway_tls = false',
  ),

  // ── per-deployment credential custody ────────────────────────────────────
  // Where a deployment's credential custody lives: the endpoint of the vault
  // that holds its credentials, and the workload-identity client id the
  // credential broker runs as. Both are non-secret and keyed by deployment
  // name. The engine reads the broker's custody only from
  // deployments/<d>/infra.yaml#hostCustody.credentialBroker (since XEMA-6008),
  // a nested mapping in a commented file: operator steps, nothing is merged and
  // nothing is written under credentialCustody.
  custody_vault_urls: op(
    'the vault endpoint of the credential broker\'s custody (a map keyed by deployment name), for deployments/<d>/infra.yaml#hostCustody.credentialBroker (vaultUrl, with clientId from custody_broker_client_ids). NOT merged: the engine reads the broker\'s custody only there since XEMA-6008, and it is a nested mapping in infra.yaml, not a secret-inputs scalar. Print the whole block for the deployment and paste it once: `terraform output -json | jq -r --arg d <deployment> \'"hostCustody:", "  credentialBroker:", "    clientId: \\(.custody_broker_client_ids.value[$d])", "    vaultUrl: \\(.custody_vault_urls.value[$d])"\'`',
  ),
  custody_broker_client_ids: op(
    'the workload-identity client id the credential broker runs as (a map keyed by deployment name), for deployments/<d>/infra.yaml#hostCustody.credentialBroker.clientId. NOT merged, for the reason given under custody_vault_urls; its jq command prints the whole hostCustody.credentialBroker block (clientId and vaultUrl) in one go',
  ),
  deployment_name: ign('the name that keys the per-deployment custody maps (custody_*) and is the default for --deployment; not itself a binding — the deployment root has its own deployment.yaml#name'),

  // ── top-level outputs ────────────────────────────────────────────────────
  cluster_id: ign('a provider id for imports'),
  file_storage_ids: ign('a provider id; a root watches it to guard the shared files'),
  cluster_endpoint: ign('the deployment root reaches the cluster through a kube-context; the endpoint travels inside kubeconfig_raw'),
  deployer_kubeconfig: op(
    'the LEAST-PRIVILEGED credential a pipeline deploys with — a namespaced ServiceAccount token, not the cluster-admin one kubeconfig_raw carries. Never written to either file: it belongs in whatever secret store the deploy plane reads, and this script writes only the deployment root\'s two. `terraform output -raw deployer_kubeconfig` into that store (and rotate by tainting the token Secret). Null when enable_deployer_identity = false',
  ),
  kubeconfig_raw: op('the kube-context the deployment root deploys through: `terraform output -raw kubeconfig_raw > ~/.kube/<deployment>.yaml` (chmod 600), then name that context in the deploy dispatch'),
  vpc_id: ign('a network id; nothing in the deployment root reads it'),
  oidc_issuer_url: ign('duplicate of substrate.oidc_issuer_url'),
  postgres_host: ign('duplicate of substrate.postgres_host'),
  postgres_port: ign('duplicate of substrate.postgres_port'),
  postgres_uri: op('the ADMIN credential the database bootstrap runs under: `psql "$(terraform output -raw postgres_uri)" -f deployments/<d>/bootstrap/postgres-databases.sql`. It is NOT the role password: the deployment root mints shared-postgres-credentials.password itself and its bootstrap says to create the role with THAT value — no externals name receives a Postgres credential today'),
  postgres_role_passwords: ign('without --deployment-custody openbao, the passwords the stack happened to set when it created the roles. They are NOT an authority for any role password — the deployment declares those in its sealed secret surface and a scripted path reconciles Postgres to them (apply-postgres-bootstrap.sh for the deployment-wide postgres.role, the provision-service-database-roles workflow for the per-service migrator/runtime pairs). Whatever the stack set is superseded on the next reconcile, so copying it anywhere creates a second value for a fact that already has one'),
  postgres_databases: ign('duplicate of substrate.postgres_databases'),
  postgres_roles: ign('the roles the stack ensured; the deployment root names its role in postgres.role'),
  kubelet_identity_object_id: ign('duplicate of substrate.kubelet_identity_object_id'),
  container_registry_login_server: ign('duplicate of substrate.container_registry_login_server'),
  container_registry_id: ign('duplicate of substrate.container_registry_id'),
  dns_domain: ign('duplicate of substrate.dns_zone'),
  dns_name_servers: ign('duplicate of substrate.dns_name_servers'),
  dns_record_ids: ign('provider record ids for imports'),
  blob_account: ign('duplicate of substrate.blob_account'),
  blob_endpoint: ign('duplicate of substrate.blob_endpoint'),
  blob_primary_access_key: op('Azure: the blob account key. Never written by the binder: it is operator-only, supplied through the deploy\'s `azure-storage-account-key` external credential, so a stack output must not become a second source for it'),
  operator_vault_name: ign('duplicate of substrate.operator_vault_name'),
  operator_vault_uri: ign('duplicate of substrate.operator_vault_uri'),
  operator_vault_id: ign('an Azure resource id (a role-assignment scope for the consumer root\'s Terraform); nothing in the deployment root reads it'),
  assigned_role_names: ign('the Azure role names the stack assigns, for the consumer root\'s RBAC-Administrator ABAC condition in Terraform; not a deployment input'),
  required_role_assignments: ign('Azure, manage_role_assignments = false: the role grants (scope, role, principal) the stack would make, applied by the separate privileged root in Terraform; not a deployment input'),
  rwx_recovery_window_days: ign('the shared-storage recovery window is the stack\'s own input echoed back; no deployment input reads it'),
  rwx_snapshot_age_command: ign('a read-only operator check of snapshot age, scheduled by the deployment if wanted; not a deployment input'),
  blob_region: ign('the region of the stack\'s buckets; bound only with --deployment-custody openbao'),
  buckets: ign('bucket names of the stack\'s platform buckets; the deployment root names them in its own objectStore keys (see substrate.blob_endpoint)'),
  blob_access_key_id: op('the S3 access key id limited to the stack\'s buckets. Without --deployment-custody openbao the binder does not write it: `terraform output -raw blob_access_key_id` into the deploy\'s external credential for the object store'),
  blob_secret_access_key: op('the S3 secret access key limited to the stack\'s buckets. Without --deployment-custody openbao the binder does not write it: `terraform output -raw blob_secret_access_key` into the deploy\'s external credential for the object store'),
  redis_host: ign('duplicate of substrate.redis_host'),
  redis_port: ign('duplicate of substrate.redis_port'),
  redis_primary_key: x('redis-password', WhenNull.Omit, 'no managed cache on this cloud, or enable_cache = false'),
  storage_class_name: ign('duplicate of substrate.storage_class_name'),
  gateway_parent_refs: ign('duplicate of substrate.gateway.parent_refs'),
  cluster_issuer_name: ign('a manifest annotation value (cert-manager.io/cluster-issuer), not a secret input'),
  cert_manager_installed: ign('whether the stack installed cert-manager (standalone or with gateway TLS), for a consumer root not to install a second one; not a secret input'),
  secret_store_name: ign('duplicate of substrate.secret_store_name'),
  secret_stores: ign('duplicate of substrate.secret_stores'),
  workload_namespaces: ign('duplicate of substrate.namespaces'),
  realm_id: ign('equal to the realm name; the issuer is derived from substrate.keycloak_url + substrate.realm_name'),
  realm_client_secrets: x('keycloak-identity-client-secret', WhenNull.Refuse, 'the entry keyed by --identity-client (default identity-api); a PUBLIC client has an empty secret and is refused'),
  extension_buckets: ign('extension-claimed buckets are the extension\'s own binding, keyed by an id the deployment root does not know'),
  extension_databases: ign('extension-claimed databases are the extension\'s own binding'),
});

// ── helpers ──────────────────────────────────────────────────────────────────

/** The root output a consumer root declares its own, non-stack outputs in. */
export const ROOT_LOCAL_OUTPUT = 'xema_bind_root_local_outputs';

const isNil = (v) => v === null || v === undefined;

const FRAGMENT_BANNER = '# GENERATED by xema-infra-terraform tooling/bind/bind-outputs.mjs';

/** The comment lines a fragment opens with, as this and earlier releases wrote them. */
const FRAGMENT_HEADER = Object.freeze([
  `${FRAGMENT_BANNER} from \`terraform output -json\`.`,
  '# No password or secret key is written here. The one value from a sensitive output is objectStore.accessKey,',
  '# an identifier, written under --deployment-custody openbao only.',
  '# Merge into deployments/<d>/secret-inputs.yaml; an explicit key there wins over a derived one.',
]);
/**
 * @deprecated Recognised only so that a file written by v0.50.0 or earlier
 * loses its whole banner when it is merged. Delete it in a major release whose
 * CHANGELOG tells every holder of a deployment root, ours and customers', to
 * bind again each root where this prints a file:
 * `grep -l 'Credential-free by construction' deployments/*\/secret-inputs.yaml`
 * Customers' roots cannot be searched from here, so the changelog is what ends it.
 */
const RETIRED_HEADER_LINES = Object.freeze(['# Credential-free by construction: every value below came from a NON-sensitive stack output.']);

/**
 * `{{secret-inputs}}` fragment: sections of `key: value`, values JSON-quoted
 * (valid YAML). The header says the next bind may rewrite the file whole.
 */
function toYamlFragment(sections, { header }) {
  const lines = header ? [...FRAGMENT_HEADER] : [];
  for (const [section, keys] of Object.entries(sections)) {
    lines.push(`${section}:`);
    for (const [key, value] of Object.entries(keys)) {
      lines.push(`  ${key}: ${JSON.stringify(String(value))}`);
    }
  }
  return `${lines.join('\n')}\n`;
}

/** `text` without the fragment header: from then on it is merged into, never rewritten whole. */
function withoutFragmentHeader(text) {
  const header = new Set([...FRAGMENT_HEADER, ...RETIRED_HEADER_LINES]);
  const lines = text.split('\n');
  const body = lines.findIndex((line) => !/^\s*(#.*)?$/.test(line));
  const top = body === -1 ? lines.length : body;
  return [...lines.slice(0, top).filter((line) => !header.has(line)), ...lines.slice(top)].join('\n');
}

/** Where the database CA is bound: the one key an owner supplies when the stack has none. */
const CA_TARGET = DISPOSITIONS.postgres_ca_certificate.target;
const HOST_TARGET = DISPOSITIONS['substrate.postgres_host'].target;

/** The secret-inputs keys (`section.key`) whose value the stack output owns. */
// objectStore.accessKey is written under OpenBao custody only, as one pair with the secret key in the externals file.
const OUTPUT_OWNED_TARGETS = () => new Set([...Object.values(DISPOSITIONS).filter((row) => row.outputOwned).map((row) => row.target), 'objectStore.accessKey']);

// A line that belongs to the block under a `  key:` header: indented further
// than the key, or a list item at the key's own indent.
const NESTED_LINE = /^(?: {3,}\S|  -(?:\s|$))/;

// `  key: |` (or `>`), with its optional indentation and chomping indicators.
const BLOCK_SCALAR = /^  ([A-Za-z_][\w-]*):\s*([|>])(?:([1-9])[+-]?|[+-]([1-9])?)?(?:\s+#.*)?\s*$/;

/**
 * The block scalar `opened` (a BLOCK_SCALAR match) at line `at`: its text
 * without trailing newlines, and its last line. A `#` line inside it is
 * content; a `>` block is folded.
 */
function readBlockScalar(lines, at, [, , style, leading, trailing]) {
  const indicated = leading ?? trailing;
  let indent = indicated === undefined ? null : 2 + Number(indicated);
  const body = [];
  let end = at;
  for (let i = at + 1; i < lines.length; i += 1) {
    const line = lines[i];
    if (line.trim() === '') {
      body.push('');
      continue;
    }
    const width = line.length - line.trimStart().length;
    if (width <= 2 || (indent !== null && width < indent)) break;
    indent ??= width;
    body.push(line.slice(indent));
    end = i;
  }
  const text = body.slice(0, end - at).join('\n');
  return { value: style === '|' ? text : text.replace(/([^\n])\n(?=[^\n])/g, '$1 '), end };
}

/** The last line of the block that the `  key:` header at `at` opens, or `at` when none follows. */
function blockEnd(lines, at) {
  let end = at;
  for (let i = at + 1; i < lines.length; i += 1) {
    if (NESTED_LINE.test(lines[i])) end = i;
    else if (!/^\s*(#.*)?$/.test(lines[i])) break;
  }
  return end;
}

/** A two-level secret-inputs file as `section → { header, keys, end, opaque }`, with what makes it unreadable. */
function indexSecretInputs(lines) {
  // Index: section → { header: line index, keys: Map<key, { index, value }>, end: last line index of the section }
  const sections = new Map();
  let current = null;
  const problems = [];
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    if (/^\s*(#.*)?$/.test(line)) continue;
    const header = line.match(/^([A-Za-z_][\w-]*):\s*(#.*)?$/);
    if (header) {
      if (sections.has(header[1])) problems.push(`line ${i + 1}: section '${header[1]}' is declared twice`);
      current = sections.get(header[1]) ?? { header: i, keys: new Map(), end: i, name: header[1] };
      sections.set(header[1], current);
      continue;
    }
    // A key with nothing after its colon: a nested map or list, whose end is
    // provable by indentation, or, with nothing under it, an empty value.
    const opens = line.match(/^  ([A-Za-z_][\w-]*):(?:\s+#.*)?\s*$/);
    if (opens && current) {
      const end = blockEnd(lines, i);
      current.keys.set(opens[1], end > i ? { index: i, raw: null, nested: true } : { index: i, raw: '' });
      current.end = end;
      i = end;
      continue;
    }
    const opened = line.match(BLOCK_SCALAR);
    if (opened && current) {
      const { value, end } = readBlockScalar(lines, i, opened);
      current.keys.set(opened[1], { index: i, raw: null, block: { value, end } });
      current.end = end;
      i = end;
      continue;
    }
    const scalar = line.match(/^  ([A-Za-z_][\w-]*):\s*(\S.*?)\s*$/);
    if (scalar && current && !/^[|>]/.test(scalar[2])) {
      current.keys.set(scalar[1], { index: i, raw: scalar[2] });
      current.end = i;
      continue;
    }
    // Anything else — a top-level scalar, an indentation this
    // does not know — belongs to the current section and makes it unreadable
    // here. It is a problem only if the fragment needs to write into it.
    if (current) {
      current.opaque ??= [];
      current.opaque.push(i + 1);
      current.end = i;
    } else {
      problems.push(`line ${i + 1}: not a section header — this file is not a two-level secret-inputs mapping`);
    }
  }
  return { sections, problems };
}

const unquote = (raw) => {
  // A ` #` comment begins after the closing quote of a quoted scalar (which may
  // itself carry the character), else anywhere.
  const quoted = raw.match(/^("(?:[^"\\]|\\.)*"|'(?:[^']|'')*')(?:\s+#.*)?$/);
  raw = quoted ? quoted[1] : /^["']/.test(raw) ? raw : raw.replace(/\s+#.*$/, '');
  if (/^".*"$/.test(raw)) {
    try {
      return JSON.parse(raw);
    } catch {
      return raw;
    }
  }
  if (/^'.*'$/.test(raw)) return raw.slice(1, -1).replace(/''/g, "'");
  // Unquoted, YAML's null is no value.
  return /^(?:~|null|Null|NULL)$/.test(raw) ? '' : raw;
};

/** What an indexed key of `indexSecretInputs` declares. */
const declaredValue = (present) => (present.block ? present.block.value : unquote(present.raw));

/** A value that declares nothing yet: empty, or an `UNFILLED:<id>` token still to be replaced. */
const isPlaceholder = (value) => value.trim() === '' || value.startsWith('UNFILLED:');

/**
 * A committed `secret-inputs.yaml` is a two-level mapping — `<section>:` at
 * column 0, `  <key>: <scalar>` two spaces in (a block scalar included) — with
 * comments and blank lines anywhere; a key may also open a nested map or list, kept as it is. That shape is edited LINE BY LINE so every byte the owner wrote
 * survives: a derived key the file lacks is appended at the end of its
 * section (or the section is appended at the end of the file); a placeholder
 * (`isPlaceholder`) is filled in; any other key the file carries is left as it
 * is (unless the output owns it), and reported as `same` or `kept` (differs
 * from the stack — the owner's value wins). A line inside a TARGET section that is
 * not one of those shapes (another indentation, say) is refused by
 * line number: this merge cannot prove where such a section ends, so it will
 * not write into it. Sections the fragment does not touch are
 * never read closely and never changed.
 *
 * Zero dependencies on purpose — the script ships in the release tree with
 * nothing to install — so this is not a YAML parser and does not claim to be.
 */
export function mergeIntoSecretInputs(existing, fragment, { outputOwnsAll = false, unsourced = [] } = {}) {
  const lines = existing.split('\n');
  const trailingNewline = existing.endsWith('\n');
  if (trailingNewline) lines.pop();
  const report = { added: [], same: [], kept: [], replaced: [], unsourced: [], check: [] };
  const owned = OUTPUT_OWNED_TARGETS();

  const { sections, problems } = indexSecretInputs(lines);
  if (problems.length > 0) {
    throw new BindError(`cannot merge into the existing secret-inputs file: ${problems.join('; ')}. It is left untouched; merge the derived keys by hand or write the fragment to a separate file.`);
  }

  // A key the file declares and the stack no longer (or never) gives: nothing
  // tells a value an earlier bind wrote from the owner's own, so it is named and kept.
  for (const target of unsourced) {
    const [section, key] = target.split('.');
    if (sections.get(section)?.keys.has(key)) report.unsourced.push(target);
  }

  // A CA verifies one server. The stack's is for the server it reports as the
  // host, or, where it reports none, for the database it consumes: nothing says
  // that is the one a host of the owner's names (on DigitalOcean the consumed
  // cluster is where extension databases land). So beside a host of the owner's
  // a declared CA stays, and where the stack reports another host none is
  // added. A placeholder declares neither a host nor a CA.
  const [hostSection, hostKey] = HOST_TARGET.split('.');
  const host = sections.get(hostSection)?.keys.get(hostKey);
  const stackHost = fragment[hostSection]?.[hostKey];
  const declaresNothing = (present) => !present.nested && isPlaceholder(declaredValue(present));
  const keepsOwnHost = host !== undefined && !host.nested && !declaresNothing(host) && (stackHost === undefined || (!outputOwnsAll && declaredValue(host) !== String(stackHost)));
  const otherHost = keepsOwnHost && stackHost !== undefined;
  // What the owner can do where their host is an alias of the stack's server.
  const sameServer = `If ${HOST_TARGET} is another name of the stack's server`;
  const declareStackHost = `To have the binder keep the CA current, set ${HOST_TARGET} to the stack's host, ${JSON.stringify(String(stackHost))}`;

  // Replaces the lines of a declared key by its new scalar. A trailing comment
  // goes with the old value, and so do a block scalar's other lines (dropped
  // below, so no index moves).
  const overwrite = (present, key, value) => {
    lines[present.index] = `  ${key}: ${JSON.stringify(String(value))}`;
    lines.fill(null, present.index + 1, (present.block?.end ?? present.index) + 1);
  };

  // Edits are collected as insertions AFTER a line index, applied from the
  // bottom up so earlier indexes stay valid.
  const insertions = [];
  const appended = [];
  for (const [sectionName, keys] of Object.entries(fragment)) {
    const section = sections.get(sectionName);
    if (!section) {
      appended.push(`${sectionName}:`);
      for (const [key, value] of Object.entries(keys)) {
        appended.push(`  ${key}: ${JSON.stringify(String(value))}`);
        report.added.push(`${sectionName}.${key}`);
      }
      continue;
    }
    if (section.opaque) {
      throw new BindError(
        `cannot merge into section '${sectionName}' of the existing secret-inputs file: line(s) ${section.opaque.join(', ')} are not \`  key: value\` scalars or a \`  key:\` block, so this merge cannot tell where the section ends. It is left untouched; add ${Object.keys(keys).map((k) => `${sectionName}.${k}`).join(', ')} by hand.`,
      );
    }
    for (const [key, value] of Object.entries(keys)) {
      const present = section.keys.get(key);
      const heldCa = keepsOwnHost && `${sectionName}.${key}` === CA_TARGET;
      if (!present || declaresNothing(present)) {
        if (heldCa) {
          if (otherHost) {
            report.check.push(`${CA_TARGET}: not added, because ${HOST_TARGET} is yours and differs from the stack's: the stack's CA is for the stack's server. ${sameServer}: write its CA as ${CA_TARGET} by hand. ${declareStackHost}`);
            continue;
          }
          report.check.push(`${CA_TARGET}: added; it is the CA of the database the stack consumes. Check ${HOST_TARGET} is that database, and put its CA there if it is not`);
        }
        if (present) overwrite(present, key, value);
        else insertions.push({ after: section.end, line: `  ${key}: ${JSON.stringify(String(value))}` });
        report.added.push(`${sectionName}.${key}`);
        continue;
      }
      if (present.nested) {
        throw new BindError(`cannot merge: the existing secret-inputs file declares ${sectionName}.${key} as a nested block (line ${present.index + 1}), and the stack output is a scalar. It is left untouched.`);
      }
      // A block scalar's trailing newlines are how it was written, not the value.
      const declared = declaredValue(present);
      const stated = present.block ? String(value).replace(/\n+$/, '') : String(value);
      if (declared === stated) report.same.push(`${sectionName}.${key}`);
      else if (heldCa) report.kept.push(otherHost
        ? `${CA_TARGET}: kept as declared, because ${HOST_TARGET} is yours and differs from the stack's: the stack's CA is for the stack's server. ${sameServer}: after a CA rotation write the new CA by hand (deleting the key does not bring it). ${declareStackHost}`
        : `${CA_TARGET}: kept as declared, because the stack reports no host to compare ${HOST_TARGET} with; delete ${CA_TARGET} to take the stack's CA`);
      else if (outputOwnsAll || owned.has(`${sectionName}.${key}`)) {
        // The output owns this key: the new value replaces the old one, and the
        // report says both.
        overwrite(present, key, value);
        report.replaced.push(`${sectionName}.${key}: the file declared ${JSON.stringify(declared)}, the stack output says ${JSON.stringify(String(value))} — replaced`);
      } else report.kept.push(`${sectionName}.${key}: the file declares ${JSON.stringify(declared)}, the stack says ${JSON.stringify(String(value))} — the explicit key wins; delete it to take the stack's value`);
    }
  }
  // Apply insertions bottom-up, preserving the order they were requested in
  // for one anchor.
  const byAnchor = new Map();
  for (const ins of insertions) {
    if (!byAnchor.has(ins.after)) byAnchor.set(ins.after, []);
    byAnchor.get(ins.after).push(ins.line);
  }
  for (const anchor of [...byAnchor.keys()].sort((a, b) => b - a)) {
    lines.splice(anchor + 1, 0, ...byAnchor.get(anchor));
  }
  // Without the lines a replaced block scalar left empty.
  const out = lines.filter((line) => line !== null);
  if (appended.length > 0) {
    if (out.length > 0 && out[out.length - 1].trim() !== '') out.push('');
    out.push(...appended);
  }
  return { text: `${out.join('\n')}\n`, report };
}

/**
 * What `existing` holds that writing `fragment` over it whole would lose: each
 * `section.key`, and by number each line that is no key. Never a value.
 */
function lostByRewrite(existing, fragment) {
  const { sections, problems } = indexSecretInputs(existing.split('\n'));
  const keys = [...sections].flatMap(([name, section]) => [...section.keys.keys()].filter((key) => fragment[name]?.[key] === undefined).map((key) => `${name}.${key}`));
  const unread = [...sections.values()].flatMap((section) => section.opaque ?? []).map((line) => `line ${line}`);
  return [...keys, ...unread, ...problems.map((problem) => problem.split(':')[0])];
}

/** Refuse a path inside a git work tree. `git` answering anything but a clean `false` refuses. */
export function assertOutsideWorkTree(p, runGit = execFileSync) {
  const dir = path.dirname(path.resolve(p));
  if (!fs.existsSync(dir)) throw new BindError(`--externals directory does not exist: ${dir}`);
  let out;
  try {
    out = String(runGit('git', ['-C', dir, 'rev-parse', '--is-inside-work-tree'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })).trim();
  } catch (error) {
    // `git` exits 128 with "not a git repository" for a directory outside any
    // repository — that is the answer we want. Anything else (git missing,
    // permission denied) cannot prove the path is outside, so it refuses.
    const status = error?.status;
    const stderr = String(error?.stderr ?? '');
    if (status === 128 || /not a git repository/i.test(stderr)) return;
    throw new BindError(`cannot verify that ${p} is outside a git work tree: git failed (${error?.message ?? error}); refusing to write credentials there`);
  }
  if (out === 'true') {
    throw new BindError(`--externals ${p} is inside a git work tree. It holds cleartext credentials; keep it outside every repository so no commit can pick it up.`);
  }
  if (out !== 'false') {
    throw new BindError(`cannot verify that ${p} is outside a git work tree: git answered '${out}'; refusing to write credentials there`);
  }
}

/** The outputs bindOpenBaoCustody binds in place of their table row. */
const OPENBAO_OUTPUTS = ['postgres_role_passwords', 'blob_region', 'blob_access_key_id', 'blob_secret_access_key'];

/**
 * --deployment-custody openbao. The externals names are the ones xema-deploy
 * reads at `deploy-secrets/external/<name>`; which role's password each takes
 * is what the deployment's secret-inputs.yaml declares.
 */
function bindOpenBaoCustody({ entries, consumedSet, secretInputs, fragment, externals, report, unsourced, setFragment }) {
  const omit = (line) => report.omitted.push(line);
  const external = (name, value, from) => {
    externals[name] = value;
    report.written.push(`${from} → externals ${name}`);
  };
  // The value of an output this custody needs, or null when it is declared --consumed.
  const need = (output, sensitive) => {
    const entry = entries.get(output);
    if (isNil(entry?.value) || entry.value === '') {
      if (!consumedSet.has(output)) {
        throw new BindError(`stack output '${output}' is ${entry ? 'null' : 'absent from the document'}, and --deployment-custody openbao binds it: add it to the consumer root's outputs, apply, or declare --consumed ${output} and supply the value yourself`);
      }
      omit(`${output} is null or absent (declared --consumed)`);
      return null;
    }
    // substrate.<key> entries carry no flag: the map itself is refused when sensitive.
    if (sensitive !== undefined && entry.sensitive !== sensitive) {
      throw new BindError(`output '${output}' must ${sensitive ? '' : 'not '}be marked sensitive — refusing`);
    }
    return entry.value;
  };

  // Object storage. A blob account means Azure, which has no S3 key pair.
  const S3 = ['substrate.blob_endpoint', 'blob_region', 'blob_access_key_id', 'blob_secret_access_key'];
  if (!isNil(entries.get('substrate.blob_account')?.value) || S3.every((n) => isNil(entries.get(n)?.value))) {
    omit('objectStore S3 keys and external object-store-secret-key: the stack has no S3 buckets');
    for (const target of ['objectStore.endpoint', 'objectStore.region', 'objectStore.accessKey']) unsourced.add(target);
  } else {
    const endpoint = need('substrate.blob_endpoint');
    const region = need('blob_region', false);
    const accessKey = need('blob_access_key_id', true);
    const secretKey = need('blob_secret_access_key', true);
    // The access key id is an identifier, not a credential: the stack marks it sensitive, the deployment declares it.
    for (const [target, value, from] of [['objectStore.endpoint', endpoint, 'substrate.blob_endpoint'], ['objectStore.region', region, 'blob_region'], ['objectStore.accessKey', accessKey, 'blob_access_key_id']]) {
      if (value === null) unsourced.add(target);
      else setFragment(target, value, from);
    }
    if (secretKey !== null) external('object-store-secret-key', secretKey, 'blob_secret_access_key');
  }

  const passwords = need('postgres_role_passwords', true);
  if (passwords === null) return;
  if (typeof passwords !== 'object' || Array.isArray(passwords)) throw new BindError('postgres_role_passwords is not a map keyed by role name');
  const { sections } = indexSecretInputs((secretInputs ?? '').split('\n'));
  const declared = (target) => {
    const [section, key] = target.split('.');
    const present = sections.get(section)?.keys.get(key);
    if (present?.nested) throw new BindError(`secret-inputs.yaml declares ${target} as a nested block, not a role name`);
    // A placeholder declares no role: the merge fills it with the stack's.
    const value = present && declaredValue(present);
    return value === undefined || isPlaceholder(value) ? fragment[section]?.[key] : value;
  };
  const bound = new Set();
  const password = (name, role) => {
    if (typeof passwords[role] !== 'string' || passwords[role] === '') {
      throw new BindError(`postgres_role_passwords has no password for role '${role}', which external '${name}' needs (roles: ${Object.keys(passwords).join(', ') || 'none'}) — list it in the stack's postgres_roles, or correct secret-inputs.yaml`);
    }
    bound.add(role);
    external(name, passwords[role], `postgres_role_passwords['${role}']`);
  };

  const app = declared('postgres.role');
  if (!app) throw new BindError('secret-inputs.yaml declares no postgres.role, so no password is known to be the application role\'s');
  password('infra-issued-postgres-role', app);
  for (const [name, target] of [['infra-issued-postgres-provisioner', 'postgres.provisionerRole'], ['infra-issued-temporal-postgres-role', 'temporal.postgresRole']]) {
    const role = declared(target);
    if (role) password(name, role);
    else omit(`external ${name}: secret-inputs.yaml declares no ${target} (a deployment that needs it must declare it here)`);
  }
  // The pool admin is optional on the stack, and its role is named after the shared biome database.
  const database = declared('postgres.sharedBiomeDatabase');
  if (database && `${database}_pool_admin` in passwords) password('infra-issued-postgres-pool-admin', `${database}_pool_admin`);
  else omit(`external infra-issued-postgres-pool-admin: ${database ? `postgres_role_passwords has no '${database}_pool_admin' (the stack's postgres_scoped_pool_admin)` : 'secret-inputs.yaml declares no postgres.sharedBiomeDatabase'}`);
  for (const role of Object.keys(passwords).filter((r) => !bound.has(r))) {
    report.ignored.push(`postgres_role_passwords['${role}']: no external reads this role's password`);
  }
}

/**
 * Bind a `terraform output -json` document. Pure: returns what would be
 * written plus the stderr report, throws BindError on any refusal.
 */
export function bind(doc, { identityClient: identityClientFlag = null, consumed = [], deployment = null, custody = null, secretInputs = null } = {}) {
  if (custody !== null && custody !== DeploymentCustody.OpenBao) {
    throw new BindError(`--deployment-custody '${custody}' is unknown; the only value is '${DeploymentCustody.OpenBao}'`);
  }
  const identityClient = identityClientFlag ?? DEFAULT_IDENTITY_CLIENT;
  if (doc === null || typeof doc !== 'object' || Array.isArray(doc)) {
    throw new BindError('expected the object `terraform output -json` prints (output name → { sensitive, type, value })');
  }
  const consumedSet = new Set(consumed);
  const report = { omitted: [], operator: [], ignored: [], written: [] };
  const fragment = {};
  const externals = {};
  // Fragment targets whose output gives no value: what a file still declares there is reported.
  const unsourced = new Set();

  // Flatten: top-level outputs, plus `substrate.<key>` for each key of the map.
  const entries = new Map();
  const rootLocal = readRootLocal(doc);
  for (const [name, out] of Object.entries(doc)) {
    if (name === ROOT_LOCAL_OUTPUT) continue;
    if (rootLocal.has(name)) {
      report.ignored.push(`${name}: root-local output declared in ${ROOT_LOCAL_OUTPUT}; not a stack binding`);
      continue;
    }
    if (out === null || typeof out !== 'object' || !('value' in out)) {
      throw new BindError(`output '${name}' is not a terraform output entry ({ sensitive, type, value })`);
    }
    if (name === 'substrate') {
      if (out.sensitive) throw new BindError('output substrate is marked sensitive; the binding contract carries no credentials by definition — refusing');
      if (isNil(out.value)) throw new BindError('output substrate is null; the binding contract map must exist to bind');
      if (typeof out.value !== 'object' || Array.isArray(out.value)) throw new BindError('output substrate is not a map');
      for (const [key, value] of Object.entries(out.value)) entries.set(`substrate.${key}`, { sensitive: false, value });
    } else {
      entries.set(name, { sensitive: Boolean(out.sensitive), value: out.value });
    }
  }

  const unknown = [...entries.keys()].filter((k) => !(k in DISPOSITIONS));
  if (unknown.length > 0) {
    throw new BindError(`unknown stack output(s): ${unknown.join(', ')} — classify each in DISPOSITIONS (tooling/bind/bind-outputs.mjs) before binding; nothing is dropped silently`);
  }
  for (const c of consumedSet) {
    if (!(c in DISPOSITIONS)) throw new BindError(`--consumed names '${c}', which is not a stack output this table knows`);
  }

  // In-platform IdP realm, or an external OIDC IdP? The stack models the realm
  // as one area (enable_identity_realm): disabled, it nulls substrate.keycloak_url,
  // substrate.realm_name and realm_client_secrets together. All three nil and not
  // declared --consumed = the deployment uses an external IdP, so the realm rows
  // are omitted. A mix of set and nil is partial realm data and is refused.
  const REALM_OUTPUTS = ['substrate.keycloak_url', 'substrate.realm_name', 'realm_client_secrets'];
  const realmSet = REALM_OUTPUTS.filter((n) => !isNil(entries.get(n)?.value));
  const realmMissing = REALM_OUTPUTS.filter((n) => isNil(entries.get(n)?.value) && !consumedSet.has(n));
  // No substrate map at all is the contract refusal below, not an IdP signal.
  const externalIdp = 'substrate' in doc && realmSet.length === 0 && REALM_OUTPUTS.every((n) => !consumedSet.has(n));
  if ('substrate' in doc && realmSet.length > 0 && realmMissing.length > 0) {
    throw new BindError(`partial identity-realm data: [${realmSet.join(', ')}] set but [${realmMissing.join(', ')}] null or absent — a deployment with an in-platform IdP realm needs all of them (or declare the missing ones --consumed); a deployment without one has none`);
  }
  if (externalIdp && identityClientFlag !== null) {
    throw new BindError(`--identity-client '${identityClientFlag}' is contradictory: this deployment declares no in-platform IdP realm (substrate.keycloak_url, substrate.realm_name and realm_client_secrets are all null or absent), so there is no identity client to bind`);
  }
  const realmRow = (name) => REALM_OUTPUTS.includes(name);

  // The fragment keys that REQUIRE an output; joined keys collect both halves.
  const joined = {};
  const setFragment = (target, value, from) => {
    const [section, key] = target.split('.');
    fragment[section] ??= {};
    fragment[section][key] = value;
    report.written.push(`${from} → secret-inputs ${target}`);
  };

  for (const [name, row] of Object.entries(DISPOSITIONS)) {
    const entry = entries.get(name);
    if (custody === DeploymentCustody.OpenBao && (OPENBAO_OUTPUTS.includes(name) || (name === 'substrate.blob_endpoint' && isNil(entries.get('substrate.blob_account')?.value)))) continue;
    if (externalIdp && realmRow(name)) {
      const what = row.disposition === Disposition.External ? `external ${row.name}` : row.target;
      if (row.disposition === Disposition.Fragment) unsourced.add(row.target);
      report.omitted.push(`${what} ← ${name} is null or absent (deployment uses an external OIDC identity provider, no in-platform IdP realm)`);
      continue;
    }
    switch (row.disposition) {
      case Disposition.Ignore: {
        if (entry) report.ignored.push(`${name}: ${row.reason}`);
        break;
      }
      case Disposition.Operator: {
        if (entry && !isNil(entry.value)) report.operator.push(`${name}: ${row.reason}`);
        break;
      }
      case Disposition.Fragment: {
        if (!entry) {
          if (name.startsWith('substrate.')) throw new BindError(`the binding contract lacks '${name}' — this document was not produced by a stack of this module set (docs/CONTRACTS.md § Binding contract)`);
          // terraform leaves a null root output out of the document, so an
          // absent optional fact is the null case.
          if (row.whenNull !== WhenNull.Omit) throw new BindError(`required stack output '${name}' is absent from the document — add it to the consumer root's outputs`);
          report.omitted.push(`${row.target} ← ${name} is absent from the document (${row.note})`);
          unsourced.add(row.target);
          break;
        }
        if (entry.sensitive) throw new BindError(`output '${name}' is marked sensitive but the table routes it to the committed secret-inputs fragment — refusing; fix the table or the output`);
        if (isNil(entry.value)) {
          if (row.whenNull === WhenNull.Omit || consumedSet.has(name)) {
            report.omitted.push(`${row.target} ← ${name} is null (${consumedSet.has(name) ? 'declared --consumed' : row.note})`);
            unsourced.add(row.target);
            break;
          }
          throw new BindError(`stack output '${name}' is null, and secret-inputs ${row.target} needs it. Either the area is disabled/consumed elsewhere — then declare it with --consumed ${name} and supply ${row.target} yourself — or the apply has not happened yet`);
        }
        if (row.onlyWith && isNil(entries.get(row.onlyWith)?.value)) {
          report.operator.push(`${name}: ${row.otherwise}`);
          unsourced.add(row.target);
          break;
        }
        if (row.ownDeploymentOnly && deployment !== null) {
          const own = entries.get('substrate.deployment_name')?.value ?? entries.get('deployment_name')?.value;
          if (deployment !== own) {
            if (consumedSet.has(name)) {
              report.omitted.push(`${row.target} ← ${name} names the stack's own deployment '${own}', not '${deployment}' (declared --consumed; declare ${row.target} for '${deployment}' yourself)`);
              break;
            }
            throw new BindError(`stack output '${name}' is '${entry.value}', derived for the stack's own deployment '${own ?? '(unnamed)'}', but this bind is for '${deployment}'. A shared substrate's containers belong to one deployment; binding them here would make '${deployment}' read and write them. Declare ${row.target} for '${deployment}' in its secret-inputs.yaml and pass --consumed ${name}`);
          }
        }
        if (row.target === 'keycloak.issuer') {
          joined[name] = String(entry.value);
          break;
        }
        setFragment(row.target, entry.value, name);
        break;
      }
      case Disposition.External: {
        if (!entry) {
          // A cloud that does not model the area declares no such output at
          // all (DigitalOcean has no redis_primary_key); that is the null case
          // one step earlier, and only an optional row may take it.
          if (row.whenNull === WhenNull.Omit) {
            report.omitted.push(`external ${row.name} ← ${name} is absent from the document (${row.note})`);
            break;
          }
          throw new BindError(`required stack output '${name}' is absent from the document — add it to the consumer root's outputs (it is the source of external '${row.name}')`);
        }
        if (!entry.sensitive) throw new BindError(`output '${name}' is not marked sensitive but the table routes it to the externals file — refusing; a credential the stack does not mark sensitive is a defect in the stack`);
        let value = entry.value;
        if (name === 'realm_client_secrets' && !isNil(value)) {
          if (typeof value !== 'object' || Array.isArray(value)) throw new BindError('realm_client_secrets is not a map keyed by realm_clients key');
          if (!(identityClient in value)) {
            throw new BindError(`realm_client_secrets has keys [${Object.keys(value).join(', ')}]; none is '${identityClient}' — pass --identity-client <the realm_clients key of the identity-api client>`);
          }
          value = value[identityClient];
          if (typeof value !== 'string' || value === '') {
            throw new BindError(`realm_client_secrets['${identityClient}'] is empty — a PUBLIC client has no secret, and the identity-api client must be CONFIDENTIAL`);
          }
        }
        if (isNil(value)) {
          if (row.whenNull === WhenNull.Omit || consumedSet.has(name)) {
            report.omitted.push(`external ${row.name} ← ${name} is null (${consumedSet.has(name) ? 'declared --consumed' : row.note})`);
            break;
          }
          throw new BindError(`stack output '${name}' is null, and external '${row.name}' needs it — declare --consumed ${name} and supply it yourself, or apply first`);
        }
        externals[row.name] = value;
        report.written.push(`${name} → externals ${row.name}`);
        break;
      }
      default:
        throw new BindError(`table row '${name}' has unknown disposition '${row.disposition}'`);
    }
  }

  if (joined['substrate.keycloak_url'] && joined['substrate.realm_name']) {
    const url = joined['substrate.keycloak_url'].replace(/\/+$/, '');
    setFragment('keycloak.issuer', `${url}/realms/${joined['substrate.realm_name']}`, 'substrate.keycloak_url + substrate.realm_name');
  }

  if (custody === DeploymentCustody.OpenBao) {
    bindOpenBaoCustody({ entries, consumedSet, secretInputs, fragment, externals, report, unsourced, setFragment });
  }

  return { fragment, externals, report, unsourced: [...unsourced].filter((target) => fragment[target.split('.')[0]]?.[target.split('.')[1]] === undefined) };
}

// ── CLI ──────────────────────────────────────────────────────────────────────

function parseArgs(argv) {
  const out = { from: null, secretInputs: null, externals: null, identityClient: null, consumed: [], deployment: null, custody: null };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    const next = () => {
      const v = argv[++i];
      if (v === undefined) throw new BindError(`${a} needs a value`);
      return v;
    };
    if (a === '--from') out.from = next();
    else if (a === '--secret-inputs') out.secretInputs = next();
    else if (a === '--externals') out.externals = next();
    else if (a === '--identity-client') out.identityClient = next();
    else if (a === '--deployment') out.deployment = next();
    else if (a === '--deployment-custody') out.custody = next();
    else if (a === '--consumed') out.consumed.push(...next().split(',').map((s) => s.trim()).filter(Boolean));
    else throw new BindError(`unknown argument ${a}`);
  }
  if (out.custody !== null && !(out.secretInputs && out.externals)) throw new BindError('--deployment-custody needs both --secret-inputs and --externals: it reads the role names from the first and writes the passwords to the second');
  if (!out.secretInputs && !out.externals) throw new BindError('nothing to write: pass --secret-inputs <path> and/or --externals <path>');
  return out;
}

function printReport(report) {
  const section = (title, lines) => {
    if (lines.length === 0) return;
    process.stderr.write(`${title}\n`);
    for (const l of lines) process.stderr.write(`  ${l}\n`);
  };
  section('written', report.written);
  section('dropped — the file carried the generated banner and was written whole without these (add again what you need)', report.dropped ?? []);
  if (report.merged) {
    section('merged: added to the existing file', report.merged.added);
    section(`merged: CHECK — a CA beside ${HOST_TARGET}`, report.merged.check);
    section('merged: already declared with the same value', report.merged.same);
    section('merged: REPLACED — the stack output owns this key', report.merged.replaced);
    section('merged: KEPT — the file declares a different value than the stack (the explicit key wins)', report.merged.kept);
    section('merged: KEPT — the stack gives no value for a key the file declares (left as declared: yours to maintain)', report.merged.unsourced);
  }
  section('omitted (null — supply yourself)', report.omitted);
  section('operator step (read with `terraform output -raw`, never written by this script)', report.operator);
  section('ignored (no consumer in the deployment root)', report.ignored);
}

/**
 * Write credentials to `target`, 0600 from the first byte: a new file beside
 * it, renamed over it, so a looser mode on an existing file never holds them.
 */
function writeSecretFile(target, text) {
  const temporary = `${target}.${randomUUID()}.tmp`;
  try {
    fs.writeFileSync(temporary, text, { encoding: 'utf8', mode: 0o600, flag: 'wx' });
    fs.chmodSync(temporary, 0o600);
    fs.renameSync(temporary, target);
  } finally {
    fs.rmSync(temporary, { force: true });
  }
}

export function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  const raw = args.from ? fs.readFileSync(args.from, 'utf8') : fs.readFileSync(0, 'utf8');
  let doc;
  try {
    doc = JSON.parse(raw);
  } catch {
    // Never the parser's own message: it quotes the input, which holds credentials.
    throw new BindError("input is not the JSON that 'terraform output -json' prints");
  }
  // A symlink is written through, so both its own directory and its target's must be outside.
  let externalsTarget = args.externals;
  if (args.externals) {
    assertOutsideWorkTree(args.externals);
    // Nowhere to judge and nowhere to write: renaming over the link would replace it.
    if (!fs.existsSync(args.externals) && fs.lstatSync(args.externals, { throwIfNoEntry: false })?.isSymbolicLink()) {
      throw new BindError(`--externals ${args.externals} is a symbolic link to a file that does not exist; create the target or remove the link`);
    }
    if (fs.existsSync(args.externals)) {
      externalsTarget = fs.realpathSync(args.externals);
      assertOutsideWorkTree(externalsTarget);
    }
  }
  const existing = args.secretInputs && fs.existsSync(args.secretInputs) ? fs.readFileSync(args.secretInputs, 'utf8') : null;
  const { fragment, externals, report, unsourced } = bind(doc, { identityClient: args.identityClient, consumed: args.consumed, deployment: args.deployment, custody: args.custody, secretInputs: existing });
  if (args.secretInputs) {
    const keyCount = Object.values(fragment).reduce((n, s) => n + Object.keys(s).length, 0);
    const ownFragment = existing?.startsWith(FRAGMENT_BANNER) ?? false;
    const absent = existing === null || existing.trim() === '';
    const lost = absent ? [] : lostByRewrite(existing, fragment);
    // A CA this stack has no value for was supplied by the owner: never dropped.
    const ownersCa = lost.includes(CA_TARGET) && unsourced.includes(CA_TARGET);
    if (absent || (ownFragment && args.custody === null && !ownersCa)) {
      // Absent, empty, or a prior fragment of this script's own: written whole.
      // Under custody without the header: what it holds must survive a later run without the option.
      fs.writeFileSync(args.secretInputs, toYamlFragment(fragment, { header: args.custody === null }), 'utf8');
      process.stderr.write(`wrote ${args.secretInputs} (${keyCount} key(s), no password or secret key)\n`);
      report.dropped = lost;
    } else {
      // A file somebody else wrote — the committed secret-inputs.yaml: MERGED,
      // every existing byte preserved; an explicit key wins over a derived one.
      // A prior fragment of this script's own reaches here under custody, or
      // when it holds a CA the owner added: the keys the owner added survive, the outputs own the derived ones, and
      // the header goes, so that no later run rewrites the file whole.
      const merged = mergeIntoSecretInputs(ownFragment ? withoutFragmentHeader(existing) : existing, fragment, { outputOwnsAll: ownFragment, unsourced });
      if (merged.text !== existing) fs.writeFileSync(args.secretInputs, merged.text, 'utf8');
      process.stderr.write(
        `merged into ${args.secretInputs}: ${merged.report.added.length} key(s) added, ${merged.report.same.length} already equal, ${merged.report.replaced.length} replaced, ${merged.report.kept.length} kept as declared (no password or secret key)\n`,
      );
      report.merged = merged.report;
    }
  }
  if (args.externals) {
    // JSON is YAML; the generator loads the file with a YAML parser.
    writeSecretFile(externalsTarget, `${JSON.stringify(externals, null, 2)}\n`);
    process.stderr.write(`wrote ${args.externals} (${Object.keys(externals).length} credential(s), mode 0600)\n`);
  }
  printReport(report);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    main();
  } catch (error) {
    if (error instanceof BindError) {
      process.stderr.write(`bind-outputs: ${error.message}\n`);
      process.exitCode = 1;
    } else {
      throw error;
    }
  }
}
