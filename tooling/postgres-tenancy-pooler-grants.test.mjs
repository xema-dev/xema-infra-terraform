// What an operator sees from the pooler auth steps of modules/postgres-tenancy:
// a real `tofu apply` of the module with a stub `psql` on PATH. With no roles
// and no databases the postgresql provider manages nothing, so no server is
// reached. `tofu test` cannot prove this: it does not show provisioner output.
//
//   node --test tooling/postgres-tenancy-pooler-grants.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, join, resolve } from 'node:path';
import { after, before, describe, it } from 'node:test';

const moduleDir = resolve(import.meta.dirname, '../modules/postgres-tenancy');
const password = 'not-a-real-password';

const work = mkdtempSync(join(tmpdir(), 'pooler-grants-'));
const bin = join(work, 'bin');
const root = join(work, 'root');
const scratch = join(work, 'tmp');

const stubPsql = `#!/bin/sh
sql=$(cat)
case "$sql" in
  *pg_database*) [ -n "$STUB_DATABASE_MISSING" ] || echo 1 ;;
  *)
    if [ -n "$STUB_ERROR" ]; then echo "psql:<stdin>:2: ERROR:  $STUB_ERROR" >&2; exit 3; fi
    echo 'psql:<stdin>:3: WARNING:  login creator acme_dev does not exist' >&2 ;;
esac
`;

function rootModule(sql, extra = '') {
  return `
module "tenancy" {
  source = ${JSON.stringify(moduleDir)}

  connecting_role     = "admin"
  connecting_password = ${JSON.stringify(password)}
  sql_connection      = { host = "db.internal.example" }
  ownership_marker    = "xema-deploy:managed deployment=acme-dev"
  databases           = []
  roles               = []

  pooler_auth_grants = {
    owner    = "acme_dev_pooler_auth_owner"
    database = "acme_dev_pooler_auth"
    sql      = ${JSON.stringify(sql)}
  }
${extra}
}
`;
}

function tofu(args, env = {}) {
  const run = spawnSync('tofu', [`-chdir=${root}`, ...args, '-no-color'], {
    encoding: 'utf8',
    env: { ...process.env, PATH: `${bin}${delimiter}${process.env.PATH}`, TMPDIR: scratch, ...env },
  });
  assert.ifError(run.error);
  return { status: run.status, output: `${run.stdout}${run.stderr}` };
}

function apply(sql, env, extra) {
  writeFileSync(join(root, 'main.tf'), rootModule(sql, extra));
  return tofu(['apply', '-auto-approve', '-input=false'], env);
}

describe('postgres-tenancy pooler auth steps', () => {
  before(() => {
    for (const dir of [bin, root, scratch]) mkdirSync(dir);
    writeFileSync(join(bin, 'psql'), stubPsql);
    chmodSync(join(bin, 'psql'), 0o755);
    writeFileSync(join(root, 'main.tf'), rootModule('SELECT 1;'));
    const init = tofu(['init', '-input=false']);
    assert.equal(init.status, 0, init.output);
  });

  after(() => rmSync(work, { recursive: true, force: true }));

  it('prints a skipped creator as a WARN line and leaves no file behind', () => {
    const run = apply('SELECT 1;');
    assert.equal(run.status, 0, run.output);
    assert.match(run.output, /WARN postgres-tenancy: .*WARNING: {2}login creator acme_dev does not exist/);
    assert.ok(!run.output.includes(password));
    assert.deepEqual(
      readdirSync(scratch).filter((name) => name.startsWith('xema-')),
      [],
    );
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

  it("fails the apply with psql's error", () => {
    const run = apply('SELECT 3;', { STUB_ERROR: 'permission denied to set role' });
    assert.notEqual(run.status, 0, run.output);
    assert.match(run.output, /permission denied to set\s+role/);
    assert.ok(!run.output.includes(password));
  });

  it('prints the warnings of the pooler auth objects too', () => {
    const run = apply(
      'SELECT 4;',
      {},
      `
  pooler_auth = {
    auth_user        = "acme_dev_pooler_auth"
    owner            = "acme_dev_pooler_auth_owner"
    database         = "acme_dev_pooler_auth"
    connection_limit = 3
    bootstrap_sql    = "SELECT 1;"
    database_sql     = "SELECT 1;"
  }
  pooler_auth_password = ${JSON.stringify(password)}
`,
    );
    assert.equal(run.status, 0, run.output);
    assert.match(run.output, /module\.tenancy\.terraform_data\.pooler_auth\[0\] \(local-exec\): WARN postgres-tenancy:/);
    assert.ok(!run.output.includes(password));
  });
});
