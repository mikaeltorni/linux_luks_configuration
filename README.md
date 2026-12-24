# Linux LUKS Configuration — LUKS provisioning installer

This repository is part of [Mt_stack](https://github.com/mikaeltorni/mt_stack), a collection of independent Linux setup projects.

Linux LUKS Configuration is a LUKS provisioning installer that provides opt-in encryption tools and explicit device confirmation for Ubuntu administrators.

LUKS (Linux Unified Key Setup) is the standard way to encrypt a disk or partition on Linux. This installer can add the encryption tools, or turn one empty device into an encrypted volume that is mounted at boot. It is for administrators who understand disk devices and want to try this on a disposable virtual machine first.

> **⚠️ Data-loss and encryption warnings**
>
> - **Creating an encrypted volume permanently erases the device you select.**
> - **A lost passphrase means lost data.** There is no recovery key or reset.
> - A wrong device, passphrase, recovery key or configuration value can destroy data, stop the system from working, or make encrypted data unrecoverable.
> - Make independent backups and **check that you can restore them** before you start.
> - Test every change in a disposable virtual machine before using physical hardware.
> - You are responsible for reviewing the commands, choosing the device, protecting passphrases and confirming that your recovery procedure works.
>
> You use this project entirely at your own risk. The authors and contributors are not liable for data loss, hardware damage, service interruption, loss of access, security incidents, lost profits, or any other direct, indirect, incidental, special, exemplary or consequential damages. There is no guarantee that the scripts suit any particular system or purpose. See the [license](LICENSE.md) and [disclaimer](DISCLAIMER.md).

[![Last commit](https://img.shields.io/github/last-commit/mikaeltorni/linux_luks_configuration)](https://github.com/mikaeltorni/linux_luks_configuration/commits/master)
[![Commit activity](https://img.shields.io/github/commit-activity/m/mikaeltorni/linux_luks_configuration)](https://github.com/mikaeltorni/linux_luks_configuration/graphs/commit-activity)
[![Issues](https://img.shields.io/github/issues/mikaeltorni/linux_luks_configuration)](https://github.com/mikaeltorni/linux_luks_configuration/issues)

[Inspect safely](#inspect-the-installer-components) · [Requirements](#requirements) · [Installation](#install-cryptsetup-tools-or-create-an-encrypted-volume) · [Configuration](#luks-environment-variables) · [Uninstall](#no-uninstall-step-by-design) · [FAQ](#frequently-asked-questions) · [MT Stack project guide](https://github.com/mikaeltorni/mt_stack#related-linux-setup-projects) · [MIT License](LICENSE.md)

## What the LUKS provisioning installer does

- **Changes nothing by default.** Both components are off until you select them.
- **`cryptsetup_tools`** installs the packages `cryptsetup`, `cryptsetup-initramfs`, `e2fsprogs` and `util-linux`.
- **`encrypted_volume`** creates a LUKS2 volume with an ext4 filesystem, mounts it, and adds it to `/etc/crypttab` and `/etc/fstab`.
- **Asks you to confirm the exact device** and refuses mounted devices and disks used by the running system.
- **Keeps the passphrase out of environment variables** and passes it through a private file instead.

It does not encrypt an existing Ubuntu installation, your root disk or a device while keeping its data.

## Requirements

- **Tested on:** a disposable Ubuntu 24.04.5 LTS (x86_64) virtual machine. Physical hardware has not been tested.
- Ubuntu with `sudo` access.
- Verified, independent backups.
- For `encrypted_volume`: the `cryptsetup_tools` component and an empty, unmounted device that you can afford to erase.

## Inspect the installer components

Start in a disposable Ubuntu virtual machine. This lists the components and changes no disk:

```bash
git clone https://github.com/mikaeltorni/linux_luks_configuration.git
cd linux_luks_configuration
bash install.sh --list-components
```

The list shows each component ID, its label and its default state.

![Terminal output from the installer query, showing component IDs, labels and default states.](docs/component-catalog.png)

## Install cryptsetup tools or create an encrypted volume

### Install only the encryption tools

This installs packages and does not touch any disk:

```bash
sudo bash install.sh --select cryptsetup_tools
```

### Create an encrypted volume

> **⚠️ This erases the selected device.** Confirm its name, size and model with `lsblk` first.

```bash
lsblk -o NAME,SIZE,TYPE,MODEL,MOUNTPOINTS
sudo bash install.sh --select encrypted_volume
```

The installer lists the devices, asks for a device path and asks you to type it again. It then asks for the passphrase twice. **Retyping the device path is your permission to erase it, including any data already on it.** Nothing else will ask you.

Use `--select encrypted_volume` rather than picking the volume from the menu: the device and passphrase questions only appear when the component is named on the command line. Avoid `--all`, because it also selects the volume.

If the device already holds a LUKS volume, the installer opens it with your passphrase and does not format it.

### Verify the encrypted volume

```bash
findmnt /mnt/secure_data
sudo cryptsetup status secure_data
```

At each boot, Ubuntu asks for the passphrase and mounts the volume at `/mnt/secure_data`. Before relying on the volume, restart the virtual machine and check that it opens again. The [LUKS provisioning guide](docs/luks-provisioning.md) lists the exact system changes and the manual commands to open and close the volume.

You can also find this project through [MT Stack](https://github.com/mikaeltorni/mt_stack).

## LUKS environment variables

You only need these to run without questions or to change the volume name or mount point. Put them after `sudo` on the same command. The installer never saves them.

| Variable | Default | What it does |
| --- | --- | --- |
| `LKS_TARGET_DEVICE` | asked in the terminal | Device to use. **Its contents will be erased** unless it already holds a LUKS volume |
| `LKS_CONFIRM_DEVICE` | unset | Must be the exact, resolved path of the same device |
| `LKS_ALLOW_FORMAT` | unset | Must be `YES` to allow formatting |
| `LKS_ALLOW_WIPE_SIGNATURES` | unset | Must be `YES` as well if the device already has a filesystem or partition signature |
| `LKS_PASSPHRASE_FILE` | asked in the terminal | File holding the passphrase; mode `0600` and not empty |
| `LKS_MAPPING_NAME` | `secure_data` | Name under `/dev/mapper/` |
| `LKS_MOUNT_POINT` | `/mnt/secure_data` | Where the volume is mounted |

> **⚠️ Passphrase file:** the installer **destroys this file** after using it, so keep the passphrase somewhere safe as well. Write the file without a final line break. A line break would become part of the passphrase, and typing the passphrase at boot would then fail. The installer passes the contents to `cryptsetup --key-file -`, so the passphrase itself is never an environment variable.

See [LUKS installer commands and configuration](docs/configuration.md) for every command-line option and the saved-answers mode used by other installers.

## No uninstall step, by design

`bash install.sh --uninstall` only clears the installer's own record. It does not close or erase a volume, edit `/etc/crypttab` or `/etc/fstab`, or remove packages. Automatic removal could destroy your data or remove the tools needed to open other encrypted disks.

To remove a volume yourself, follow the [manual removal steps](docs/luks-provisioning.md#using-the-encrypted-volume). **Erasing the LUKS header makes the data on the volume permanently unreadable.**

To update the installer, run `git pull`. This does not change existing volumes.

## Frequently asked questions

### What is enabled by default?

Nothing. Both components are off, so a default run leaves your disks and packages unchanged.

### How do I inspect the LUKS installer safely?

Run `bash install.sh --list-components` in a disposable Ubuntu virtual machine. It lists the components without selecting a device.

### Can I install only cryptsetup tools?

Yes. Select `cryptsetup_tools`. The `encrypted_volume` component is separate and is never added for you.

### Which disk does encrypted-volume provisioning use?

Only the device you name and confirm. The installer never picks one for you. Test with an extra virtual machine disk, and check your backups before any run that can format data.

### Does uninstalling erase an encrypted volume?

No. Uninstalling only clears the installer's record. Removing or recovering a volume is a manual task.

### Do I need to log out or restart?

Not to use the volume: the installer opens and mounts it straight away. Restart once anyway, before you store anything on it, to check that Ubuntu asks for the passphrase and mounts it.

### Does the installer back up my encryption header or passphrase?

No. **If the LUKS header at the start of the device is damaged, or you lose the passphrase, the data is gone.** Keep the passphrase somewhere safe, and keep separate backups of the files themselves. The installer only backs up `/etc/crypttab` and `/etc/fstab`, once, before its first change.

### Why does the installer refuse my device?

The device may be mounted, be part of the running system, or not match the confirmed path. In a run without questions, `LKS_ALLOW_FORMAT=YES` may also be missing. Read the `ERROR` line, and do not work around the check until you are certain which device you are using.

## Development and related Linux setup projects

- [Disposable VM testing](docs/development.md) explains the test disk and the static checks.
- [Linux Installation Setup](https://github.com/mikaeltorni/linux_installations_setup) installs Ubuntu packages and desktop applications.
- [Linux Installation Scripts Functions](https://github.com/mikaeltorni/linux_installation_scripts_functions) is the shared installer framework, already included here.

## License

Released under the [MIT License](LICENSE.md). The software comes without warranty; read the [disclaimer](DISCLAIMER.md) before using it.
