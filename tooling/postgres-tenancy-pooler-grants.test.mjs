// The behaviour of the pooler auth steps of modules/postgres-tenancy, with a
// stub `psql` on PATH. What an operator sees, and the order of the two steps,
// come from a real apply: with no roles and no databases the postgresql
// provider manages nothing, so no server is reached, and `tofu test` shows no
// provisioner output. What a replaced role does comes from `plan
// -refresh=false` with the real provider over a state that already holds the
// roles: a mock provider keeps the id through a replacement, so it cannot show
// it. The cases run under each of tofu and terraform found on PATH, except the
// one that reads provisioner expressions from the plan JSON, which runs under
// terraform only; CI must have both.
//
//   node --test tooling/postgres-tenancy-pooler-grants.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  chmodSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, join, resolve } from 'node:path';
import { after, before, describe, it } from 'node:test';

const moduleDir = resolve(import.meta.dirname, '../modules/postgres-tenancy');
const password = 'not-a-real-password';

const work = mkdtempSync(join(tmpdir(), 'pooler-grants-'));
const bin = join(work, 'bin');
const scratch = join(work, 'tmp');

const knownEngines = [
  { bin: 'tofu', registry: 'registry.opentofu.org' },
  { bin: 'terraform', registry: 'registry.terraform.io' },
];
const engines = knownEngines.filter(({ bin }) => spawnSync(bin, ['version']).status === 0);

const stubPsql = `#!/bin/sh
sql=$(cat)
call() { [ -z "$STUB_LOG" ] || echo "$1 umask=$(umask) options=$PGOPTIONS" >>"$STUB_LOG"; }
case "$sql" in
  *pg_database*) call grants; [ -n "$STUB_DATABASE_MISSING" ] || echo "\${STUB_OWNER:+other }\${STUB_OWNER:-expected}" ;;
  *auth-objects*)
    # Slow, so a grant step that does not wait for this one overtakes it.
    [ -z "$STUB_SLOW_AUTH" ] || sleep 5
    call auth
    echo 'psql:<stdin>:3: WARNING:  login creator acme_dev does not exist' >&2 ;;
  *)
    call grants
    if [ -n "$STUB_SIGNAL" ]; then kill -s TERM "$PPID"; exit 0; fi
    if [ -n "$STUB_ERROR" ]; then echo "psql:<stdin>:2: ERROR:  $STUB_ERROR" >&2; exit 3; fi
    echo 'psql:<stdin>:3: WARNING:  login creator acme_dev does not exist' >&2 ;;
esac
`;

function rootModule(sql, extra = '', managed = []) {
  return `
terraform {
  required_providers {
    # Pinned: the state written below assumes this provider's schema_version 0.
    postgresql = { source = "cyrilgdn/postgresql", version = "1.27.0" }
  }
}

provider "postgresql" {
  host      = "db.internal.example"
  superuser = false
}

module "tenancy" {
  source = ${JSON.stringify(moduleDir)}

  connecting_role     = "admin"
  connecting_password = ${JSON.stringify(password)}
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = ${JSON.stringify(managed.map((role) => `${role}_biomes`))}
  roles               = ${JSON.stringify(managed)}

  pooler_auth_grants = {
    owner    = "acme_dev_pooler_auth_owner"
    database = "acme_dev_pooler_auth"
    sql      = ${JSON.stringify(sql)}
  }
${extra}
}
`;
}

function engineRun(engine, args, env, dir) {
  const run = spawnSync(engine, [`-chdir=${dir}`, ...args, '-no-color'], {
    encoding: 'utf8',
    env: { ...process.env, PATH: `${bin}${delimiter}${process.env.PATH}`, TMPDIR: scratch, ...env },
  });
  assert.ifError(run.error);
  return { status: run.status, output: `${run.stdout}${run.stderr}` };
}

const poolerAuth = `
  pooler_auth = {
    auth_user        = "acme_dev_pooler_auth"
    owner            = "acme_dev_pooler_auth_owner"
    database         = "acme_dev_pooler_auth"
    connection_limit = 3
    bootstrap_sql    = "SELECT 'auth-objects';"
    database_sql     = "SELECT 'auth-objects';"
  }
  pooler_auth_password = ${JSON.stringify(password)}
`;

const leftovers = () => readdirSync(scratch).filter((name) => name.startsWith('xema-'));

after(() => rmSync(work, { recursive: true, force: true }));

before(() => {
  for (const dir of [bin, scratch]) mkdirSync(dir);
  writeFileSync(join(bin, 'psql'), stubPsql);
  chmodSync(join(bin, 'psql'), 0o755);
});

it('has tofu or terraform to run with, and both in CI', () => {
  assert.notEqual(engines.length, 0, 'neither tofu nor terraform is on PATH');
  if (process.env.CI) assert.deepEqual(engines, knownEngines, 'CI must run every case under tofu and terraform');
});

for (const { bin: engine, registry } of engines) describe(engine, () => {
  const root = join(work, `${engine}-root`);
  const replaceRoot = join(work, `${engine}-replace`);
  const calls = join(work, `${engine}-psql.log`);
  const tofu = (args, env = {}, dir = root) => engineRun(engine, args, env, dir);

  function apply(sql, env, extra) {
    writeFileSync(join(root, 'main.tf'), rootModule(sql, extra));
    return tofu(['apply', '-auto-approve', '-input=false'], env);
  }

  describe('postgres-tenancy pooler auth steps', () => {
    before(() => {
      mkdirSync(root);
      writeFileSync(join(root, 'main.tf'), rootModule('SELECT 1;'));
      const init = tofu(['init', '-input=false']);
      assert.equal(init.status, 0, init.output);
    });

    it('prints a skipped creator as a WARN line and leaves no file behind', () => {
      const run = apply('SELECT 1;');
      assert.equal(run.status, 0, run.output);
      assert.match(run.output, /WARN postgres-tenancy: .*WARNING: {2}login creator acme_dev does not exist/);
      assert.ok(!run.output.includes(password));
      assert.deepEqual(leftovers(), []);
    });

    it('runs no step when nothing changed', () => {
      const run = apply('SELECT 1;');
      assert.equal(run.status, 0, run.output);
      assert.match(run.output, /0 added, 0 changed, 0 destroyed/);
      assert.doesNotMatch(run.output, /WARN postgres-tenancy/);
    });

    it('warns and succeeds when the auth database does not exist yet', () => {
      const run = apply('SELECT 2;', { STUB_DATABASE_MISSING: '1' });
      assert.equal(run.status, 0, run.output);
      assert.match(run.output, /WARN postgres-tenancy: the auth database acme_dev_pooler_auth does not exist yet/);
      assert.doesNotMatch(run.output, /WARNING:/);
    });

    it('sends search_path=pg_catalog on every connection of both steps', () => {
      const log = join(work, `${engine}-options.log`);
      const run = apply('SELECT 6;', { STUB_LOG: log, PGOPTIONS: '-c search_path=public' }, poolerAuth);
      assert.equal(run.status, 0, run.output);
      const lines = readFileSync(log, 'utf8').trim().split('\n');
      assert.deepEqual(
        lines.map((line) => line.split(' ')[0]),
        ['auth', 'auth', 'grants', 'grants'],
      );
      for (const line of lines) assert.match(line, / options=-c search_path=pg_catalog$/);
    });

    for (const [label, owner] of [
      ['another role', 'someone_else'],
      ['a dropped role', 'unknown (OID=16999)'],
    ]) {
      it(`fails before connecting to an auth database owned by ${label}`, () => {
        const log = join(work, `${engine}-${owner.length}.log`);
        const run = apply(`SELECT '${label}';`, { STUB_LOG: log, STUB_OWNER: owner });
        assert.notEqual(run.status, 0, run.output);
        // The engine wraps a long error line.
        const output = run.output.replace(/[\s│]+/g, ' ');
        assert.ok(
          output.includes(`the auth database acme_dev_pooler_auth is owned by ${owner}, not by acme_dev_pooler_auth_owner`),
          run.output,
        );
        // The owner lookup is the only call.
        assert.equal(readFileSync(log, 'utf8').trim().split('\n').length, 1);
        assert.ok(!run.output.includes(password));
        assert.deepEqual(leftovers(), []);
      });
    }

    it("fails the apply with psql's error", () => {
      const run = apply('SELECT 3;', { STUB_ERROR: 'permission denied to set role' });
      assert.notEqual(run.status, 0, run.output);
      assert.match(run.output, /permission denied to set\s+role/);
      assert.ok(!run.output.includes(password));
    });

    it('runs the auth objects before the grants and prints its warnings, from owner-only files', () => {
      const run = apply('SELECT 4;', { STUB_LOG: calls, STUB_SLOW_AUTH: '1' }, poolerAuth);
      assert.equal(run.status, 0, run.output);
      assert.match(run.output, /module\.tenancy\.terraform_data\.pooler_auth\[0\] \(local-exec\): WARN postgres-tenancy:/);
      assert.ok(!run.output.includes(password));
      const lines = readFileSync(calls, 'utf8').trim().split('\n');
      // Bootstrap and database SQL, then the owner lookup and the grants.
      assert.deepEqual(
        lines.map((line) => line.split(' ')[0]),
        ['auth', 'auth', 'grants', 'grants'],
      );
      for (const line of lines) assert.match(line, / umask=0?077 /);
      assert.deepEqual(leftovers(), []);
    });

    it('removes the warnings file when the step is signalled', () => {
      const run = apply('SELECT 5;', { STUB_SIGNAL: '1' });
      assert.notEqual(run.status, 0, run.output);
      assert.match(run.output, /signal: terminated/);
      assert.deepEqual(leftovers(), []);
    });

  });

  // The grant step's state comes from a real apply with no roles; the roles and the
  // pool admin are then written into it as a server would have left them.
  describe('postgres-tenancy pooler grant step', () => {
    const admin = 'acme_dev_biomes_pool_admin';
    const withRoles = rootModule(
      'SELECT 1;',
      `
    database_owners            = { acme_dev_biomes = "acme_dev" }
    scoped_pool_admin          = { database = "acme_dev_biomes" }
    scoped_pool_admin_password = ${JSON.stringify(password)}
  `,
      ['acme_dev'],
    );

    function run(args) {
      const result = tofu(args, {}, replaceRoot);
      assert.equal(result.status, 0, result.output);
      return result.output;
    }

    function grantStepActions(...replace) {
      run(['plan', '-refresh=false', '-input=false', '-out=plan', ...replace.map((address) => `-replace=${address}`)]);
      const plan = JSON.parse(run(['show', '-json', 'plan']));
      return plan.resource_changes.find((entry) => entry.address === 'module.tenancy.terraform_data.pooler_auth_grants[0]')
        .change.actions;
    }

    before(() => {
      mkdirSync(replaceRoot);
      writeFileSync(join(replaceRoot, 'main.tf'), rootModule('SELECT 1;'));
      run(['init', '-input=false']);
      run(['apply', '-auto-approve', '-input=false']);

      const statePath = join(replaceRoot, 'terraform.tfstate');
      const state = JSON.parse(readFileSync(statePath, 'utf8'));
      const step = state.resources.find((resource) => resource.name === 'pooler_auth_grants');
      const triggers = step.instances[0].attributes.triggers_replace.value;
      triggers.roles = JSON.stringify({ acme_dev: 'acme_dev' });
      triggers.pool_admin = JSON.stringify([admin]);
      const role = (name, index, resource) => ({
        module: 'module.tenancy',
        mode: 'managed',
        type: 'postgresql_role',
        name: resource,
        provider: `provider["${registry}/cyrilgdn/postgresql"]`,
        instances: [{ index_key: index, schema_version: 0, attributes: { id: name, name } }],
      });
      state.resources.push(role('acme_dev', 'acme_dev', 'this'), role(admin, 0, 'pool_admin'));
      writeFileSync(statePath, JSON.stringify(state));
      writeFileSync(join(replaceRoot, 'main.tf'), withRoles);
    });

    // OpenTofu's plan JSON omits provisioner expressions; both engines read the same module source.
    const skip = engine === 'terraform' ? false : 'the plan JSON has no provisioner expressions';
    it('shares one session, search_path pinned, with every other psql step', { skip }, () => {
      run(['plan', '-refresh=false', '-input=false', '-out=plan']);
      const { configuration } = JSON.parse(run(['show', '-json', 'plan']));
      const steps = configuration.root_module.module_calls.tenancy.module.resources.filter((resource) => resource.provisioners);
      const inSharedSession = ({ expressions }) => expressions.environment?.references?.includes('local.psql_session');
      assert.ok(steps.length > 0);
      assert.deepEqual(
        steps.filter((step) => !step.provisioners.some(inSharedSession)).map((step) => step.address),
        [],
      );
    });

    it('is left alone while its roles stay', () => {
      assert.deepEqual(grantStepActions(), ['no-op']);
    });

    it('is replaced when a role is replaced', () => {
      assert.deepEqual(grantStepActions('module.tenancy.postgresql_role.this["acme_dev"]'), ['delete', 'create']);
    });

    it('is replaced when the pool admin is replaced', () => {
      assert.deepEqual(grantStepActions('module.tenancy.postgresql_role.pool_admin[0]'), ['delete', 'create']);
    });
  });
});
