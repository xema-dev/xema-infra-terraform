# providers/azure/management-runner

One small Linux VM inside the deployment's network, used to reach resources that are only reachable through the VNet.

## When to use it

Use it when PostgreSQL, the cache, storage and the key vault are private and something must write inside them (roles and grants, Key Vault secrets, the deployment engine), or when a human needs restricted SSH access.

## Usage

```hcl
module "runner" {
  source = "github.com/xema-dev/xema-infra-terraform//modules/providers/azure/management-runner?ref=v0.13.0"

  name              = "acme-dev-runner"
  region            = "westeurope"
  resource_group_name = module.network.resource_group_name
  subnet_id         = module.network.management_subnet_id
  ssh_public_keys   = [var.ssh_public_key]
  allowed_ssh_cidrs = ["203.0.113.0/24"]
}
```

- SSH uses public keys only, and only from `allowed_ssh_cidrs`, which must be set and may not be the whole internet. The network security group denies all other inbound traffic; add rules through the `network_security_group_id` output (priorities 120-4095).
- The VM has a system-assigned identity. Grant its permissions to `principal_id` yourself.
- cloud-init installs only base packages; deployment tooling is not installed here.
- Security updates install automatically but never reboot the VM, and needrestart only lists services instead of restarting them: a reboot or restart would end a deployment run in progress. Reboot at a planned time to take updated libraries and kernels (`needrestart -b` lists what is pending).
- `zone` is optional; pin it when your subscription restricts a zone for the VM size.

## Changing cloud-init

cloud-init runs once, at first boot, so the module ignores later changes to `custom_data` (the module's file or `extra_cloud_init`): a change never replaces a running VM. A new VM gets the current document. To apply a change to a running VM, run the equivalent commands in place (`az vm run-command invoke --command-id RunShellScript`, or over SSH), or replace the VM on purpose when no run is on it: `terraform apply -replace='module.<name>.azurerm_linux_virtual_machine.this'`.

## Maintenance window

OS updates install but leave restarts pending (see Changing cloud-init). Each night the VM applies them, only when idle:

- A systemd timer (`xema-maintenance.timer`, default `*-*-* 03:00:00` in the VM's timezone, window 180 minutes) runs `xema-maintenance.service`, a oneshot, so a second firing never overlaps a run still waiting.
- A job is running iff a `Runner.Worker` process exists; a VM with no runner is idle. While one runs the script rechecks every 5 minutes and never interrupts it. If the window ends first it does nothing and logs `skipped: busy until window end`.
- When idle it runs `needrestart -b`: a pending kernel reboots the VM; otherwise each pending service is restarted; otherwise it logs `nothing pending`.
- A job that starts in the moment between the idle check and the reboot or restart is not caught: the module does not know the runner service's name to stop it first. For a nightly window this is accepted.
- Move it with `maintenance_window = { on_calendar = "*-*-* 02:30:00" }`; turn it off with `maintenance_window = { enabled = false }` (no timer is installed).
- Read the outcome in the journal (`journalctl -t xema-maintenance`) or the status file: `az vm run-command invoke ... --scripts "cat /var/lib/xema-maintenance/last.json"` (`at`, `outcome` one of rebooted, restarted, nothing-pending, skipped-busy, error, `restarted`, `kernel_status`).
- cloud-init runs at first boot only, so an existing VM gets the window only when its cloud-init is applied in place (Changing cloud-init): write the script and the two unit files from `cloud-init.yaml`, then `systemctl daemon-reload && systemctl enable --now xema-maintenance.timer`.

## Configuration

| Input | Required | Description |
| --- | --- | --- |
| `name` | yes | Name of the VM; prefixes its NIC, public IP and NSG. |
| `region` | yes | Azure region (must be the VNet's). |
| `resource_group_name` | yes | Resource group to create the runner in. |
| `subnet_id` | yes | Subnet the runner lives in (providers/azure/network's management_subnet_id). |
| `vm_size` | no | VM size. |
| `zone` | no | Availability zone for the VM ("1", "2", "3"). |
| `admin_username` | no | Login name on the VM. |
| `ssh_public_keys` | yes | SSH public keys allowed to log in. |
| `allowed_ssh_cidrs` | no | Source CIDRs allowed to reach SSH. |
| `public_ip_enabled` | no | Give the VM a public IP (default true). |
| `extra_cloud_init` | no | An extra cloud-config document merged with the module's own at first boot (default empty: the module's alone). Lists such as `bootcmd`, `write_files` and `packages` are appended; keys the module already sets are kept. Read at first boot only; see Changing cloud-init. |
| `maintenance_window` | no | Idle-only nightly maintenance, `{ enabled, on_calendar, duration_minutes }`; default `{ enabled = true, on_calendar = "*-*-* 03:00:00", duration_minutes = 180 }`. See Maintenance window. |
| `os_disk_size_gb` | no | OS disk size in GiB. |
| `tags` | no | Tags applied to every taggable resource. |

Outputs: `public_ip_address`, `private_ip_address`, `principal_id`, `admin_username`, `network_security_group_id`, `network_security_group_name`, `vm_id`.
