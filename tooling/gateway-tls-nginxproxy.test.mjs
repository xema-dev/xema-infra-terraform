// node --test tooling/gateway-tls-nginxproxy.test.mjs   (needs helm on PATH)
// Renders the cluster-config chart of cluster-addons/gateway-tls with a values document shaped as the module
// writes it, and asserts the NginxProxy's access log format is the module's access_log_format.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';

const MODULE = 'modules/cluster-addons/gateway-tls';

function moduleAccessLogFormat() {
  const hcl = fs.readFileSync(path.join(MODULE, 'tls-plan/main.tf'), 'utf8');
  const literal = /^\s*access_log_format\s*=\s*(".*")\s*$/m.exec(hcl);
  assert.ok(literal, 'tls-plan/main.tf has no access_log_format local');
  return JSON.parse(literal[1]);
}

function renderNginxProxy(gateway) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gateway-tls-'));
  try {
    const values = path.join(dir, 'values.json');
    fs.writeFileSync(values, JSON.stringify({ clusterIssuer: null, gateway }));
    return execFileSync('helm', ['template', 'cluster-config', path.join(MODULE, 'charts/cluster-config'), '-f', values, '--show-only', 'templates/nginxproxy.yaml'], { encoding: 'utf8' });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

const gateway = (extra) => ({
  name: 'gateway',
  namespace: 'gateway-system',
  className: 'nginx',
  httpSectionName: 'http',
  listeners: [],
  certificates: [],
  routeNamespaces: ['apps'],
  infrastructureAnnotations: {},
  maxRequestBody: '256m',
  dataPlane: { serviceType: 'LoadBalancer', externalTrafficPolicy: 'Local', loadBalancerIP: '', nodePorts: [] },
  ...extra,
});

test('the NginxProxy logs the module format: method, path, protocol, Referer "-"', () => {
  const format = moduleAccessLogFormat();
  const rendered = renderNginxProxy(gateway({ accessLogFormat: format }));
  const line = /^\s{6}format: (".*")$/m.exec(rendered);
  assert.ok(line, `no spec.logging.accessLog.format in:\n${rendered}`);
  assert.equal(JSON.parse(line[1]), format);
  assert.match(rendered, /^spec:\n  logging:\n    accessLog:\n/m);
  assert.equal(format, '$request_method $uri $server_protocol "-"');
});

test('a gateway without an access log format is refused', () => {
  assert.throws(() => renderNginxProxy(gateway({})), /gateway\.accessLogFormat is required/);
});
