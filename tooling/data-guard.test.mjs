// A data store must not be deleted because a name left a list or a module was
// counted out: each is guarded by prevent_destroy. Every module case applies
// with mock providers, then plans without the name, under each of tofu and
// terraform found on PATH (CI must have both). The stacks' extension databases
// are read from the source: planning a whole stack with mocks takes minutes.
// The databases of modules/postgres-tenancy are
// tooling/postgres-tenancy-pooler-grants.test.mjs.
//
//   node --test tooling/data-guard.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative, resolve } from 'node:path';
import { after, describe, it } from 'node:test';

const repo = resolve(import.meta.dirname, '..');
const work = realpathSync(mkdtempSync(join(tmpdir(), 'data-guard-')));
after(() => rmSync(work, { recursive: true, force: true }));

// Each case is a root of its own: one download of a provider serves them all.
const plugins = process.env.TF_PLUGIN_CACHE_DIR ?? join(work, 'plugins');
mkdirSync(plugins, { recursive: true });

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
    name: 'the Azure state account and container',
    module: 'modules/providers/azure/state-bucket',
    providers: { azurerm: 'hashicorp/azurerm' },
    each: 'for_each = var.names',
    body: 'name = "acmetfstate"\n  region = "westeurope"',
    keep: ['state'],
    drop: [],
    // The container depends on the account, so a plan may stop at the account:
    // its own guard is read from the source below.
    refused: ['azurerm_storage_account.this'],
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

function write(dir, { module, providers, each = '', body }, { keep, drop }) {
  mkdirSync(join(dir, 'tests'), { recursive: true });
  const required = Object.entries(providers).map(([name, source]) => `    ${name} = { source = "${source}" }`);
  writeFileSync(
    join(dir, 'main.tf'),
    `terraform {\n  required_providers {\n${required.join('\n')}\n  }\n}\n` +
      `variable "names" {\n  type = set(string)\n}\n` +
      `module "m" {\n  source = ${JSON.stringify(relative(dir, join(repo, module)))}\n  ${each}\n  ${body}\n}\n`,
  );
  writeFileSync(
    join(dir, 'tests', 'guard.tftest.hcl'),
    Object.keys(providers).filter((name) => name !== 'external').map((name) => `mock_provider "${name}" {${name === 'azurerm' ? accountId : ''}}\n`).join('') +
      `run "seed" {\n  variables {\n    names = ${JSON.stringify(keep)}\n  }\n}\n` +
      `run "drop" {\n  command = plan\n  variables {\n    names = ${JSON.stringify(drop)}\n  }\n}\n`,
  );
}

for (const engine of knownEngines) {
  describe(engine, { skip: !engines.includes(engine) && !process.env.CI }, () => {
    for (const guarded of cases) {
      it(`refuses a plan that would delete ${guarded.name}`, () => {
        const dir = join(work, engine, guarded.module.replaceAll('/', '-'));
        write(dir, guarded, guarded);
        const run = (...args) => {
          const result = spawnSync(engine, [`-chdir=${dir}`, ...args], {
            encoding: 'utf8',
            maxBuffer: 1 << 26,
            env: { ...process.env, TF_PLUGIN_CACHE_DIR: plugins },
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
        for (const address of guarded.refused) assert.ok(refusal.includes(address), `${address} is not refused:\n${test.output}`);
      });
    }
  });
}

// What no plan above can show alone.
describe('the guards read from the source', () => {
  for (const [file, type, name] of [
    ['stacks/azure/xema-substrate/extensions.tf', 'azurerm_postgresql_flexible_server_database', 'extension'],
    ['stacks/digitalocean/xema-substrate/extensions.tf', 'digitalocean_database_db', 'extension'],
    ['modules/providers/azure/state-bucket/main.tf', 'azurerm_storage_container', 'this'],
  ]) {
    it(`${file} guards ${type}.${name}`, () => {
      const source = readFileSync(join(repo, file), 'utf8');
      const block = source.split(/^(?=resource )/m).find((part) => part.startsWith(`resource "${type}" "${name}"`));
      assert.ok(block, `no ${type}.${name}`);
      assert.match(block.split(/^}/m)[0], /^\s+prevent_destroy = true\b/m);
    });
  }
});
