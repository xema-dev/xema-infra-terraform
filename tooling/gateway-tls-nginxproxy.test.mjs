// node --test tooling/gateway-tls-nginxproxy.test.mjs   (needs tofu and helm on PATH; runs `tofu init`, which needs the registry)
// Renders the cluster-config chart of cluster-addons/gateway-tls with the values the module itself computes
// (local.cluster_config_values, read through `tofu console`), so the module and the chart cannot drift.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { before, test } from 'node:test';

const MODULE = path.resolve('modules/cluster-addons/gateway-tls');

before(() => {
  execFileSync('tofu', ['-chdir=' + MODULE, 'init', '-backend=false', '-input=false', '-no-color'], { stdio: 'pipe' });
});

// The module's own values document for the given inputs, as an object.
function moduleValues(vars) {
  const env = { ...process.env };
  for (const [name, value] of Object.entries(vars)) env[`TF_VAR_${name}`] = value;
  const out = execFileSync('tofu', ['-chdir=' + MODULE, 'console', '-no-color'], { env, input: 'jsonencode(yamldecode(local.cluster_config_values))\n', encoding: 'utf8' });
  return JSON.parse(JSON.parse(out.trim()));
}

function render(values) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gateway-tls-'));
  try {
    const file = path.join(dir, 'values.json');
    fs.writeFileSync(file, JSON.stringify(values));
    return execFileSync('helm', ['template', 'cluster-config', path.join(MODULE, 'charts/cluster-config'), '-f', file], { encoding: 'utf8' });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

const NGF = {
  gateway_implementation: 'nginx-gateway-fabric',
  route_namespaces: '["apps"]',
  acme_email: 'ops@example.test',
  tls_solver: 'http01',
  listeners: '{app={hostname="app.example.com",certificate_mode="managed"}}',
};
const CUSTOMER_MANAGED = {
  gateway_implementation: 'customer-managed',
  acme_email: 'ops@example.test',
  tls_solver: 'http01',
  customer_gateway: '{name="g",namespace="n",http_section_name="http",https_section_names=["https"]}',
};

test('the NginxProxy of a module-installed Gateway logs method, path, protocol and Referer "-"', () => {
  const rendered = render(moduleValues(NGF));
  const proxy = rendered.split('\n---\n').find((doc) => /^kind: NginxProxy$/m.test(doc));
  assert.ok(proxy, `no NginxProxy in:\n${rendered}`);
  assert.match(proxy, /^spec:\n  logging:\n    accessLog:\n/m);
  const line = /^\s{6}format: (".*")$/m.exec(proxy);
  assert.ok(line, `no spec.logging.accessLog.format in:\n${proxy}`);
  assert.equal(JSON.parse(line[1]), '$request_method $uri $server_protocol "-"');
});

test('a customer-managed Gateway renders no NginxProxy', () => {
  const values = moduleValues(CUSTOMER_MANAGED);
  assert.equal(values.gateway, null);
  assert.doesNotMatch(render(values), /^kind: NginxProxy$/m);
});

test('the chart refuses a gateway with no access log format', () => {
  const values = moduleValues(NGF);
  delete values.gateway.accessLogFormat;
  assert.throws(() => render(values), (err) => /gateway\.accessLogFormat is required/.test(String(err.stderr)));
});
