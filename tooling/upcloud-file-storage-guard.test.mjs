// The guard the UpCloud stack README gives a calling root, run as written
// against a stand-in for the stack. terraform_data only: no provider, no cloud.
// OpenTofu 1.12+ (HashiCorp Terraform refuses a variable in prevent_destroy).
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const README = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', 'stacks', 'upcloud', 'xema-substrate', 'README.md');

// As in the stack: a list with the id while the File Storage exists, else empty.
const STACK = `
variable "backend" { type = string }
variable "zone" { type = string }
resource "terraform_data" "files" {
  count            = var.backend == "file_storage" ? 1 : 0
  triggers_replace = var.zone
}
output "file_storage_ids" { value = terraform_data.files[*].id }
`;
const ROOT = `
variable "backend" { default = "file_storage" }
variable "zone" { default = "a" }
module "substrate" {
  source  = "./stack"
  backend = var.backend
  zone    = var.zone
}
`;

const snippet = () => {
  const blocks = [...fs.readFileSync(README, 'utf8').matchAll(/^ *```hcl\n([\s\S]*?)^ *```/gm)].map((m) => m[1]);
  const guard = blocks.filter((b) => b.includes('prevent_destroy'));
  assert.equal(guard.length, 1, 'the README has one guard block');
  return guard[0];
};

let dir;
const tofu = (...args) => spawnSync('tofu', [...args, '-no-color', '-input=false'], { cwd: dir, encoding: 'utf8' });
const refused = (...args) => {
  const run = tofu(...args);
  assert.notEqual(run.status, 0, `${args.join(' ')} must be refused`);
  assert.match(run.stderr, /cannot be destroyed/);
};
const succeeds = (...args) => {
  const run = tofu(...args);
  assert.equal(run.status, 0, run.stderr);
};

before(() => {
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'file-storage-guard-'));
  fs.mkdirSync(path.join(dir, 'stack'));
  fs.writeFileSync(path.join(dir, 'stack', 'main.tf'), STACK);
  fs.writeFileSync(path.join(dir, 'main.tf'), ROOT + snippet());
  succeeds('init');
  succeeds('apply', '-auto-approve');
});
after(() => fs.rmSync(dir, { recursive: true, force: true }));

test('an unchanged root plans', () => succeeds('plan'));
test('destroy is refused', () => refused('plan', '-destroy'));
test('turning the File Storage off is refused', () => refused('plan', '-var=backend=block_volume'));
// A region change replaces the real service (its zone changes).
test('replacing the File Storage is refused', () => refused('plan', '-var=zone=b'));
test('-exclude goes past the guard, as the README warns', () => {
  const run = tofu('plan', '-var=backend=block_volume', '-exclude=terraform_data.shared_files_guard');
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /1 to destroy/);
});
test('the variable at false lets the files go', () => {
  succeeds('apply', '-auto-approve', '-var=backend=block_volume', '-var=protect_shared_files=false');
  succeeds('destroy', '-auto-approve', '-var=protect_shared_files=false');
});

test('choosing file_storage once the guard exists passes, and is guarded from then on', () => {
  succeeds('apply', '-auto-approve', '-var=backend=block_volume');
  succeeds('apply', '-auto-approve');
  refused('plan', '-var=backend=block_volume');
});
