// The behaviour of the psql steps of modules/postgres-tenancy, with a stub
// `psql` on PATH: the pooler auth steps, how every step signs in, and the pin of
// the provider's sessions. What an operator sees, and the order of the two steps,
// come from a real apply: with no roles and no databases the postgresql
// provider manages nothing, so no server is reached, and `tofu test` shows no
// provisioner output. What a replaced role does comes from `plan
// -refresh=false` with the real provider over a state that already holds the
// roles: a mock provider keeps the id through a replacement, so it cannot show
// it. What a whole new deployment runs comes from an apply with a mock provider:
// the steps are real, only the server is not. What a verify mode does without
// its CA file runs the real `psql` against a server that only offers TLS. Every
// case runs under each of tofu and terraform found on PATH; CI must have both.
//
//   node --test tooling/postgres-tenancy-pooler-grants.test.mjs
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import {
  chmodSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { createServer } from 'node:net';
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

// Records which step ran it (by the SQL variable the step sets) and its session.
const recordingPsql = `#!/bin/sh
step=$(env | sed -n 's/^\\(XEMA_[A-Z_]*_SQL\\)=.*/\\1/p' | grep -v BOOTSTRAP | head -n 1)
printf '{"step":"%s","database":"%s","options":"%s","sslmode":"%s","user":"%s"}\\n' "$step" "$PGDATABASE" "$PGOPTIONS" "$PGSSLMODE" "$PGUSER" >>"$PSQL_LOG"
echo expected
`;

// Each psql step of the module's source, by its resource name, with the SQL
// variables it hands psql (the recording psql names a step by one of them).
const sourceSteps = new Map(
  readFileSync(join(moduleDir, 'main.tf'), 'utf8')
    .split(/^(?=\S)/m)
    .filter((block) => block.startsWith('resource "terraform_data"') && /\bpsql -X\b/.test(block))
    .map((block) => [
      block.split('"')[3],
      [...block.matchAll(/^\s+(XEMA_[A-Z_]*_SQL)\s+=/gm)].map(([, name]) => name).filter((name) => !name.includes('BOOTSTRAP')),
    ]),
);

function rootModule(sql, extra = '', managed = [], connection = { host: 'db.internal.example' }) {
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
  sql_connection      = ${JSON.stringify(connection)}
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

  describe('postgres-tenancy verify mode', () => {
    const tlsRoot = join(work, `${engine}-tls`);
    // Answers libpq's two opening requests: no GSS, yes TLS. libpq looks for the
    // CA file before the handshake, so no certificate is needed.
    const server = createServer((socket) => {
      socket.on('error', () => {});
      socket.on('data', (data) => socket.write(data.readUInt32BE(4) === 80877103 ? 'S' : 'N'));
    });
    after(() => server.close());

    it('fails the apply when the CA file is missing', async () => {
      await new Promise((listening) => server.listen(0, '127.0.0.1', listening));
      const sslrootcert = join(work, 'missing-ca.pem');
      mkdirSync(tlsRoot);
      writeFileSync(
        join(tlsRoot, 'main.tf'),
        rootModule('SELECT 1;', '', [], {
          host: '127.0.0.1',
          port: server.address().port,
          sslmode: 'verify-full',
          sslrootcert,
        }),
      );
      const init = tofu(['init', '-input=false'], {}, tlsRoot);
      assert.equal(init.status, 0, init.output);
      // Not spawnSync: the server answers from this process. PATH without the stub.
      const child = spawn(engine, [`-chdir=${tlsRoot}`, 'apply', '-auto-approve', '-input=false', '-no-color'], {
        // The timeout stops the engine only: this ends a psql that hangs.
        env: { ...process.env, TMPDIR: scratch, PGCONNECT_TIMEOUT: '10' },
        timeout: 120_000,
      });
      let output = '';
      for (const stream of [child.stdout, child.stderr]) stream.on('data', (chunk) => (output += chunk));
      const status = await new Promise((closed) => child.on('close', closed));
      assert.notEqual(status, 0, output);
      assert.match(output.replace(/[\s│]+/g, ' '), /root certificate file .*missing-ca\.pem.* does not exist/);
      assert.ok(!output.includes(password));
    });
  });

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

  // A whole new deployment in one apply. The mock provider stands in for the
  // server; the steps themselves run, against a psql that records its session.
  // The second deployment finds the auth database another root already created.
  for (const [deployment, authObjects] of [['first', poolerAuth], ['second', '']]) {
    describe(`postgres-tenancy on the ${deployment} deployment of a server, applied for the first time`, () => {
      const freshRoot = join(work, `${engine}-${deployment}`);
      const log = join(work, `${engine}-${deployment}.log`);
      let steps;

      before(() => {
        const recorder = join(freshRoot, 'bin');
        for (const dir of [freshRoot, recorder, join(freshRoot, 'tests')]) mkdirSync(dir);
        writeFileSync(join(recorder, 'psql'), recordingPsql);
        chmodSync(join(recorder, 'psql'), 0o755);
        writeFileSync(
          join(freshRoot, 'main.tf'),
          rootModule(
            'SELECT 1;',
            `
  database_owners            = { acme_dev_biomes = "acme_dev" }
  scoped_pool_admin          = { database = "acme_dev_biomes" }
  scoped_pool_admin_password = ${JSON.stringify(password)}
  extensions                 = { acme_dev_biomes = ["vector"] }
  extension_template         = { name = "acme_dev_extension_template", extensions = ["pg_trgm"] }
${authObjects}`,
            ['acme_dev'],
          ),
        );
        writeFileSync(
          join(freshRoot, 'tests', 'fresh.tftest.hcl'),
          `mock_provider "postgresql" {}
mock_provider "random" {}
run "fresh" {}
`,
        );
        for (const args of [['init', '-input=false'], ['test']]) {
          const env = {
            PATH: `${recorder}${delimiter}${process.env.PATH}`,
            PSQL_LOG: log,
            PGOPTIONS: '-c search_path=public',
            PGSSLMODE: 'disable',
            PGUSER: 'someone_else',
          };
          const result = tofu(args, env, freshRoot);
          assert.equal(result.status, 0, result.output);
        }
        steps = readFileSync(log, 'utf8').trim().split('\n').map((line) => JSON.parse(line));
      });

      it('runs every psql step of the module, each signed in the same way', () => {
        assert.ok(sourceSteps.size > 0, 'no psql step found in main.tf');
        for (const [name, variables] of sourceSteps) assert.ok(variables.length > 0, `${name} names no SQL variable`);
        const expected = [...sourceSteps]
          .filter(([name]) => authObjects || name !== 'pooler_auth')
          .flatMap(([, variables]) => variables);
        assert.deepEqual([...new Set(steps.map(({ step }) => step))].sort(), expected.sort());
        assert.deepEqual(
          steps.filter(
            ({ options, sslmode, user }) =>
              options !== '-c search_path=pg_catalog' || sslmode !== 'require' || user !== 'admin',
          ),
          [],
        );
      });

      it('pins each database once', () => {
        const pins = steps.filter(({ step }) => step === 'XEMA_DATABASE_SESSION_SQL').map(({ database }) => database);
        // From the maintenance database the setting, then in the database its extensions.
        assert.deepEqual(pins.sort(), ['acme_dev_biomes', 'acme_dev_extension_template', 'postgres', 'postgres']);
      });

      it('pins a database before anything that depends on its grants or extensions', () => {
        const first = (step, database) =>
          steps.findIndex((entry) => entry.step === step && (!database || entry.database === database));
        assert.ok(first('XEMA_DATABASE_SESSION_SQL', 'acme_dev_biomes') < first('XEMA_POOL_ADMIN_SQL'));
        assert.ok(first('XEMA_DATABASE_SESSION_SQL', 'acme_dev_extension_template') < first('XEMA_TEMPLATE_MARKER_SQL'));
      });

      it('grants its login creators in that same apply, after any auth objects', () => {
        const names = steps.map(({ step }) => step);
        const grant = names.indexOf('XEMA_POOLER_GRANTS_SQL');
        assert.equal(steps[names.lastIndexOf('XEMA_POOLER_GRANTS_SQL')].database, 'acme_dev_pooler_auth');
        assert.ok(names.lastIndexOf('XEMA_POOLER_AUTH_DATABASE_SQL') < grant, names.join(' '));
      });
    });
  }

  // The state comes from a real apply with no roles; the roles, the pool admin, the
  // database and its session pin are then written into it as a server would have
  // left them. The pin's triggers are the ones the module plans for it.
  describe('postgres-tenancy steps that run again after a replacement', () => {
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

    function changeOf(step, ...replace) {
      run(['plan', '-refresh=false', '-input=false', '-out=plan', ...replace.map((address) => `-replace=${address}`)]);
      const plan = JSON.parse(run(['show', '-json', 'plan']));
      return plan.resource_changes.find((entry) => entry.address === `module.tenancy.terraform_data.${step}`).change;
    }

    const actionsOf = (step, ...replace) => changeOf(step, ...replace).actions;

    const grantStepActions = (...replace) => actionsOf('pooler_auth_grants[0]', ...replace);
    const pinStep = 'database_session["acme_dev_biomes"]';
    const pinActions = (...replace) => actionsOf(pinStep, ...replace);

    const statePath = join(replaceRoot, 'terraform.tfstate');
    let state;
    let pinTriggers;

    // Writes the state with a session pin that was recorded with these triggers,
    // beside these other resources.
    function recordPin(triggers, resources = state.resources) {
      const typed = {
        value: triggers,
        type: ['object', Object.fromEntries(Object.entries(triggers).map(([name, value]) => [name, typeof value]))],
      };
      const pin = {
        module: 'module.tenancy',
        mode: 'managed',
        type: 'terraform_data',
        name: 'database_session',
        provider: 'provider["terraform.io/builtin/terraform"]',
        instances: [
          { index_key: 'acme_dev_biomes', schema_version: 0, attributes: { id: 'pin', triggers_replace: typed } },
        ],
      };
      writeFileSync(statePath, JSON.stringify({ ...state, resources: [...resources, pin] }));
    }

    before(() => {
      mkdirSync(replaceRoot);
      writeFileSync(join(replaceRoot, 'main.tf'), rootModule('SELECT 1;'));
      run(['init', '-input=false']);
      run(['apply', '-auto-approve', '-input=false']);

      state = JSON.parse(readFileSync(statePath, 'utf8'));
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
      const database = 'acme_dev_biomes';
      state.resources.push(
        role('acme_dev', 'acme_dev', 'this'),
        role(admin, 0, 'pool_admin'),
        {
          module: 'module.tenancy',
          mode: 'managed',
          type: 'postgresql_database',
          name: 'this',
          provider: `provider["${registry}/cyrilgdn/postgresql"]`,
          instances: [{ index_key: database, schema_version: 0, attributes: { id: database, name: database } }],
        },
      );
      writeFileSync(statePath, JSON.stringify(state));
      writeFileSync(join(replaceRoot, 'main.tf'), withRoles);

      const { after: planned, after_unknown: unknown } = changeOf(pinStep);
      // Every trigger must be known here, or the pin would be recorded in part.
      assert.deepEqual(unknown.triggers_replace || {}, {});
      pinTriggers = planned.triggers_replace;
      assert.equal(pinTriggers.database_id, database);
      recordPin(pinTriggers);
    });

    // The provider's sessions in a database: no grant or extension may run
    // before the pin, on create or on destroy.
    it('orders every grant and extension of the module after the session pin', () => {
      run(['plan', '-refresh=false', '-input=false', '-out=order']);
      const plan = JSON.parse(run(['show', '-json', 'order']));
      const resources = plan.configuration.root_module.module_calls.tenancy.module.resources;
      const dependencies = new Map(resources.map((entry) => [entry.address, entry.depends_on ?? []]));
      const reaches = (address) =>
        address === 'terraform_data.database_session' || (dependencies.get(address) ?? []).some(reaches);
      const sessions = resources.filter(({ type }) => ['postgresql_grant', 'postgresql_extension'].includes(type));
      assert.ok(sessions.length > 0);
      assert.deepEqual(sessions.map(({ address }) => address).filter((address) => !reaches(address)), []);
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

    // The setting goes with the database, so a new one is pinned again. A
    // database absent from the state is planned as a create, beside the pin that
    // stayed there.
    it('pins a new database again, and not one that stays', () => {
      assert.ok(!pinActions().includes('create'), pinActions().join(' '));
      recordPin(
        pinTriggers,
        state.resources.filter(({ type }) => type !== 'postgresql_database'),
      );
      try {
        assert.deepEqual(pinActions(), ['delete', 'create']);
      } finally {
        recordPin(pinTriggers);
      }
    });

    it('refuses a plan that would replace a database', () => {
      const address = 'module.tenancy.postgresql_database.this["acme_dev_biomes"]';
      const result = tofu(['plan', '-refresh=false', '-input=false', `-replace=${address}`], {}, replaceRoot);
      assert.notEqual(result.status, 0, result.output);
      assert.match(result.output, /prevent_destroy/);
    });

    // What the guard is for: a roster that lost its names, or the whole call counted out.
    it('refuses a plan that would drop a database whose name left the list, or with count 0', () => {
      const main = join(replaceRoot, 'main.tf');
      try {
        for (const source of [rootModule('SELECT 1;'), rootModule('SELECT 1;', '  count = 0', ['acme_dev'])]) {
          writeFileSync(main, source);
          const result = tofu(['plan', '-refresh=false', '-input=false'], {}, replaceRoot);
          assert.notEqual(result.status, 0, result.output);
          assert.match(result.output, /prevent_destroy/);
        }
      } finally {
        writeFileSync(main, withRoles);
      }
    });

    it('pins a database again when the pin was recorded with other statements', () => {
      assert.ok(typeof pinTriggers.statements === 'string' && pinTriggers.statements.length > 0);
      recordPin({ ...pinTriggers, statements: 'other' });
      try {
        assert.deepEqual(pinActions(), ['delete', 'create']);
      } finally {
        recordPin(pinTriggers);
      }
    });
  });
});
