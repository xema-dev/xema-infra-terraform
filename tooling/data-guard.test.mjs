// A data store must not be deleted because a name left a list or a module was
// counted out: each is guarded by prevent_destroy. Every module case applies
// with mock providers, then plans without the name, under each of tofu and
// terraform found on PATH (CI must have both). A stack is tested as a copy of
// itself, with the mocks of one of its own tests-mock files.
// The databases of modules/postgres-tenancy are
// tooling/postgres-tenancy-pooler-grants.test.mjs.
//
//   node --test tooling/data-guard.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, cpSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, delimiter, join, relative, resolve } from 'node:path';
import { after, describe, it } from 'node:test';

const repo = resolve(import.meta.dirname, '..');
const work = realpathSync(mkdtempSync(join(tmpdir(), 'data-guard-')));
after(() => rmSync(work, { recursive: true, force: true }));

// Each case is a root of its own: one download of a provider serves them all.
const plugins = process.env.TF_PLUGIN_CACHE_DIR ?? join(work, 'plugins');
mkdirSync(plugins, { recursive: true });

// A stack's apply runs psql in a provisioner, which no mock replaces.
const bin = join(work, 'bin');
mkdirSync(bin);
writeFileSync(join(bin, 'psql'), '#!/bin/sh\ncat >/dev/null\n');
chmodSync(join(bin, 'psql'), 0o755);
const PATH = `${bin}${delimiter}${process.env.PATH}`;

const knownEngines = ['tofu', 'terraform'];
const engines = knownEngines.filter((engine) => spawnSync(engine, ['version']).status === 0);

// `keep` and `drop` are the value of the variable `names` before and after.
const cases = [
  {
    name: 'a database of the DigitalOcean API',
    module: 'modules/providers/digitalocean/managed-postgres',
    providers: { digitalocean: 'digitalocean/digitalocean', postgresql: 'cyrilgdn/postgresql', external: 'hashicorp/external', random: 'hashicorp/random' },
    body: 'name = "acme-pg"\n  region = "fra1"\n  engine_version = "16"\n  size = "db-s-1vcpu-2gb"\n  databases = var.names',
    keep: ['a', 'b'],
    drop: ['a'],
    refused: ['digitalocean_database_db.this["b"]'],
  },
  {
    name: 'an Azure container',
    module: 'modules/providers/azure/object-bucket',
    providers: { azurerm: 'hashicorp/azurerm' },
    body: 'name = "acmeblob"\n  region = "westeurope"\n  containers = var.names',
    keep: ['aaa', 'bbb'],
    drop: ['aaa'],
    refused: ['azurerm_storage_container.this["bbb"]'],
  },
  {
    name: 'an UpCloud bucket',
    module: 'modules/providers/upcloud/object-bucket',
    providers: { upcloud: 'UpCloudLtd/upcloud' },
    each: 'for_each = var.names',
    body: 'name = "acme-${each.key}"\n  service_uuid = "00000000-0000-0000-0000-000000000000"',
    keep: ['a', 'b'],
    drop: ['a'],
    refused: ['upcloud_managed_object_storage_bucket.this'],
  },
  {
    name: 'the Azure state account',
    module: 'modules/providers/azure/state-bucket',
    providers: { azurerm: 'hashicorp/azurerm' },
    each: 'for_each = var.names',
    body: 'name = "acmetfstate"\n  region = "westeurope"',
    keep: ['state'],
    drop: [],
    refused: ['azurerm_storage_account.this'],
  },
  {
    // A plan stops at the account's refusal, so the container's own guard
    // answers in a copy of the module whose account has none.
    name: 'the Azure state container',
    module: 'modules/providers/azure/state-bucket',
    unguarded: 'azurerm_storage_account',
    providers: { azurerm: 'hashicorp/azurerm' },
    each: 'for_each = var.names',
    body: 'name = "acmetfstate"\n  region = "westeurope"',
    keep: ['state'],
    drop: [],
    refused: ['azurerm_storage_container.this'],
  },
  {
    name: 'the DigitalOcean state bucket',
    module: 'modules/providers/digitalocean/state-bucket',
    providers: { digitalocean: 'digitalocean/digitalocean' },
    each: 'for_each = var.names',
    body: 'name = "acme-tfstate"\n  region = "fra1"',
    keep: ['state'],
    drop: [],
    refused: ['digitalocean_spaces_bucket.this'],
  },
];

// The provider parses the account's id where the container names it.
const accountId = `\n  mock_resource "azurerm_storage_account" {\n    defaults = {\n      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/acme"\n    }\n  }\n`;

// A copy of the module in which one resource has lost its guard.
function copyWithout(dir, module, type) {
  const copy = join(dir, 'module');
  cpSync(join(repo, module), copy, { recursive: true, filter: (source) => !basename(source).startsWith('.terraform') });
  const main = join(copy, 'main.tf');
  const source = readFileSync(main, 'utf8');
  const changed = source.replace(new RegExp(`(resource "${type}" "this" \\{[^]*?)prevent_destroy = true`), '$1prevent_destroy = false');
  assert.notEqual(changed, source, `no guard to take from ${type}`);
  writeFileSync(main, changed);
  return copy;
}

function write(dir, { module, unguarded, providers, each = '', body }, { keep, drop }) {
  mkdirSync(join(dir, 'tests'), { recursive: true });
  const from = unguarded ? copyWithout(dir, module, unguarded) : join(repo, module);
  const required = Object.entries(providers).map(([name, source]) => `    ${name} = { source = "${source}" }`);
  writeFileSync(
    join(dir, 'main.tf'),
    `terraform {\n  required_providers {\n${required.join('\n')}\n  }\n}\n` +
      `variable "names" {\n  type = set(string)\n}\n` +
      `module "m" {\n  source = ${JSON.stringify(`./${relative(dir, from)}`)}\n  ${each}\n  ${body}\n}\n`,
  );
  writeFileSync(
    join(dir, 'tests', 'guard.tftest.hcl'),
    Object.keys(providers).filter((name) => name !== 'external').map((name) => `mock_provider "${name}" {${name === 'azurerm' ? accountId : ''}}\n`).join('') +
      `run "seed" {\n  variables {\n    names = ${JSON.stringify(keep)}\n  }\n}\n` +
      `run "drop" {\n  command = plan\n  variables {\n    names = ${JSON.stringify(drop)}\n  }\n}\n`,
  );
}

// Each claim is one database; `b` leaves.
const claims = (names) => JSON.stringify({ ext: { managed_databases: Object.fromEntries(names.map((name) => [name, { database: name }])) } });

const stacks = [
  { stack: 'stacks/azure/xema-substrate', mocks: 'private_endpoint_ips', refused: ['azurerm_postgresql_flexible_server_database.extension["ext/b"]'] },
  { stack: 'stacks/digitalocean/xema-substrate', mocks: 'substrate', refused: ['digitalocean_database_db.extension["ext/b"]'] },
];

// The stack itself is the configuration under test: its own providers are mocked.
function writeStack(dir, { stack, mocks }) {
  for (const path of ['modules', stack]) {
    cpSync(join(repo, path), join(dir, path), { recursive: true, filter: (source) => !basename(source).startsWith('.terraform') });
  }
  const preamble = readFileSync(join(repo, stack, 'tests-mock', `${mocks}.tftest.hcl`), 'utf8').split(/^run "/m)[0];
  mkdirSync(join(dir, stack, 'tests'));
  writeFileSync(
    join(dir, stack, 'tests', 'guard.tftest.hcl'),
    preamble +
      `run "seed" {\n  variables {\n    extensions = ${claims(['a', 'b'])}\n  }\n}\n` +
      `run "drop" {\n  command = plan\n  variables {\n    extensions = ${claims(['a'])}\n  }\n}\n`,
  );
  return join(dir, stack);
}

// The seed applies, and the plan after it is refused for each address.
function assertRefused(engine, dir, { refused }) {
  const run = (...args) => {
    const result = spawnSync(engine, [`-chdir=${dir}`, ...args], {
      encoding: 'utf8',
      maxBuffer: 1 << 26,
      env: { ...process.env, PATH, TF_PLUGIN_CACHE_DIR: plugins },
    });
    assert.ifError(result.error);
    return { status: result.status, output: `${result.stdout}${result.stderr}` };
  };
  const init = run('init', '-backend=false', '-input=false', '-no-color');
  assert.equal(init.status, 0, init.output);
  const test = run('test', '-json');
  assert.notEqual(test.status, 0, test.output);
  const events = test.output.split('\n').filter((line) => line.startsWith('{')).map((line) => JSON.parse(line));
  const seed = events.find((event) => event.test_run?.run === 'seed' && event.test_run.status);
  assert.equal(seed?.test_run.status, 'pass', test.output);
  // The errors of the plan alone: the teardown that follows refuses too.
  const refusal = events
    .filter((event) => event['@testrun'] === 'drop' && event.diagnostic?.severity === 'error')
    .map((event) => `${event.diagnostic.summary} ${event.diagnostic.detail}`.replace(/\s+/g, ' '))
    .join('\n');
  assert.match(refusal, /cannot be destroyed/, test.output);
  for (const address of refused) assert.ok(refusal.includes(address), `${address} is not refused:\n${test.output}`);
}

for (const engine of knownEngines) {
  describe(engine, { skip: !engines.includes(engine) && !process.env.CI }, () => {
    for (const guarded of cases) {
      it(`refuses a plan that would delete ${guarded.name}`, () => {
        const dir = join(work, engine, guarded.name.replaceAll(' ', '-'));
        write(dir, guarded, guarded);
        assertRefused(engine, dir, guarded);
      });
    }
    for (const guarded of stacks) {
      it(`refuses a plan that would delete an extension database of ${guarded.stack}`, () => {
        const dir = writeStack(join(work, engine, guarded.stack.replaceAll('/', '-')), guarded);
        assertRefused(engine, dir, guarded);
      });
    }
  });
}
