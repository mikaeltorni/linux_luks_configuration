#!/usr/bin/env bash
set -euo pipefail
test "$(hostname)" = mt-stack-luks-fixture
test "$(cat /var/lib/cloud/data/instance-id)" = mt-stack-luks-fixture
test -b /dev/disk/by-id/virtio-mtstack-luks-fixture
target="$(readlink -f /dev/disk/by-id/virtio-mtstack-luks-fixture)"
test "$(lsblk -nd -o SERIAL "$target")" = mtstack-luks-fixture
test "$(blockdev --getsize64 "$target")" = 201326592
test -z "$(wipefs --no-act "$target")"
cd "$1"
export DEBIAN_FRONTEND=noninteractive
export LKS_TARGET_DEVICE="$target" LKS_MAPPING_NAME=mtstack_fixture LKS_MOUNT_POINT=/mnt/mtstack_fixture
# The passphrase travels in a mode-0600 file (LKS_PASSPHRASE_FILE), never in the
# exported environment; the installer pipes it to cryptsetup via --key-file -.
luks_passphrase_file="$(mktemp)"
chmod 600 "$luks_passphrase_file"
printf '%s' 'disposable-test-only' >"$luks_passphrase_file"
export LKS_PASSPHRASE_FILE="$luks_passphrase_file"
bash install.sh --list-components > ~/components.log 2>&1
grep -Fxq $'encrypted_volume\tConfigure an encrypted LUKS volume\toff' ~/components.log
bash install.sh --default > ~/defaults.log 2>&1
test -z "$(wipefs --no-act "$target")"
printf '%s\n' 'PASS: discovery and the default selection leave the test disk blank'
apt-get update > ~/apt-update.log 2>&1
bash install.sh --select cryptsetup_tools > ~/tools.log 2>&1
command -v cryptsetup >/dev/null
if LKS_CONFIRM_DEVICE="$target" bash install.sh --select encrypted_volume > ~/no-opt-in.log 2>&1; then
    printf '%s\n' 'Unacknowledged formatting unexpectedly returned success' >&2
    exit 1
fi
grep -q 'LKS_ALLOW_FORMAT=YES' ~/no-opt-in.log
test -z "$(wipefs --no-act "$target")"
if LKS_CONFIRM_DEVICE=/dev/incorrect-fixture LKS_ALLOW_FORMAT=YES bash install.sh --select encrypted_volume > ~/wrong-disk.log 2>&1; then
    printf '%s\n' 'Incorrect target confirmation unexpectedly returned success' >&2
    exit 1
fi
grep -q 'LKS_CONFIRM_DEVICE must exactly equal' ~/wrong-disk.log
test -z "$(wipefs --no-act "$target")"
printf '%s\n' 'PASS: missing format acknowledgement and mismatched device confirmation leave disk blank'
export LKS_CONFIRM_DEVICE="$target"
LKS_ALLOW_FORMAT=YES bash install.sh --select encrypted_volume > ~/install-volume.log 2>&1
cryptsetup isLuks "$target"
uuid=$(cryptsetup luksUUID "$target")
[[ "$(findmnt -nro FSTYPE "$LKS_MOUNT_POINT")" == ext4 ]]
printf '%s\n' 'preserved fixture data' > "$LKS_MOUNT_POINT/witness"
bash install.sh --detect > ~/detect.log 2>&1
grep -Fxq $'encrypted_volume\tinstalled' ~/detect.log
umount "$LKS_MOUNT_POINT"
cryptsetup close "$LKS_MAPPING_NAME"
bash install.sh --reconfigure encrypted_volume > ~/reconfigure.log 2>&1
test "$(cryptsetup luksUUID "$target")" = "$uuid"
grep -Fxq 'preserved fixture data' "$LKS_MOUNT_POINT/witness"
bash install.sh --uninstall encrypted_volume > ~/receipt.log 2>&1
test "$(cryptsetup luksUUID "$target")" = "$uuid"
grep -Fxq 'preserved fixture data' "$LKS_MOUNT_POINT/witness"
printf '%s\n' 'PASS: install, detect, closed-volume reconfigure, and receipt removal preserve the expected volume and data'
