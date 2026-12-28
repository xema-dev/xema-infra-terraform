// node --test tooling/bind/
//
// Every case runs the REAL bind over the committed fixtures — one
// `terraform output -json` document per stack, carrying every output that
// stack declares. The fixtures are the contract's denominator: an output added
// to a stack without a DISPOSITIONS row is what `unknown output refused` is
// for, and adding it to a fixture without a row reddens `every fixture output has a row`.

import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { BindError, DISPOSITIONS, ROOT_LOCAL_OUTPUT, Disposition, assertOutsideWorkTree, bind, mergeIntoSecretInputs } from './bind-outputs.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT = path.join(HERE, 'bind-outputs.mjs');
const fixture = (cloud) => JSON.parse(fs.readFileSync(path.join(HERE, 'fixtures', `${cloud}.output.json`), 'utf8'));

/** Every string that sits under a `sensitive: true` output, recursively. */
function sensitiveStrings(doc) {
  const out = [];
  const walk = (v) => {
    if (typeof v === 'string') out.push(v);
    else if (v && typeof v === 'object') Object.values(v).forEach(walk);
  };
  for (const entry of Object.values(doc)) if (entry.sensitive) walk(entry.value);
  return out.filter((s) => s !== '');
}

for (const cloud of ['digitalocean', 'azure']) {
  test(`${cloud}: the fragment carries no sensitive value and the externals carry the credentials`, () => {
    const doc = fixture(cloud);
    const { fragment, externals, report } = bind(doc);
    const fragmentText = JSON.stringify(fragment);
    for (const secret of sensitiveStrings(doc)) {
      assert.ok(!fragmentText.includes(secret), `sensitive value reached the fragment: ${secret}`);
    }
    assert.equal(fragment.postgres.directHost, doc.substrate.value.postgres_host);
    assert.equal(fragment.postgres.directPort, doc.substrate.value.postgres_port);
    assert.equal(fragment.keycloak.issuer, `https://id.acme.example/realms/acme-prod`);
    assert.equal(externals['keycloak-identity-client-secret'], 'FIXTURE-IDENTITY-CLIENT-SECRET');
    // Operator-only credentials are named, never written.
    const externalsText = JSON.stringify(externals);
    assert.ok(!externalsText.includes('FIXTURE-ADMIN-PASSWORD'), 'postgres_uri must never be written');
    assert.ok(!externalsText.includes('KUBE-TOKEN') && !externalsText.includes('CLIENT-KEY'), 'kubeconfig must never be written');
    assert.ok(report.operator.some((l) => l.startsWith('postgres_uri:')), 'postgres_uri is reported as an operator step');
    assert.ok(report.operator.some((l) => l.startsWith('kubeconfig_raw:')));
  });
}

test('digitalocean: the null app role and cache are omitted loudly, not refused', () => {
  const { fragment, report } = bind(fixture('digitalocean'));
  assert.equal(fragment.postgres.role, undefined);
  assert.equal(fragment.redis, undefined);
  assert.ok(report.omitted.some((l) => l.startsWith('postgres.role ← substrate.postgres_app_role')));
  assert.ok(report.omitted.some((l) => l.startsWith('external redis-password ← redis_primary_key')));
});

test('azure: the app role, the cache and the redis key bind; blob and role passwords are classified, not written', () => {
  const doc = fixture('azure');
  const { fragment, externals, report } = bind(doc);
  assert.equal(fragment.postgres.role, 'acme_prod_app');
  assert.equal(fragment.redis.host, doc.substrate.value.redis_host);
  assert.equal(fragment.redis.port, 6380);
  assert.equal(externals['redis-password'], 'FIXTURE-REDIS-KEY');
  assert.deepEqual(Object.keys(externals).sort(), ['keycloak-identity-client-secret', 'redis-password']);
  // Role passwords are declared in the deployment's sealed secret surface and
  // reconciled into Postgres by a scripted path, so the stack's values are not
  // an authority and are IGNORED. This asserted `operator` while a hand-run
  // ALTER ROLE reconciled two competing sources; that path is removed.
  assert.ok(report.ignored.some((l) => l.startsWith('postgres_role_passwords:')));
  assert.ok(!report.operator.some((l) => l.startsWith('postgres_role_passwords:')));
  assert.ok(report.operator.some((l) => l.startsWith('blob_primary_access_key:')));
  assert.equal(fragment.objectStore.azureAccount, 'acmeprodblob');
  assert.equal(fragment.objectStore.azureBlobEndpoint, 'https://acmeprodblob.blob.core.windows.net/');
  assert.equal(fragment.objectStore.blobContainerPrefix, 'acme-prod');
  assert.ok(!JSON.stringify(fragment).includes('FIXTURE-BLOB-KEY'));
  assert.ok(!JSON.stringify(externals).includes('FIXTURE-BLOB-KEY'));
});

// ── a shared substrate: one stack, several deployments ──────────────────────
// The stack derives blob_container_prefix from its own deployment_name. Bound
// for another deployment it would hand that deployment the stack's containers.

test('shared substrate: the container prefix of the stack\'s own deployment is refused for another deployment', () => {
  const doc = fixture('azure');
  assert.equal(doc.substrate.value.deployment_name, 'acme-prod');
  assert.throws(() => bind(doc, { deployment: 'acme-dev' }), (e) => e instanceof BindError && /substrate\.blob_container_prefix/.test(e.message) && /'acme-prod'/.test(e.message) && /'acme-dev'/.test(e.message) && /--consumed substrate\.blob_container_prefix/.test(e.message));
});

test('shared substrate: declared --consumed, the prefix is omitted loudly; the account and endpoint still bind', () => {
  const { fragment, report } = bind(fixture('azure'), { deployment: 'acme-dev', consumed: ['substrate.blob_container_prefix'] });
  assert.equal(fragment.objectStore.blobContainerPrefix, undefined);
  assert.equal(fragment.objectStore.azureAccount, 'acmeprodblob');
  assert.equal(fragment.objectStore.azureBlobEndpoint, 'https://acmeprodblob.blob.core.windows.net/');
  assert.ok(report.omitted.some((l) => l.startsWith('objectStore.blobContainerPrefix ← substrate.blob_container_prefix') && l.includes("'acme-dev'")));
});

test('shared substrate: --deployment naming the stack\'s own deployment binds the prefix', () => {
  assert.equal(bind(fixture('azure'), { deployment: 'acme-prod' }).fragment.objectStore.blobContainerPrefix, 'acme-prod');
});

test('shared substrate: a stack with no deployment_name cannot prove the prefix is the bound deployment\'s', () => {
  const doc = fixture('azure');
  doc.substrate = { ...doc.substrate, value: { ...doc.substrate.value, deployment_name: null } };
  assert.throws(() => bind(doc, { deployment: 'acme-prod' }), /blob_container_prefix/);
});

test('digitalocean: the null Azure blob outputs bind no objectStore keys', () => {
  const { fragment } = bind(fixture('digitalocean'));
  assert.equal(fragment.objectStore, undefined);
});

test('upcloud: the same substrate keys as digitalocean; database binds, no realm, no credential written', () => {
  const doc = fixture('upcloud');
  assert.deepEqual(Object.keys(doc.substrate.value).sort(), Object.keys(fixture('digitalocean').substrate.value).sort());
  const { fragment, externals, report } = bind(doc);
  assert.equal(fragment.postgres.directHost, doc.substrate.value.postgres_host);
  assert.equal(fragment.postgres.directPort, doc.substrate.value.postgres_port);
  assert.equal(fragment.keycloak, undefined);
  assert.deepEqual(externals, {});
  const written = JSON.stringify(fragment) + JSON.stringify(externals);
  for (const secret of sensitiveStrings(doc)) assert.ok(!written.includes(secret), `sensitive value was written: ${secret}`);
  for (const n of ['postgres_uri', 'blob_access_key_id', 'blob_secret_access_key']) {
    assert.ok(report.operator.some((l) => l.startsWith(`${n}:`)), `${n} is reported as an operator step`);
  }
});

test('an S3 endpoint without a blob account is an operator step, never the Azure endpoint key', () => {
  const doc = fixture('upcloud');
  assert.ok(doc.substrate.value.blob_endpoint);
  const { fragment, report } = bind(doc);
  assert.equal(fragment.objectStore, undefined);
  assert.ok(report.operator.some((l) => l.startsWith('substrate.blob_endpoint:')));
});

test('an unknown output is refused by name', () => {
  const doc = fixture('digitalocean');
  doc.brand_new_thing = { sensitive: false, type: 'string', value: 'x' };
  assert.throws(() => bind(doc), (e) => e instanceof BindError && /unknown stack output\(s\): brand_new_thing/.test(e.message));
  const doc2 = fixture('digitalocean');
  doc2.substrate.value.brand_new_key = 'x';
  assert.throws(() => bind(doc2), /unknown stack output\(s\): substrate.brand_new_key/);
});

test('a required output the document lacks is refused naming the stack output', () => {
  const doc = fixture('digitalocean');
  delete doc.realm_client_secrets;
  assert.throws(() => bind(doc), /partial identity-realm data.*realm_client_secrets/);
  const doc2 = fixture('digitalocean');
  delete doc2.substrate;
  assert.throws(() => bind(doc2), /binding contract lacks 'substrate.postgres_host'/);
});

test('a required output that is null is refused unless declared consumed', () => {
  const doc = fixture('digitalocean');
  doc.substrate.value.postgres_host = null;
  assert.throws(() => bind(doc), /stack output 'substrate.postgres_host' is null, and secret-inputs postgres.directHost needs it/);
  const { fragment, report } = bind(doc, { consumed: ['substrate.postgres_host'] });
  assert.equal(fragment.postgres.directHost, undefined);
  assert.ok(report.omitted.some((l) => l.includes('declared --consumed')));
  assert.throws(() => bind(doc, { consumed: ['not_an_output'] }), /--consumed names 'not_an_output'/);
});

test('a sensitive output routed to the fragment is refused whatever the table says', () => {
  const doc = fixture('digitalocean');
  doc.postgres_host.sensitive = true; // top-level is ignored; the map is what binds, so mark via a fragment-routed output instead
  const doc2 = fixture('azure');
  doc2.redis_primary_key.sensitive = false;
  assert.throws(() => bind(doc2), /'redis_primary_key' is not marked sensitive but the table routes it to the externals file/);
  // The map itself marked sensitive is refused outright.
  const doc3 = fixture('digitalocean');
  doc3.substrate.sensitive = true;
  assert.throws(() => bind(doc3), /output substrate is marked sensitive/);
  bind(doc); // the ignored duplicate's flag changes nothing
});

test('the identity client is selected by key and a PUBLIC client is refused', () => {
  const doc = fixture('digitalocean');
  assert.throws(() => bind(doc, { identityClient: 'web' }), /realm_client_secrets\['web'\] is empty/);
  assert.throws(() => bind(doc, { identityClient: 'nope' }), /none is 'nope' — pass --identity-client/);
  doc.realm_client_secrets.value = { platform: 'S' };
  assert.equal(bind(doc, { identityClient: 'platform' }).externals['keycloak-identity-client-secret'], 'S');
});

test('every table row has a closed-set disposition and every fixture output has a row', () => {
  const known = new Set(Object.values(Disposition));
  for (const [name, row] of Object.entries(DISPOSITIONS)) assert.ok(known.has(row.disposition), `${name}: ${row.disposition}`);
  for (const cloud of ['digitalocean', 'azure', 'upcloud']) {
    const doc = fixture(cloud);
    for (const name of Object.keys(doc)) {
      if (name === 'substrate') for (const k of Object.keys(doc.substrate.value)) assert.ok(`substrate.${k}` in DISPOSITIONS, `substrate.${k}`);
      else assert.ok(name in DISPOSITIONS, name);
    }
  }
});

test('an externals path inside a git work tree is refused; one outside is not', () => {
  const inside = path.join(HERE, 'externals.json');
  assert.throws(() => assertOutsideWorkTree(inside), /inside a git work tree/);
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), 'bind-outside-'));
  try {
    assertOutsideWorkTree(path.join(outside, 'externals.json'));
  } finally {
    fs.rmSync(outside, { recursive: true, force: true });
  }
  // An unverifiable answer refuses too — git failing for any reason but "not a repository".
  assert.throws(
    () => assertOutsideWorkTree(path.join(os.tmpdir(), 'x.json'), () => { const e = new Error('boom'); e.status = 1; throw e; }),
    /cannot verify/,
  );
  assert.throws(() => assertOutsideWorkTree('/nonexistent-dir-xyz/x.json'), /directory does not exist/);
});

test('CLI: writes the fragment as YAML and the externals at 0600, and exits 1 on refusal', () => {
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), 'bind-cli-'));
  try {
    const fragmentPath = path.join(outside, 'fragment.yaml');
    const externalsPath = path.join(outside, 'externals.json');
    const run = spawnSync(process.execPath, [SCRIPT, '--from', path.join(HERE, 'fixtures', 'azure.output.json'), '--secret-inputs', fragmentPath, '--externals', externalsPath], { encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    const yamlText = fs.readFileSync(fragmentPath, 'utf8');
    assert.match(yamlText, /^postgres:\n  directHost: "acme-prod-pg\.postgres\.database\.azure\.com"\n  directPort: "5432"\n  caCertificate: ".*"\n  privateEndpointAddress: "10.20.30.4"\n  role: "acme_prod_app"\n/m);
    assert.match(yamlText, /^keycloak:\n  issuer: "https:\/\/id\.acme\.example\/realms\/acme-prod"\n/m);
    assert.ok(!yamlText.includes('FIXTURE'), 'no fixture credential in the fragment');
    assert.equal(fs.statSync(externalsPath).mode & 0o777, 0o600);
    assert.deepEqual(JSON.parse(fs.readFileSync(externalsPath, 'utf8')), { 'keycloak-identity-client-secret': 'FIXTURE-IDENTITY-CLIENT-SECRET', 'redis-password': 'FIXTURE-REDIS-KEY' });
    assert.match(run.stderr, /operator step/);

    const refused = spawnSync(process.execPath, [SCRIPT, '--from', path.join(HERE, 'fixtures', 'azure.output.json'), '--externals', path.join(HERE, 'externals.json')], { encoding: 'utf8' });
    assert.equal(refused.status, 1);
    assert.match(refused.stderr, /inside a git work tree/);
    assert.ok(!fs.existsSync(path.join(HERE, 'externals.json')));

    // stdin path
    const piped = spawnSync(process.execPath, [SCRIPT, '--secret-inputs', fragmentPath], { encoding: 'utf8', input: fs.readFileSync(path.join(HERE, 'fixtures', 'digitalocean.output.json'), 'utf8') });
    assert.equal(piped.status, 0, piped.stderr);
    assert.match(fs.readFileSync(fragmentPath, 'utf8'), /directPort: "25060"/);
  } finally {
    fs.rmSync(outside, { recursive: true, force: true });
  }
});

test('the test file itself sits in a work tree (positive control for the refusal)', () => {
  assert.equal(execFileSync('git', ['-C', HERE, 'rev-parse', '--is-inside-work-tree'], { encoding: 'utf8' }).trim(), 'true');
});

// ── THE BINDER TRAP (v0.6.1) ────────────────────────────────────────────────
// Aimed at the committed deployments/<d>/secret-inputs.yaml — the file every
// procedure names — --secret-inputs REPLACED it with the derived fragment (a
// 55-line hand file became 12 lines on the first customer). It MERGES now.

/** The shape a committed secret-inputs.yaml has: comments, blank lines, owner keys, sections the stack knows nothing about. */
const COMMITTED = `# secret-inputs for acme-prod — hand-authored; endpoints only, never a credential.
postgres:
  # the role the platform's databases are created for
  role: acme_prod_app
  directHost: pg.acme.internal      # the operator's alias; the stack disagrees
  directParams: sslmode=require

keycloak:
  issuer: "https://id.acme.example/realms/acme-prod"

llm:
  openaiBaseUrl: https://llm.acme.example/v1
  embeddingModel: Qwen/Qwen3-Embedding-8B
biomeFetcher:
  trustedOidcIssuer: https://token.actions.githubusercontent.com
  trustedPublishers: ''
`;

test('merge: every existing byte survives; missing derived keys are added in their section; a differing owner key is KEPT and reported; an equal one is `same`', () => {
  const { fragment } = bind(fixture('azure'));
  const { text, report } = mergeIntoSecretInputs(COMMITTED, fragment);
  // Nothing the owner wrote is lost — every original line is still there, in order.
  const original = COMMITTED.split('\n').filter((l) => l !== '');
  let cursor = 0;
  for (const line of text.split('\n')) if (line === original[cursor]) cursor += 1;
  assert.equal(cursor, original.length, `an original line was lost or reordered:\n${text}`);
  // Added: the keys the file lacked, appended at the END of their sections.
  assert.match(text, /^  directParams: sslmode=require\n  directPort: "5432"\n/m, 'directPort was not appended at the end of postgres:');
  assert.match(text, /^\nredis:\n  host: "acme-prod-redis\.redis\.cache\.windows\.net"\n  port: "6380"\n/m, 'the redis section was not appended after postgres:');
  assert.match(text, /^objectStore:\n  azureAccount: "acmeprodblob"\n  privateEndpointAddress: "10.20.30.5"\n  azureBlobEndpoint: "https:\/\/acmeprodblob\.blob\.core\.windows\.net\/"\n  blobContainerPrefix: "acme-prod"\n$/m, 'the objectStore section was not appended at the end of the file');
  assert.deepEqual(report.added.sort(), ['objectStore.azureAccount', 'objectStore.azureBlobEndpoint', 'objectStore.blobContainerPrefix', 'objectStore.privateEndpointAddress', 'postgres.directPort', 'postgres.privateEndpointAddress', 'redis.host', 'redis.port']);
  // Kept: the owner's directHost differs from the stack's — the explicit key wins, loudly.
  assert.equal(report.kept.length, 1);
  // The owner's host is another server than the stack's: no CA for it is added.
  assert.doesNotMatch(text, /caCertificate/);
  assert.match(report.kept[0], /^postgres\.directHost: the file declares "pg\.acme\.internal", the stack says "acme-prod-pg\.postgres\.database\.azure\.com" — the explicit key wins/);
  assert.match(text, /^  directHost: pg\.acme\.internal      # the operator's alias; the stack disagrees$/m);
  // Same: role and issuer are already declared with the stack's value (quoted or not).
  assert.deepEqual(report.same.sort(), ['keycloak.issuer', 'postgres.role']);
  // Idempotent: merging the result again changes nothing.
  const again = mergeIntoSecretInputs(text, fragment);
  assert.equal(again.text, text);
  assert.deepEqual(again.report.added, []);
});

test('merge: postgres.privateEndpointAddress is output-owned: a differing value is REPLACED and reported, never kept', () => {
  const { fragment } = bind(fixture('azure'));
  const stale = 'postgres:\n  role: acme_prod_app\n  privateEndpointAddress: 10.0.0.9  # typed by hand\n';
  const { text, report } = mergeIntoSecretInputs(stale, fragment);
  assert.match(text, /^  privateEndpointAddress: "10\.20\.30\.4"$/m);
  assert.doesNotMatch(text, /10\.0\.0\.9/);
  assert.deepEqual(report.replaced, ['postgres.privateEndpointAddress: the file declared "10.0.0.9", the stack output says "10.20.30.4" — replaced']);
  assert.ok(!report.kept.some((l) => l.startsWith('postgres.privateEndpointAddress')));
  // An equal value is `same`; merging again changes nothing.
  const again = mergeIntoSecretInputs(text, fragment);
  assert.equal(again.text, text);
  assert.ok(again.report.same.includes('postgres.privateEndpointAddress'));
});

test('merge: objectStore.privateEndpointAddress is output-owned: a differing value is REPLACED and reported', () => {
  const { fragment } = bind(fixture('azure'));
  const stale = 'objectStore:\n  privateEndpointAddress: 10.0.0.9  # typed by hand\n';
  const { text, report } = mergeIntoSecretInputs(stale, fragment);
  assert.match(text, /^  privateEndpointAddress: "10\.20\.30\.5"$/m);
  assert.ok(report.replaced.includes('objectStore.privateEndpointAddress: the file declared "10.0.0.9", the stack output says "10.20.30.5" — replaced'));
  const again = mergeIntoSecretInputs(text, fragment);
  assert.equal(again.text, text);
  assert.ok(again.report.same.includes('objectStore.privateEndpointAddress'));
});

test('bind: a null private endpoint address is omitted loudly; a published one is bound', () => {
  const none = bind(fixture('digitalocean'));
  assert.equal(none.fragment.postgres.privateEndpointAddress, undefined);
  assert.ok(none.report.omitted.some((l) => l.startsWith('postgres.privateEndpointAddress ← substrate.postgres_private_ip is null')));
  const azure = bind(fixture('azure'));
  assert.equal(azure.fragment.postgres.privateEndpointAddress, '10.20.30.4');
  assert.equal(azure.fragment.objectStore.privateEndpointAddress, '10.20.30.5');
  assert.equal(none.fragment.objectStore?.privateEndpointAddress, undefined);
  assert.ok(none.report.omitted.some((l) => l.startsWith('objectStore.privateEndpointAddress ← substrate.blob_private_ip is null')));
});

test('merge: a nested map or list under a key is kept whole, and new keys are appended after it', () => {
  const { fragment } = bind(fixture('azure'));
  const nested = 'postgres:\n  role: acme_prod_app\n  extensions:\n    biomes: [vector]\n    # trailing note\n  adoptRoles:\n  - a\n  - b\nllm:\n  models:\n    - a\n';
  const { text } = mergeIntoSecretInputs(nested, fragment);
  assert.ok(text.startsWith('postgres:\n  role: acme_prod_app\n  extensions:\n    biomes: [vector]\n    # trailing note\n  adoptRoles:\n  - a\n  - b\n  directHost: '), text);
  assert.match(text, /^llm:\n  models:\n    - a\n/m);
  assert.equal(mergeIntoSecretInputs(text, fragment).text, text);
  assert.throws(() => mergeIntoSecretInputs('postgres:\n  directHost:\n    a: b\n', fragment), /postgres\.directHost as a nested block/);
});

test('merge: a target section this merge cannot read (another indentation, say) is REFUSED by line', () => {
  const { fragment } = bind(fixture('azure'));
  assert.throws(() => mergeIntoSecretInputs('postgres:\n  role: r\n      deep: x\n', fragment), /cannot merge into section 'postgres'.*line\(s\) 3 are not/);
  assert.throws(() => mergeIntoSecretInputs('postgres:\n    role: r\n', fragment), /line\(s\) 2 are not/);
  assert.throws(() => mergeIntoSecretInputs('just a scalar\n', fragment), /not a section header/);
});

test('CLI: aimed at a committed secret-inputs.yaml, --secret-inputs MERGES (55 lines stay 55+); a prior fragment of its own is rewritten whole', () => {
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), 'bind-merge-'));
  try {
    const committed = path.join(outside, 'secret-inputs.yaml');
    fs.writeFileSync(committed, COMMITTED);
    const before = COMMITTED.split('\n').length;
    const run = spawnSync(process.execPath, [SCRIPT, '--from', path.join(HERE, 'fixtures', 'azure.output.json'), '--secret-inputs', committed], { encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    const after = fs.readFileSync(committed, 'utf8');
    assert.ok(after.split('\n').length > before, `the file shrank: ${before} → ${after.split('\n').length}`);
    assert.ok(after.startsWith('# secret-inputs for acme-prod'), 'the owner\'s header was replaced');
    assert.match(run.stderr, /merged into .*secret-inputs\.yaml: 8 key\(s\) added, 2 already equal, 0 replaced, 1 kept as declared/);
    assert.match(run.stderr, /KEPT — the file declares a different value/);

    // A prior fragment of the script's own is regenerated whole, as before.
    const fragmentPath = path.join(outside, 'fragment.yaml');
    spawnSync(process.execPath, [SCRIPT, '--from', path.join(HERE, 'fixtures', 'digitalocean.output.json'), '--secret-inputs', fragmentPath], { encoding: 'utf8' });
    const rerun = spawnSync(process.execPath, [SCRIPT, '--from', path.join(HERE, 'fixtures', 'azure.output.json'), '--secret-inputs', fragmentPath], { encoding: 'utf8' });
    assert.equal(rerun.status, 0, rerun.stderr);
    assert.match(rerun.stderr, /^wrote /m);
    assert.match(fs.readFileSync(fragmentPath, 'utf8'), /directPort: "5432"/);
    assert.doesNotMatch(fs.readFileSync(fragmentPath, 'utf8'), /25060/);

    // An unreadable target is refused and left byte-identical.
    const opaque = path.join(outside, 'opaque.yaml');
    fs.writeFileSync(opaque, 'postgres:\n  role: r\n      deep: x\n');
    const refused = spawnSync(process.execPath, [SCRIPT, '--from', path.join(HERE, 'fixtures', 'azure.output.json'), '--secret-inputs', opaque], { encoding: 'utf8' });
    assert.equal(refused.status, 1);
    assert.match(refused.stderr, /cannot merge into section 'postgres'/);
    assert.equal(fs.readFileSync(opaque, 'utf8'), 'postgres:\n  role: r\n      deep: x\n');
  } finally {
    fs.rmSync(outside, { recursive: true, force: true });
  }
});

// ── the deployer identity ────────────────────────────────────────────────────
//
// Both outputs are OPERATOR steps, and the test that matters is the negative
// one: a ServiceAccount kubeconfig is a credential, so it must reach NEITHER
// file this script writes. The positive half — that a document carrying them
// is classified rather than refused — is the regression guard for the table's
// own `unknown stack output(s)` throw, which fires on any output nobody
// classified and would otherwise break every consumer the day the stack grows
// the area.
for (const cloud of ['digitalocean', 'azure', 'upcloud']) {
  test(`${cloud}: the deployer kubeconfig is an operator step and reaches neither file`, () => {
    const doc = fixture(cloud);
    const { fragment, externals, report } = bind(doc);

    assert.ok(
      report.operator.some((line) => line.startsWith('deployer_kubeconfig:')),
      'deployer_kubeconfig is reported as an operator step',
    );
    const written = JSON.stringify(fragment) + JSON.stringify(externals);
    assert.ok(!written.includes('FIXTURE-DEPLOYER-TOKEN'), 'the deployer token reached a written file');
    assert.ok(!written.includes('kind: Config'), 'a kubeconfig reached a written file');
  });

  test(`${cloud}: cluster identity is an operator step — three facts, no context alias`, () => {
    const doc = fixture(cloud);
    const identity = doc.substrate.value.cluster_identity;
    assert.deepEqual(
      Object.keys(identity).sort(),
      ['ca_certificate_sha256', 'kube_system_namespace_uid', 'server'],
      'the identity is exactly the three facts a rename cannot satisfy',
    );
    assert.ok(
      !Object.keys(identity).some((key) => /context/.test(key)),
      'a context name is an alias and must not be part of the identity',
    );
    assert.match(identity.ca_certificate_sha256, /^[a-f0-9]{64}$/);

    const { fragment, report } = bind(doc);
    assert.ok(
      report.operator.some((line) => line.startsWith('substrate.cluster_identity:')),
      'substrate.cluster_identity is reported as an operator step',
    );
    assert.equal(fragment.clusterIdentity, undefined, 'the identity is not a secret input');
  });

  test(`${cloud}: the gateway parentRefs are an operator step, never a secret input`, () => {
    const doc = fixture(cloud);
    const { fragment, report } = bind(doc);
    assert.equal(fragment.gateway, undefined, 'the parentRef is not a secret input');
    const reported = report.operator.some((line) => line.startsWith('substrate.gateway:'));
    if (cloud === 'azure') {
      for (const [listener, ref] of Object.entries(doc.substrate.value.gateway.parent_refs)) {
        assert.deepEqual(Object.keys(ref).sort(), ['name', 'namespace', 'section_name']);
        assert.equal(ref.section_name, listener, 'each parentRef names its own listener');
      }
      assert.ok(reported, 'substrate.gateway is reported as an operator step');
    } else {
      assert.ok(!reported, 'a null gateway has nothing to report');
    }
  });
}

// ── per-deployment credential custody ───────────────────────────────────────

const withCustody = (extra = {}) => ({
  ...fixture('azure'),
  deployment_name: { sensitive: false, type: 'string', value: 'acme-prod' },
  custody_vault_urls: { sensitive: false, type: ['map', 'string'], value: { 'acme-prod': 'https://vault.acme.example', other: 'https://other.example' } },
  custody_broker_client_ids: { sensitive: false, type: ['map', 'string'], value: { 'acme-prod': 'client-1', other: 'client-2' } },
  ...extra,
});

test('custody: the fragment has no credentialCustody; deployment_name is ignored', () => {
  const { fragment, report } = bind(withCustody());
  assert.equal(fragment.credentialCustody, undefined);
  assert.ok(report.ignored.some((l) => l.startsWith('deployment_name:')));
});

test('custody: both outputs are operator steps naming hostCustody.credentialBroker', () => {
  const { report } = bind(withCustody());
  for (const name of ['custody_vault_urls', 'custody_broker_client_ids']) {
    const line = report.operator.find((l) => l.startsWith(`${name}:`));
    assert.ok(line, `${name} is an operator step`);
    assert.ok(line.includes('hostCustody.credentialBroker'));
  }
  assert.ok(report.operator.some((l) => l.startsWith('custody_vault_urls:') && l.includes('jq -r --arg d')));
});

test('custody: absent or null maps report nothing and write nothing', () => {
  const { fragment, report } = bind(withCustody({ custody_vault_urls: { sensitive: false, value: null } }));
  assert.equal(fragment.credentialCustody, undefined);
  assert.ok(!report.operator.some((l) => l.startsWith('custody_vault_urls:')));
  assert.ok(!bind(fixture('azure')).report.operator.some((l) => l.startsWith('custody_broker_client_ids:')));
});

// ── deployment without an in-platform IdP realm (external OIDC IdP) ─────────
const noRealm = () => {
  const doc = fixture('azure');
  doc.substrate.value.keycloak_url = null;
  doc.substrate.value.realm_name = null;
  doc.realm_client_secrets.value = null;
  return doc;
};

test('idp: realm present → issuer and identity client secret are emitted', () => {
  const { fragment, externals } = bind(fixture('azure'));
  assert.equal(fragment.keycloak.issuer, 'https://id.acme.example/realms/acme-prod');
  assert.equal(externals['keycloak-identity-client-secret'], 'FIXTURE-IDENTITY-CLIENT-SECRET');
});

test('idp: no realm at all → keycloak rows omitted loudly, not refused', () => {
  const { fragment, externals, report } = bind(noRealm());
  assert.equal(fragment.keycloak, undefined);
  assert.equal(externals['keycloak-identity-client-secret'], undefined);
  assert.ok(report.omitted.some((l) => l.startsWith('keycloak.issuer ← substrate.keycloak_url') && l.includes('external OIDC identity provider')));
  assert.ok(report.omitted.some((l) => l.startsWith('keycloak.issuer ← substrate.realm_name')));
  assert.ok(report.omitted.some((l) => l.startsWith('external keycloak-identity-client-secret ← realm_client_secrets')));
});

test('idp: partial realm data is refused (url without secrets, and secrets without url)', () => {
  const a = noRealm();
  a.substrate.value.keycloak_url = 'https://id.acme.example';
  a.substrate.value.realm_name = 'acme-prod';
  assert.throws(() => bind(a), (e) => e instanceof BindError && /partial identity-realm data/.test(e.message));
  const b = noRealm();
  b.realm_client_secrets.value = { 'identity-api': 'S' };
  assert.throws(() => bind(b), (e) => e instanceof BindError && /partial identity-realm data/.test(e.message));
});

test('idp: --identity-client for a deployment without a realm is refused', () => {
  assert.throws(() => bind(noRealm(), { identityClient: 'identity-api' }), (e) => e instanceof BindError && /contradictory/.test(e.message));
});

// ── every stack output field is classified (fails HERE, not in a consumer) ───
//
// Reads each stack's outputs.tf: every top-level `output "x"` and every key of
// the `substrate` object must have a DISPOSITIONS row.
const REPO = path.resolve(HERE, '..', '..');
for (const stack of ['azure', 'digitalocean', 'upcloud']) {
  test(`${stack}: every stack output and every substrate field has a disposition`, () => {
    const src = fs.readFileSync(path.join(REPO, 'stacks', stack, 'xema-substrate', 'outputs.tf'), 'utf8');
    const top = [...src.matchAll(/^output "([a-z0-9_]+)"/gm)].map((m) => m[1]);
    assert.ok(top.includes('substrate'), 'outputs.tf declares the substrate output');
    const block = src.slice(src.indexOf('output "substrate"'));
    const body = block.slice(block.indexOf('value = {') + 'value = {'.length);
    const keys = [];
    for (const line of body.split('\n')) {
      if (/^  \}/.test(line)) break; // end of the value object
      const m = /^    ([a-z0-9_]+)\s+=/.exec(line);
      if (m) keys.push(m[1]);
    }
    assert.ok(keys.length > 10, `parsed the substrate keys (${keys.length})`);
    const missing = [...top.filter((n) => n !== 'substrate'), ...keys.map((k) => `substrate.${k}`)].filter((n) => !(n in DISPOSITIONS));
    assert.deepEqual(missing, [], `classify in DISPOSITIONS: ${missing.join(', ')}`);
  });
}

test('azure: kubelet identity and container registry fields are classified as not-a-binding', () => {
  for (const n of ['kubelet_identity_object_id', 'container_registry_login_server', 'container_registry_id']) {
    assert.equal(DISPOSITIONS[`substrate.${n}`].disposition, Disposition.Ignore);
    assert.equal(DISPOSITIONS[n].disposition, Disposition.Ignore);
  }
  const { report } = bind(fixture('azure'));
  assert.ok(report.ignored.some((l) => l.startsWith('substrate.container_registry_id:')));
});

// ── root-local outputs ───────────────────────────────────────────────────────

const withRootLocal = (names, extra = {}) => {
  const doc = fixture('azure');
  doc.temporal_workflow_attester = { sensitive: false, type: 'string', value: 'x' };
  doc[ROOT_LOCAL_OUTPUT] = { sensitive: false, type: ['list', 'string'], value: names };
  return Object.assign(doc, extra);
};

test('a root output is refused unless the root declares it root-local', () => {
  const doc = fixture('azure');
  doc.temporal_workflow_attester = { sensitive: false, type: 'string', value: 'x' };
  assert.throws(() => bind(doc), /unknown stack output\(s\): temporal_workflow_attester/);
});

test('a declared root-local output binds and is reported ignored; the declaration itself is not an unknown', () => {
  const { report, fragment } = bind(withRootLocal(['temporal_workflow_attester']));
  assert.ok(report.ignored.some((l) => l.startsWith('temporal_workflow_attester:')));
  assert.deepEqual(fragment, bind(fixture('azure')).fragment);
});

test('an undeclared output is still refused beside declared ones', () => {
  const doc = withRootLocal(['temporal_workflow_attester'], { other_thing: { sensitive: false, type: 'string', value: 'y' } });
  assert.throws(() => bind(doc), /unknown stack output\(s\): other_thing/);
});

test('a root-local name colliding with a stack output is refused', () => {
  assert.throws(() => bind(withRootLocal(['postgres_host'])), /stack output name/);
  assert.throws(() => bind(withRootLocal(['substrate'])), /stack output name/);
});

test('a root-local name that is not an output of the root, a duplicate, itself, or a bad shape is refused', () => {
  assert.throws(() => bind(withRootLocal(['nope'])), /not an output of this root/);
  assert.throws(() => bind(withRootLocal(['temporal_workflow_attester', 'temporal_workflow_attester'])), /twice/);
  assert.throws(() => bind(withRootLocal([ROOT_LOCAL_OUTPUT])), /cannot list itself/);
  assert.throws(() => bind(withRootLocal('temporal_workflow_attester')), /list of non-empty/);
  const doc = withRootLocal(['temporal_workflow_attester']);
  doc[ROOT_LOCAL_OUTPUT].sensitive = true;
  assert.throws(() => bind(doc), /sensitive/);
});

// ── --deployment-custody openbao: Terraform authors the credentials ─────────

const INPUTS = `postgres:
  role: acme_prod_app
  provisionerRole: "acme_prod_provisioner" # quoted, with a comment
  sharedBiomeDatabase: acme_prod_biomes
  extensions:
    sharedBiomeDatabase: [vector]
temporal:
  postgresRole: acme_prod_temporal
`;
const ROLE_PASSWORDS = {
  acme_prod_app: 'FIXTURE-APP',
  acme_prod_provisioner: 'FIXTURE-PROVISIONER',
  acme_prod_temporal: 'FIXTURE-TEMPORAL',
  acme_prod_biomes_pool_admin: 'FIXTURE-POOL-ADMIN',
  acme_prod_other: 'FIXTURE-OTHER',
};
const custodyDoc = () => {
  const doc = fixture('upcloud');
  doc.postgres_role_passwords.value = { ...ROLE_PASSWORDS };
  return doc;
};
const OPENBAO = { custody: 'openbao', secretInputs: INPUTS };

test('openbao custody: passwords and the S3 secret key go to the externals under the reader\'s names, the S3 binding to objectStore', () => {
  const doc = custodyDoc();
  const { fragment, externals, report } = bind(doc, OPENBAO);
  assert.deepEqual(externals, {
    'object-store-secret-key': 'FIXTURE-BLOB-KEY',
    'infra-issued-postgres-role': 'FIXTURE-APP',
    'infra-issued-postgres-provisioner': 'FIXTURE-PROVISIONER',
    'infra-issued-temporal-postgres-role': 'FIXTURE-TEMPORAL',
    'infra-issued-postgres-pool-admin': 'FIXTURE-POOL-ADMIN',
  });
  assert.deepEqual(fragment.objectStore, { endpoint: doc.blob_endpoint.value, region: doc.blob_region.value, accessKey: 'FIXTURE-BLOB-KEY-ID' });
  const printed = JSON.stringify([fragment, report]);
  for (const secret of [...Object.values(ROLE_PASSWORDS), 'FIXTURE-BLOB-KEY"', 'FIXTURE-ADMIN-PASSWORD']) {
    assert.ok(!printed.includes(secret), `credential in the fragment or the report: ${secret}`);
  }
  assert.ok(report.ignored.some((l) => l.startsWith("postgres_role_passwords['acme_prod_other']")));
});

test('openbao custody: without the option a document with these values binds no credential and no objectStore key', () => {
  const { fragment, externals } = bind(custodyDoc(), { secretInputs: INPUTS });
  assert.deepEqual(externals, {});
  assert.equal(fragment.objectStore, undefined);
});

test('openbao custody: an undeclared provisioner, Temporal role or pool admin is omitted loudly', () => {
  const { externals, report } = bind(custodyDoc(), { custody: 'openbao', secretInputs: 'postgres:\n  role: acme_prod_app\n' });
  assert.deepEqual(Object.keys(externals).sort(), ['infra-issued-postgres-role', 'object-store-secret-key']);
  for (const name of ['provisioner', 'pool-admin']) assert.ok(report.omitted.some((l) => l.startsWith(`external infra-issued-postgres-${name}`)), name);
  assert.ok(report.omitted.some((l) => l.startsWith('external infra-issued-temporal-postgres-role')));
});

test('openbao custody: a placeholder role declares none: the stack\'s app role is taken, an optional one is omitted', () => {
  const stackRole = custodyDoc();
  stackRole.substrate.value.postgres_app_role = 'acme_prod_app';
  for (const unset of UNSET) {
    const secretInputs = `postgres:\n  role:${unset}\n  provisionerRole:${unset}\n  sharedBiomeDatabase:${unset}\ntemporal:\n  postgresRole:${unset}\n`;
    const { fragment, externals, report } = bind(stackRole, { custody: 'openbao', secretInputs });
    assert.equal(externals['infra-issued-postgres-role'], 'FIXTURE-APP', unset);
    assert.equal(fragment.postgres.role, 'acme_prod_app', unset);
    assert.deepEqual(Object.keys(externals).sort(), ['infra-issued-postgres-role', 'object-store-secret-key'], unset);
    for (const target of ['postgres.provisionerRole', 'temporal.postgresRole', 'postgres.sharedBiomeDatabase']) {
      assert.ok(report.omitted.some((line) => line.includes(`declares no ${target}`)), `${target}: ${unset}`);
    }
    // The stack gives no app role: a placeholder is still no role.
    assert.throws(() => bind(custodyDoc(), { custody: 'openbao', secretInputs }), /declares no postgres\.role/, unset);
  }
  // Quoted, it is the string.
  assert.throws(() => bind(stackRole, { custody: 'openbao', secretInputs: 'postgres:\n  role: "null"\n' }), /no password for role 'null'/);
});

test('openbao custody: a missing app role, a declared role without a password, and a missing output are refused', () => {
  assert.throws(() => bind(custodyDoc(), { custody: 'openbao' }), /declares no postgres\.role/);
  const noRole = custodyDoc();
  delete noRole.postgres_role_passwords.value.acme_prod_temporal;
  assert.throws(() => bind(noRole, OPENBAO), (e) => e instanceof BindError && /acme_prod_temporal/.test(e.message) && !e.message.includes('FIXTURE-'));
  const noRegion = custodyDoc();
  delete noRegion.blob_region;
  assert.throws(() => bind(noRegion, OPENBAO), /'blob_region' is absent/);
  assert.equal(bind(noRegion, { ...OPENBAO, consumed: ['blob_region'] }).fragment.objectStore.region, undefined);
  assert.throws(() => bind(custodyDoc(), { custody: 'vault' }), /unknown/);
});

test('openbao custody: without buckets no S3 key is written; a null keycloak_url beside a realm is still refused', () => {
  const doc = custodyDoc();
  doc.substrate.value.blob_endpoint = null;
  for (const n of ['blob_region', 'blob_access_key_id', 'blob_secret_access_key']) doc[n].value = null;
  const { fragment, externals } = bind(doc, OPENBAO);
  assert.equal(fragment.objectStore, undefined);
  assert.equal(externals['object-store-secret-key'], undefined);
  doc.substrate.value.realm_name = 'acme';
  assert.throws(() => bind(doc, OPENBAO), /partial identity-realm/);
});

test('openbao custody, CLI: needs both files; merges the S3 keys, replaces a stale access key and prints no credential', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bind-custody-'));
  const [from, inputs, externals] = ['outputs.json', 'secret-inputs.yaml', 'externals.json'].map((f) => path.join(dir, f));
  try {
    fs.writeFileSync(from, JSON.stringify(custodyDoc()));
    fs.writeFileSync(inputs, `${INPUTS}objectStore:\n  accessKey: acme-bucket\n`);
    const args = [SCRIPT, '--from', from, '--deployment-custody', 'openbao', '--secret-inputs', inputs];
    const alone = spawnSync(process.execPath, args, { encoding: 'utf8' });
    assert.equal(alone.status, 1);
    assert.match(alone.stderr, /needs both/);
    const run = spawnSync(process.execPath, [...args, '--externals', externals], { encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    assert.match(fs.readFileSync(inputs, 'utf8'), /accessKey: "FIXTURE-BLOB-KEY-ID"/);
    assert.equal(JSON.parse(fs.readFileSync(externals, 'utf8'))['infra-issued-postgres-role'], 'FIXTURE-APP');
    for (const secret of [...Object.values(ROLE_PASSWORDS), 'FIXTURE-BLOB-KEY\n']) {
      assert.ok(!(run.stdout + run.stderr).includes(secret) && !fs.readFileSync(inputs, 'utf8').includes(secret), secret);
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('openbao custody: Azure binds the role passwords and no S3 key', () => {
  const { fragment, externals, report } = bind(fixture('azure'), { custody: 'openbao', secretInputs: 'postgres:\n  role: acme_prod_app\n  provisionerRole: acme_prod_provisioner\n' });
  assert.equal(externals['infra-issued-postgres-role'], 'FIXTURE-APP-ROLE-PASSWORD');
  assert.equal(externals['infra-issued-postgres-provisioner'], 'FIXTURE-PROVISIONER-PASSWORD');
  assert.equal(externals['object-store-secret-key'], undefined);
  assert.equal(fragment.objectStore.accessKey, undefined);
  assert.ok(report.omitted.some((l) => l.startsWith('objectStore S3 keys')));
});

test('openbao custody: a credential output not marked sensitive, and a partial set of S3 outputs, are refused', () => {
  for (const name of ['blob_access_key_id', 'blob_secret_access_key', 'postgres_role_passwords']) {
    const doc = custodyDoc();
    doc[name].sensitive = false;
    assert.throws(() => bind(doc, OPENBAO), (e) => e instanceof BindError && e.message === `output '${name}' must be marked sensitive — refusing`);
  }
  for (const name of ['blob_region', 'blob_access_key_id', 'blob_secret_access_key']) {
    const doc = custodyDoc();
    doc[name].value = null;
    assert.throws(() => bind(doc, OPENBAO), new RegExp(`'${name}' is null`));
  }
});

test('openbao custody: DigitalOcean with buckets binds the region and the key pair', () => {
  const doc = fixture('digitalocean');
  doc.substrate.value.blob_endpoint = 'https://fra1.digitaloceanspaces.com';
  doc.blob_endpoint.value = doc.substrate.value.blob_endpoint;
  doc.blob_region.value = 'fra1';
  doc.blob_access_key_id.value = 'FIXTURE-SPACES-ID';
  doc.blob_secret_access_key.value = 'FIXTURE-SPACES-SECRET';
  doc.postgres_role_passwords.value = { acme_prod_app: 'FIXTURE-APP' };
  const { fragment, externals } = bind(doc, { custody: 'openbao', secretInputs: 'postgres:\n  role: acme_prod_app\n' });
  assert.deepEqual(fragment.objectStore, { endpoint: 'https://fra1.digitaloceanspaces.com', region: 'fra1', accessKey: 'FIXTURE-SPACES-ID' });
  assert.equal(externals['object-store-secret-key'], 'FIXTURE-SPACES-SECRET');
});

test('openbao custody, CLI: a prior fragment keeps the keys the owner added and takes the new output values', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bind-fragment-'));
  const [from, inputs, externals] = ['outputs.json', 'secret-inputs.yaml', 'externals.json'].map((f) => path.join(dir, f));
  try {
    const doc = custodyDoc();
    fs.writeFileSync(from, JSON.stringify(doc));
    assert.equal(spawnSync(process.execPath, [SCRIPT, '--from', from, '--secret-inputs', inputs], { encoding: 'utf8' }).status, 0);
    const first = fs.readFileSync(inputs, 'utf8').replace(/^postgres:\n/m, 'postgres:\n  role: acme_prod_app\n').replace(/directPort: "11550"/, 'directPort: "1"');
    fs.writeFileSync(inputs, `${first}temporal:\n  postgresRole: acme_prod_temporal\n`);
    fs.writeFileSync(externals, '{}', { mode: 0o644 });
    fs.chmodSync(externals, 0o644);
    const run = spawnSync(process.execPath, [SCRIPT, '--from', from, '--deployment-custody', 'openbao', '--secret-inputs', inputs, '--externals', externals], { encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    const after = fs.readFileSync(inputs, 'utf8');
    for (const kept of [/^  role: acme_prod_app$/m, /^  postgresRole: acme_prod_temporal$/m, /^  directPort: "11550"$/m]) assert.match(after, kept);
    assert.equal(fs.statSync(externals).mode & 0o777, 0o600);
    assert.equal(JSON.parse(fs.readFileSync(externals, 'utf8'))['infra-issued-temporal-postgres-role'], 'FIXTURE-TEMPORAL');
    assert.deepEqual(fs.readdirSync(dir).sort(), ['externals.json', 'outputs.json', 'secret-inputs.yaml']);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('CLI: input that is not JSON is refused without quoting it', () => {
  const run = spawnSync(process.execPath, [SCRIPT, '--secret-inputs', path.join(os.tmpdir(), 'bind-never-written.yaml')], { encoding: 'utf8', input: 'FIXTURE-SECRET-not-json' });
  assert.equal(run.status, 1);
  assert.doesNotMatch(run.stderr, /FIXTURE-SECRET/);
});

// ── what a custody run wrote survives a later run without the option ─────────

const BANNER = /^# (GENERATED by|No password or secret key|an identifier|Merge into|Credential-free)/m;

function inScratch(run) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bind-scratch-'));
  try {
    const [from, inputs, externals] = ['outputs.json', 'secret-inputs.yaml', 'externals.json'].map((f) => path.join(dir, f));
    const bindTo = (doc, ...args) => {
      fs.writeFileSync(from, JSON.stringify(doc));
      return spawnSync(process.execPath, [SCRIPT, '--from', from, ...args], { encoding: 'utf8' });
    };
    run({ dir, inputs, externals, bindTo, custody: ['--deployment-custody', 'openbao', '--secret-inputs', inputs, '--externals', externals], plain: ['--secret-inputs', inputs] });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

test('a custody merge into a prior fragment drops the header, so a plain run keeps the role names and the access key', () => {
  inScratch(({ inputs, bindTo, custody, plain }) => {
    assert.equal(bindTo(custodyDoc(), ...plain).status, 0);
    const own = fs.readFileSync(inputs, 'utf8')
      .replace(/^# No password[\s\S]*?only\.\n/m, '# Credential-free by construction: every value below came from a NON-sensitive stack output.\n# owner note\n')
      .replace(/^postgres:\n/m, 'postgres:\n  role: acme_prod_app\n');
    fs.writeFileSync(inputs, own);
    for (const args of [custody, plain]) {
      const run = bindTo(custodyDoc(), ...args);
      assert.equal(run.status, 0, run.stderr);
      const after = fs.readFileSync(inputs, 'utf8');
      assert.doesNotMatch(after, BANNER);
      assert.match(after, /^# owner note$/m);
      assert.match(after, /^  role: acme_prod_app$/m);
      assert.match(after, /^  accessKey: "FIXTURE-BLOB-KEY-ID"$/m);
    }
  });
});

test('a file a custody run writes new carries no header and is merged by the next plain run', () => {
  inScratch(({ inputs, bindTo, custody, plain }) => {
    const doc = custodyDoc();
    // The one fixture whose fragment names the app role itself.
    doc.substrate.value.postgres_app_role = 'acme_prod_app';
    assert.equal(bindTo(doc, ...custody).status, 0);
    assert.doesNotMatch(fs.readFileSync(inputs, 'utf8'), BANNER);
    fs.appendFileSync(inputs, 'temporal:\n  postgresRole: acme_prod_temporal\n');
    assert.equal(bindTo(doc, ...plain).status, 0);
    const after = fs.readFileSync(inputs, 'utf8');
    assert.match(after, /^  postgresRole: acme_prod_temporal$/m);
    assert.match(after, /^  accessKey: "FIXTURE-BLOB-KEY-ID"$/m);
  });
});

test('a key whose output became null is kept and reported by name, never by value', () => {
  inScratch(({ inputs, bindTo, custody, plain }) => {
    const doc = custodyDoc();
    assert.equal(bindTo(doc, ...plain).status, 0);
    fs.writeFileSync(inputs, fs.readFileSync(inputs, 'utf8').replace(/^postgres:\n/m, 'postgres:\n  role: acme_prod_app\n  privateEndpointAddress: "10.9.8.7"\n'));
    for (const name of ['blob_region', 'blob_access_key_id', 'blob_secret_access_key']) doc[name].value = null;
    doc.substrate.value.blob_endpoint = null;
    fs.appendFileSync(inputs, 'objectStore:\n  accessKey: STALE-KEY-ID\n');
    const run = bindTo(doc, ...custody);
    assert.equal(run.status, 0, run.stderr);
    const [, report] = run.stderr.split('the stack gives no value for a key the file declares');
    assert.match(report, /^  postgres\.privateEndpointAddress$/m);
    assert.match(report, /^  objectStore\.accessKey$/m);
    assert.ok(!run.stderr.includes('10.9.8.7') && !run.stderr.includes('STALE-KEY-ID'));
    assert.match(fs.readFileSync(inputs, 'utf8'), /privateEndpointAddress: "10\.9\.8\.7"/);
  });
});

test('an externals symlink is judged by its target: into a work tree refused, outside written through, dangling refused', () => {
  inScratch(({ dir, externals, bindTo }) => {
    const target = path.join(dir, 'kept.json');
    const into = bindTo(fixture('azure'), '--externals', externals);
    assert.equal(into.status, 0, into.stderr);
    fs.rmSync(externals);

    fs.symlinkSync(SCRIPT, externals);
    const before = fs.readFileSync(SCRIPT, 'utf8');
    const tracked = bindTo(fixture('azure'), '--externals', externals);
    assert.equal(tracked.status, 1);
    assert.match(tracked.stderr, /inside a git work tree/);
    assert.equal(fs.readFileSync(SCRIPT, 'utf8'), before);
    fs.rmSync(externals);

    fs.symlinkSync(target, externals);
    const dangling = bindTo(fixture('azure'), '--externals', externals);
    assert.equal(dangling.status, 1);
    assert.match(dangling.stderr, /symbolic link to a file that does not exist/);
    assert.ok(fs.lstatSync(externals).isSymbolicLink() && !fs.existsSync(target));

    fs.writeFileSync(target, '{}');
    const through = bindTo(fixture('azure'), '--externals', externals);
    assert.equal(through.status, 0, through.stderr);
    assert.ok(fs.lstatSync(externals).isSymbolicLink());
    assert.equal(JSON.parse(fs.readFileSync(target, 'utf8'))['redis-password'], 'FIXTURE-REDIS-KEY');
    assert.equal(fs.statSync(target).mode & 0o777, 0o600);
  });
});

const pem = (body) => `-----BEGIN CERTIFICATE-----\n${body}\n-----END CERTIFICATE-----\n`;
const blockOf = (header, value) => `  caCertificate: ${header}\n${value.trimEnd().split('\n').map((line) => `    ${line}\n`).join('')}`;

test('merge: the CA is output-owned, one line or block scalar: a rotated one is replaced whole, an equal one is left as written', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const replaced = `  caCertificate: ${JSON.stringify(pem('TkVX'))}\n`;
  const oneLine = mergeIntoSecretInputs(`postgres:\n  caCertificate: ${JSON.stringify(pem('T0xE'))}\n  role: r\n`, fragment);
  assert.ok(oneLine.text.includes(replaced) && !oneLine.text.includes('T0xE'), oneLine.text);
  for (const header of ['|', '|-', '|+', '|2', '| # pasted']) {
    const rotated = mergeIntoSecretInputs(`postgres:\n${blockOf(header, pem('T0xE'))}\n  role: r\nllm:\n  model: m\n`, fragment);
    assert.ok(rotated.text.includes(replaced), `${header}: ${rotated.text}`);
    assert.doesNotMatch(rotated.text, /T0xE|BEGIN CERTIFICATE-----$/m);
    assert.match(rotated.text, /^  role: r\n/m);
    assert.match(rotated.text, /^llm:\n  model: m\n$/m);
    assert.ok(rotated.report.replaced.some((line) => line.startsWith('postgres.caCertificate')));
    assert.equal(mergeIntoSecretInputs(rotated.text, fragment).text, rotated.text);

    // The block ends its section: keys are appended after it, not inside it.
    const same = `postgres:\n  role: r\n${blockOf(header, pem('TkVX'))}`;
    const equal = mergeIntoSecretInputs(same, fragment);
    assert.ok(equal.text.startsWith(`${same}  directHost: `), `${header}: ${equal.text}`);
    assert.ok(equal.report.same.includes('postgres.caCertificate'));
  }
});

test('merge: a block scalar under a key the owner wins is kept as written', () => {
  const { fragment } = bind(fixture('azure'));
  const written = 'postgres:\n  directHost: >-\n    pg.acme\n    .internal\n  note: |\n    # content, not a comment\n';
  const { text, report } = mergeIntoSecretInputs(written, fragment);
  assert.ok(text.startsWith(written), text);
  assert.match(report.kept[0], /^postgres\.directHost: the file declares "pg\.acme \.internal"/);
});

test('CLI: where the stack gives no CA, the one the owner wrote stays, in a merged file and under the banner', () => {
  const doc = fixture('upcloud');
  delete doc.postgres_ca_certificate;
  inScratch(({ inputs, bindTo, plain }) => {
    for (const banner of [false, true]) {
      fs.rmSync(inputs, { force: true });
      if (banner) assert.equal(bindTo(doc, ...plain).status, 0);
      else fs.writeFileSync(inputs, '# mine\npostgres:\n  role: r\n');
      fs.writeFileSync(inputs, fs.readFileSync(inputs, 'utf8').replace(/^postgres:\n/m, `postgres:\n${blockOf('|', pem('T1dO'))}`));
      for (let pass = 0; pass < 2; pass += 1) {
        const run = bindTo(doc, ...plain);
        assert.equal(run.status, 0, run.stderr);
        assert.ok(fs.readFileSync(inputs, 'utf8').includes(blockOf('|', pem('T1dO'))));
        assert.match(run.stderr, /gives no value for a key the file declares \(left as declared[^\n]*\n  postgres\.caCertificate$/m);
        assert.ok(!run.stderr.includes('T1dO'));
      }
    }
  });
});

test('CLI: a rewrite of its own fragment names every key and line it drops, never a value', () => {
  inScratch(({ inputs, bindTo, plain }) => {
    const doc = fixture('azure');
    assert.equal(bindTo(doc, ...plain).status, 0);
    assert.doesNotMatch(bindTo(doc, ...plain).stderr, /dropped/);
    fs.appendFileSync(inputs, 'temporal:\n  postgresRole: SECRETVALUE1\nextra:\n  nested:\n    a: SECRETVALUE2\n  "quoted": SECRETVALUE3\n');
    const written = fs.readFileSync(inputs, 'utf8').split('\n');
    const unread = written.findIndex((line) => line.includes('"quoted"')) + 1;
    const run = bindTo(doc, ...plain);
    assert.equal(run.status, 0, run.stderr);
    assert.ok(run.stderr.includes(`written whole without these (add again what you need)\n  temporal.postgresRole\n  extra.nested\n  line ${unread}\n`), run.stderr);
    assert.doesNotMatch(run.stderr, /SECRETVALUE/);
  });
});

test('merge: a rotated block scalar that ends the file, with a section still to append', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const only = { postgres: { caCertificate: fragment.postgres.caCertificate }, keycloak: fragment.keycloak };
  const { text } = mergeIntoSecretInputs(`postgres:\n${blockOf('|', pem('T0xE'))}`, only);
  assert.equal(text, `postgres:\n  caCertificate: ${JSON.stringify(pem('TkVX'))}\n\nkeycloak:\n  issuer: ${JSON.stringify(fragment.keycloak.issuer)}\n`);
});

test('merge: the CA stays with a host the owner keeps, and follows the stack with the stack\'s host', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const mine = JSON.stringify(pem('T0xE'));
  const file = (hostLine) => `postgres:\n${hostLine}  caCertificate: ${mine}\n`;

  const kept = mergeIntoSecretInputs(file('  directHost: pg.acme.internal\n'), fragment);
  assert.ok(kept.text.includes(`  caCertificate: ${mine}\n`), kept.text);
  assert.deepEqual(kept.report.replaced, []);
  assert.ok(kept.report.kept.some((line) => line.startsWith('postgres.caCertificate: kept as declared, because postgres.directHost')));
  // An alias of the stack's server is told how to get the new CA: deleting the key does not.
  assert.ok(kept.report.kept.some((line) => line.includes('write the new CA by hand') && line.includes(`set postgres.directHost to the stack's host, "${fragment.postgres.directHost}"`)));

  for (const hostLine of ['', `  directHost: ${fragment.postgres.directHost}\n`]) {
    assert.ok(!mergeIntoSecretInputs(file(hostLine), fragment).text.includes(mine), hostLine);
  }
  // The binder's own fragment: the host is replaced, so the CA is too.
  assert.ok(!mergeIntoSecretInputs(file('  directHost: pg.acme.internal\n'), fragment, { outputOwnsAll: true }).text.includes(mine));
});

test('merge: beside a host of the owner\'s, no CA of another server is added or written over theirs', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const mine = JSON.stringify(pem('T0xE'));
  const own = 'postgres:\n  directHost: pg.acme.internal\n';

  // The stack reports another host: nothing is added.
  const other = mergeIntoSecretInputs(own, fragment);
  assert.ok(!other.text.includes('caCertificate'), other.text);
  assert.ok(other.report.check.some((line) => line.startsWith('postgres.caCertificate: not added') && line.includes('write its CA as postgres.caCertificate by hand') && line.includes(fragment.postgres.directHost)));

  // Consume mode: the stack reports no host, only the CA of what it consumes.
  const consumed = { postgres: { caCertificate: fragment.postgres.caCertificate } };
  for (const options of [undefined, { outputOwnsAll: true }]) {
    const kept = mergeIntoSecretInputs(`${own}  caCertificate: ${mine}\n`, consumed, options);
    assert.ok(kept.text.includes(`  caCertificate: ${mine}\n`), kept.text);
    // A host in the binder's own fragment may be one it wrote: it is not called the owner's.
    assert.ok(kept.report.kept.some((line) => line.includes('the stack reports no host') && !line.includes('yours')));
  }
  const added = mergeIntoSecretInputs(own, consumed);
  assert.ok(added.text.includes(`  caCertificate: ${JSON.stringify(pem('TkVX'))}\n`), added.text);
  assert.ok(added.report.check.some((line) => line.startsWith('postgres.caCertificate: added')));
});

test('merge: beside a host of the owner\'s, an empty or UNFILLED CA declares none', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const consumed = { postgres: { caCertificate: fragment.postgres.caCertificate } };
  const own = 'postgres:\n  directHost: pg.acme.internal\n';
  const filled = `  caCertificate: ${JSON.stringify(pem('TkVX'))}\n`;

  for (const held of ['""', "''", '"UNFILLED:DATABASE-CA"', 'UNFILLED:DATABASE-CA # to fill', '|', 'null', '~ # to fill']) {
    const file = `${own}  caCertificate: ${held}\n  role: r\n`;

    const added = mergeIntoSecretInputs(file, consumed);
    assert.equal(added.text, `${own}${filled}  role: r\n`, held);
    assert.deepEqual(added.report.added, ['postgres.caCertificate'], held);
    assert.deepEqual(added.report.kept, [], held);
    assert.ok(added.report.check.some((line) => line.startsWith('postgres.caCertificate: added')), held);

    // The stack reports another host: its CA is not for this one.
    const other = mergeIntoSecretInputs(file, { postgres: { directHost: fragment.postgres.directHost, ...consumed.postgres } });
    assert.equal(other.text, file, held);
    assert.ok(other.report.check.some((line) => line.startsWith('postgres.caCertificate: not added')), held);
  }
});

// What an owner writes for "not filled in yet".
const UNSET = ['', ' # to fill', ' ""', " ''", ' "UNFILLED:DATABASE"', ' UNFILLED:DATABASE # to fill', ' null', ' Null', ' NULL # to fill', ' ~'];

test('merge: an empty or UNFILLED directHost is no host of the owner\'s: it is filled, and the CA follows the stack', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const stack = { postgres: { directHost: fragment.postgres.directHost, caCertificate: fragment.postgres.caCertificate } };
  const host = `  directHost: ${JSON.stringify(fragment.postgres.directHost)}\n`;
  const ca = `  caCertificate: ${JSON.stringify(pem('TkVX'))}\n`;

  for (const unset of UNSET) {
    const without = mergeIntoSecretInputs(`postgres:\n  directHost:${unset}\n  role: r\n`, stack);
    assert.equal(without.text, `postgres:\n${host}  role: r\n${ca}`, unset);
    assert.deepEqual(without.report.added, ['postgres.directHost', 'postgres.caCertificate'], unset);
    assert.deepEqual([without.report.kept, without.report.check], [[], []], unset);

    const stale = mergeIntoSecretInputs(`postgres:\n  directHost:${unset}\n  caCertificate: ${JSON.stringify(pem('T0xE'))}\n`, stack);
    assert.equal(stale.text, `postgres:\n${host}${ca}`, unset);
    assert.deepEqual([stale.report.kept, stale.report.check], [[], []], unset);
  }
});

test('merge: a key with no value is empty, not unreadable: every derived one is filled, once', () => {
  const doc = fixture('azure');
  doc.postgres_ca_certificate.value = pem('TkVX');
  const { fragment } = bind(doc);
  const keys = Object.keys(fragment.postgres);
  const file = `postgres:\n${keys.map((key) => `  ${key}:\n`).join('')}  note:\n`;

  const { text, report } = mergeIntoSecretInputs(file, { postgres: fragment.postgres });
  assert.equal(text, `postgres:\n${keys.map((key) => `  ${key}: ${JSON.stringify(String(fragment.postgres[key]))}\n`).join('')}  note:\n`);
  assert.deepEqual(report.added, keys.map((key) => `postgres.${key}`));
  assert.equal(mergeIntoSecretInputs(text, { postgres: fragment.postgres }).text, text);

  // Beside a host of the owner's: their host is kept, a bare CA declares none.
  const own = 'postgres:\n  directHost: pg.acme.internal\n  caCertificate:\n';
  const kept = mergeIntoSecretInputs(own, { postgres: { directHost: fragment.postgres.directHost, caCertificate: fragment.postgres.caCertificate } });
  assert.equal(kept.text, own);
  assert.ok(kept.report.kept[0].startsWith('postgres.directHost: the file declares "pg.acme.internal"'));
  assert.ok(kept.report.check.some((line) => line.startsWith('postgres.caCertificate: not added, because postgres.directHost is yours')));
  const consumed = mergeIntoSecretInputs(own, { postgres: { caCertificate: fragment.postgres.caCertificate } });
  assert.equal(consumed.text, `postgres:\n  directHost: pg.acme.internal\n  caCertificate: ${JSON.stringify(pem('TkVX'))}\n`);
});

test('merge: a bare key above lines that are not its block is still refused', () => {
  const { fragment } = bind(fixture('azure'));
  for (const under of [' directHost: x', '\t- x']) {
    assert.throws(() => mergeIntoSecretInputs(`postgres:\n  caCertificate:\n${under}\n`, fragment), /cannot merge into section 'postgres'[^\n]*line\(s\) 3 /);
  }
});

test('CLI: a CA added beside a declared host of a consumed database is printed under CHECK', () => {
  const doc = fixture('azure');
  doc.substrate.value.postgres_host = null;
  doc.substrate.value.postgres_port = null;
  inScratch(({ inputs, bindTo, plain }) => {
    fs.writeFileSync(inputs, 'postgres:\n  directHost: pg.acme.internal\n');
    const run = bindTo(doc, ...plain, '--consumed', 'substrate.postgres_host,substrate.postgres_port');
    assert.equal(run.status, 0, run.stderr);
    assert.match(run.stderr, /^merged: CHECK — a CA beside postgres\.directHost\n  postgres\.caCertificate: added; it is the CA of the database the stack consumes\. Check postgres\.directHost is that database/m);
    assert.ok(fs.readFileSync(inputs, 'utf8').includes(`  caCertificate: ${JSON.stringify(doc.postgres_ca_certificate.value)}\n`));
  });
});

// `terraform output -json` leaves a null root output out altogether.
test('the database CA is bound where the stack outputs one, and its absence is an omission', () => {
  const doc = fixture('digitalocean');
  const bound = bind(doc, { custody: undefined });
  assert.equal(bound.fragment.postgres.caCertificate, doc.postgres_ca_certificate.value);
  delete doc.postgres_ca_certificate;
  const without = bind(doc, { custody: undefined });
  assert.equal(without.fragment.postgres.caCertificate, undefined);
  assert.ok(without.report.omitted.some((line) => line.startsWith('postgres.caCertificate ← postgres_ca_certificate is absent')));
});
