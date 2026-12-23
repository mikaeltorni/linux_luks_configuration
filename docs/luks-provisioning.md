# How LUKS provisioning works: safety checks, system changes and recovery

[Back to the Linux LUKS Configuration README](../README.md)

> **Data-loss warning:** creating an encrypted volume permanently erases the selected device. Work only on a disposable virtual machine disk, with independent, verified backups.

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

When you answer the device questions in a terminal instead, retyping the device
path sets the confirmation and both acknowledgements for you, so existing
signatures on the device are not reported separately.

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
