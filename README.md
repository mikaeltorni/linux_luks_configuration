# Linux LUKS Configuration — LUKS provisioning installer

This repository is part of [Mt_stack](https://github.com/mikaeltorni/mt_stack), a collection of independent Linux setup projects.

[![Last commit](https://img.shields.io/github/last-commit/mikaeltorni/linux_luks_configuration)](https://github.com/mikaeltorni/linux_luks_configuration/commits/master)
[![Commit activity](https://img.shields.io/github/commit-activity/m/mikaeltorni/linux_luks_configuration)](https://github.com/mikaeltorni/linux_luks_configuration/graphs/commit-activity)
[![Issues](https://img.shields.io/github/issues/mikaeltorni/linux_luks_configuration)](https://github.com/mikaeltorni/linux_luks_configuration/issues)

Linux LUKS Configuration is a LUKS provisioning installer that provides opt-in encryption tools and explicit device confirmation for Ubuntu administrators.

Use `cryptsetup_tools` when you need the tools. Evaluate encrypted-volume provisioning on a disposable VM disk with verified backups and the device checks below.

[Installation guide](#disposable-vm-usage) · [MT Stack project guide](https://github.com/mikaeltorni/mt_stack#related-linux-setup-projects) · [FAQ](#frequently-asked-questions) · [MIT License](LICENSE.md)

## Inspect the installer components

In a disposable Ubuntu VM, list the installer components and their defaults.

```bash
git clone https://github.com/mikaeltorni/linux_luks_configuration.git
cd linux_luks_configuration
bash install.sh --list-components
```

The catalog gives the component ID, label, and default state for each selection.

![Terminal output from the installer query, showing component IDs, labels and default states.](docs/component-catalog.png)

This project provides scripts for configuring Linux Unified Key Setup (LUKS)
disk encryption. Disk-encryption operations can permanently destroy data,
render a system unbootable, or make encrypted data unrecoverable if a device,
passphrase, recovery key, or configuration value is incorrect.

Use this project entirely at your own risk and only after creating and
verifying independent backups. Test all changes in a disposable virtual machine
before using them on physical hardware. You are solely responsible for
reviewing commands, selecting the correct target device, protecting encryption
credentials and recovery material, and confirming that a recovery procedure
works.

The authors and contributors are not liable for data loss, hardware damage,
service interruption, loss of access, security incidents, lost profits, or any
other direct, indirect, incidental, special, exemplary, or consequential
damages arising from use of, inability to use, or reliance on this project.
There is no guarantee that these scripts are suitable for any particular
system or purpose. See [LICENSE.md](LICENSE.md) for the full warranty disclaimer
and limitation of liability.

## Safety model

Both installer components are default-off. The default setup chain therefore
performs no LUKS action. Volume provisioning refuses mounted targets and any
device in the running root filesystem's block-device ancestry. Every volume
action requires the exact canonical device confirmation. A new container also
requires the formatting acknowledgements below:

- `LKS_TARGET_DEVICE` — the test block device.
- `LKS_CONFIRM_DEVICE` — the exact canonical path of that same device.
- `LKS_ALLOW_FORMAT=YES` — acknowledgement that formatting destroys data.
- `LKS_ALLOW_WIPE_SIGNATURES=YES` — additionally required when signatures
  already exist on the target.

Optional `LKS_MAPPING_NAME` and `LKS_MOUNT_POINT` values default to
`secure_data` and `/mnt/secure_data`. Successful provisioning creates a LUKS2
container with an ext4 filesystem and idempotently records tagged entries in
`/etc/crypttab` and `/etc/fstab`.

### Resulting system changes

`cryptsetup_tools` (default-off) installs exactly `cryptsetup`,
`cryptsetup-initramfs`, `e2fsprogs`, and `util-linux`, and verifies the
`cryptsetup`, `findmnt`, `lsblk`, `wipefs`, `blkid`, `mkfs.ext4`, and `mount`
commands.

`encrypted_volume` (default-off) runs `cryptsetup luksFormat --type luks2
--batch-mode --key-file -` on the confirmed device, opens it as
`/dev/mapper/<mapping>`, formats `mkfs.ext4 -L <mapping>`, and records:

```text
# /etc/crypttab
<name> UUID=<uuid> none luks # linux_luks_configuration:<name>

# /etc/fstab
/dev/mapper/<name> <mount-point> ext4 defaults,nofail 0 2 # linux_luks_configuration:<name>
```

Both lines carry the `# linux_luks_configuration:<name>` tag, which is how the
installer finds and replaces its own managed entries on re-runs. First run
also saves pristine copies as `/etc/crypttab.linux_luks_configuration.bak` and
`/etc/fstab.linux_luks_configuration.bak`. Detection uses
`cryptsetup isLuks` on the requested device.

The passphrase is read from the mode-0600 file named by `LKS_PASSPHRASE_FILE`
(passed to `cryptsetup --key-file -` and shredded afterward); on a terminal with
no file set, the installer writes an interactive `mktemp /tmp/luks-passphrase.XXXXXX`
file instead. The master installer's Phase-1 `--collect-config FILE` records
only the `LKS_PASSPHRASE_FILE` path — never the passphrase itself.

### No uninstall step, by design

Neither component declares an uninstall function, and that is deliberate rather
than an omission. Reversing `encrypted_volume` would mean tearing down a
container that holds your data, and reversing `cryptsetup_tools` would remove
the very tooling needed to open any remaining LUKS volume on the machine —
including ones this installer never created. `bash install.sh --uninstall` on
these ids therefore only clears the install receipt; removing a container,
its `/etc/crypttab` / `/etc/fstab` entries, or the `cryptsetup` packages stays a
deliberate manual act.

### Using the encrypted volume

At boot, the tagged `/etc/crypttab` entry (`<name> UUID=<uuid> none luks …`)
makes systemd-cryptsetup prompt for the passphrase and open `/dev/mapper/<name>`;
the tagged `/etc/fstab` entry (`defaults,nofail 0 2`) then mounts it at
`LKS_MOUNT_POINT` (default `/mnt/secure_data`). The third crypttab field is
`none`, so no keyfile is used — unlock always needs the passphrase.

Manual equivalents (e.g. after booting without the entry, or on another machine):

```bash
cryptsetup isLuks /dev/sdXN && echo "LUKS container present"
cryptsetup luksUUID /dev/sdXN
sudo cryptsetup open /dev/sdXN secure_data        # passphrase prompt
sudo mount /dev/mapper/secure_data /mnt/secure_data
# later:
sudo umount /mnt/secure_data
sudo cryptsetup close secure_data
```

The installer itself opens with `cryptsetup open --key-file -` (passphrase from
the 0600 file), mounts, and on reconfigure closes again with `cryptsetup close`
before re-provisioning. Detection is `cryptsetup isLuks` on the requested
device plus the tagged entries in `/etc/crypttab` / `/etc/fstab`.

Manual teardown of a provisioned volume (deliberately not automated): unmount,
`cryptsetup close <name>`, delete the two tagged lines from `/etc/crypttab` and
`/etc/fstab` (they carry the `# linux_luks_configuration:<name>` tag), then
`cryptsetup luksErase` / `wipefs` on the device. The pristine pre-install copies
remain at `/etc/crypttab.linux_luks_configuration.bak` and
`/etc/fstab.linux_luks_configuration.bak`.

## Disposable-VM usage

Review the source and attach a dedicated test disk before running anything.
Then select `cryptsetup_tools` and `encrypted_volume` through the component
menu, or invoke the selected components directly with the required environment
values. The installer collects the passphrase up front (`luks_prompt_passphrase`
or `--collect-config`) into a mode-0600 file named by `LKS_PASSPHRASE_FILE` —
the passphrase is never exported into the process environment, where
`/proc/<pid>/environ` and child processes could expose it — and feeds it to
`cryptsetup` non-interactively with `--key-file -`, so a detached-stdin master
run cannot hang on a mid-run prompt. The master's `--collect-config` outfile
carries only the `LKS_PASSPHRASE_FILE` path; the Phase-2 child reads the
0600 file itself and shreds it once the volume step has consumed it.

The VM-only regression is `sudo bash tests/check_disposable_vm.sh "$PWD"`.
It expects the disposable guest hostname and cloud-init instance ID
`mt-stack-luks-fixture`, a blank 192 MiB VirtIO disk with serial
`mtstack-luks-fixture`, and Ubuntu package access. It exercises default-off
selection, required consent, detection, reconfiguring a closed volume, and
receipt removal while checking that the volume data survives.

## Environment variables

All installer knobs are read from the environment (never written into shell rc
files, `/etc/environment`, or systemd units — the passphrase in particular is
deliberately never exported). Each is consumed by `lib/luks_configuration.sh`
(and `install.sh` for the collect-config handoff):

| Variable | Default | Meaning | Where read |
| --- | --- | --- | --- |
| `LKS_PASSPHRASE_FILE` | _(prompted)_ | Mode-0600 file holding the LUKS passphrase; the master's `--collect-config` outfile exports only this path | `lib/luks_configuration.sh` (`luks_prompt_passphrase`, `luks_read_passphrase`), `install.sh`, `tests/check_disposable_vm.sh` |
| `LKS_TARGET_DEVICE` | _(prompted)_ | Block device to provision (`/dev/...`); must be a block device, not mounted, not the running root | `lib/luks_configuration.sh`, `tests/check_disposable_vm.sh` |
| `LKS_ALLOW_FORMAT` | unset (must be `YES`) | Explicit acknowledgement that provisioning may format the target device | `lib/luks_configuration.sh` |
| `LKS_ALLOW_WIPE_SIGNATURES` | unset (must be `YES`) | Explicit acknowledgement that existing filesystem signatures may be wiped | `lib/luks_configuration.sh` |
| `LKS_CONFIRM_DEVICE` | unset | Must exactly equal `LKS_TARGET_DEVICE` as a second, separately named confirmation | `lib/luks_configuration.sh` |
| `LKS_MAPPING_NAME` | `secure_data` | Device-mapper name (`/dev/mapper/<name>`) and crypttab/fstab tag | `lib/luks_configuration.sh` |
| `LKS_MOUNT_POINT` | `/mnt/secure_data` | Mount point for the opened volume (fstab entry) | `lib/luks_configuration.sh` |

## Frequently asked questions

### What is enabled by default?

Both installer components are off by default. A default run therefore leaves the test disk unchanged.

### How do I inspect the LUKS installer safely?

Use the component query in a disposable Ubuntu VM. It lists the tooling and encrypted-volume components without selecting a device.

### Can I install only cryptsetup tools?

Select the `cryptsetup_tools` component to request LUKS tooling. The `encrypted_volume` component is a separate selection.

### Which disk does encrypted-volume provisioning use?

Provisioning requires an explicit target block device and an exact confirmation of that same device. Test against an attached disposable VM disk and verify backups before any operation that can format data.

### Does uninstalling erase an encrypted volume?

The installer can clear its component receipt. Volume removal and recovery remain deliberate administrator operations outside that uninstall path.

## Disclaimer

This software is provided under the MIT License on an **“as is”** basis, without warranties of any kind. To the maximum extent permitted by applicable law, the authors and copyright holders shall not be liable for any claims, damages, losses, or other liability arising from the use of this software.

You are solely responsible for determining whether this software is suitable, safe, lawful, and appropriate for your intended use. Unless explicitly stated otherwise, this project is general-purpose software and is not designed, tested, certified, or approved for safety-critical, medical, automotive, aviation, industrial-control, life-support, cybersecurity-critical, financial-critical, or other high-risk use cases.

The authors and copyright holders make no guarantees regarding security, reliability, availability, correctness, compliance, non-infringement, or fitness for any particular purpose.

This notice is intended to clarify the nature of the project and does not impose additional restrictions beyond the MIT License.

## Requirements

- **Tested on:** a disposable Ubuntu 24.04.5 LTS (x86_64) VM.
- Ubuntu with `cryptsetup` (the `cryptsetup_tools` component installs it), root/sudo for provisioning, and verified independent backups — never run provisioning on a disk you cannot afford to lose

## Installer lifecycle

Run these commands from this checkout. The component IDs printed by discovery
are the same IDs used by the terminal menu and programmatic actions.

| Command | Behavior |
| --- | --- |
| `bash install.sh` | Open component selection on a terminal; use the default/config selection otherwise. |
| `bash install.sh --help` | Show accepted options (`-h` is equivalent). |
| `bash install.sh --list-components` | Print component IDs, labels and defaults. |
| `bash install.sh --default` | Apply default-on components. |
| `bash install.sh --all` | Apply every component. |
| `bash install.sh --select ID,...` | Apply exactly the named components. |
| `bash install.sh --reconfigure ID,...` | Reapply those components through the same install operations. |
| `bash install.sh --uninstall ID,...` | Run the selected removal operations. |
| `bash install.sh --detect` | Print `ID<TAB>installed` or `ID<TAB>absent`. |
| `bash install.sh --export-selection` | Print selection JSON without applying it. |

The shared interface also accepts `--config NAME` (an installation JSON name
or path) and `--auth` (explicit permission for authenticated component actions).
`--config=NAME`, `--select=ID,...`, `--reconfigure=ID,...`,
`--uninstall=ID,...` and `--configure-component=ID` are equivalent forms.
Advanced discovery is available through `--list-configurable-components`,
`--list-select-configure-components` and `--list-component-config-values`;
`--configure-component ID` opens an available nested screen. Atomic owners
return empty advanced listings and reject unavailable nested configuration.

Explicit `--select ""` selects no optional components; a defined mandatory core
or installation preflight still runs. `--uninstall ""` is a no-op. Unknown or
duplicate IDs, missing operands and conflicting modes reject before component
installation/removal. Help, discovery, detection and export perform no installation.
Cancelling the component menu performs no install/removal. Configuration screens
may save their own settings when explicitly accepted.

The shared terminal screen uses arrows to move, Space to toggle, Enter to
apply and `q`/Escape to cancel; installed components support `u` for removal.
A right-arrow detail action appears where the owner provides configuration.
Removal-only selections skip core installation.

The licensed `.installer-support/` package is generated by
`linux_installation_scripts_functions`; `manifest.json` records provenance and
SHA-256 hashes, and `LICENSE.md` retains the MIT grant. It is a shared library
subset, not an application checkout. The default bootstrap requires no private
download or sibling repository. Explicit `ISC_COMPONENT_LIB_DIR` /
`ISC_FUNCTIONS_DIR` overrides remain available for development and the old setup
chain. Regenerate support from its owner rather than editing copies. Bash and
Python 3 are needed for this library; project build/runtime requirements above
still apply.

Components without a reversible uninstall callback clear their installation
receipt only; they do not undo installed packages, downloaded models or settings.
Live detection can therefore continue to report an installed resource afterward.
This applies to: `cryptsetup_tools`, `encrypted_volume`.

The command forms above describe the installer contract. Execute or test this
installer only in a disposable VM with disposable disks, as required by
`AGENTS.md`. The current verification is static; no disk operation or installer
command was run on the host.

For example, inspect IDs first, then use the same ID with either interface:

```bash
bash install.sh --list-components
bash install.sh --select cryptsetup_tools
bash install.sh --detect
bash install.sh --uninstall cryptsetup_tools
```
