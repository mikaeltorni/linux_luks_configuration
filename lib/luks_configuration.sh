#!/usr/bin/env bash
# luks_configuration.sh - Guarded LUKS2 volume provisioning and persistence.
#
# Public component functions are called by installer/components.sh. Provisioning
# requires LKS_TARGET_DEVICE, LKS_CONFIRM_DEVICE, and LKS_ALLOW_FORMAT=YES for
# a new container. Existing signatures require the additional explicit
# LKS_ALLOW_WIPE_SIGNATURES=YES acknowledgement.

# luks_prompt_passphrase - Collect the LUKS passphrase once, up front, into a
# mode-0600 file named by LKS_PASSPHRASE_FILE (a plain shell variable, never
# exported). The passphrase must not travel through the process environment:
# /proc/<pid>/environ exposes exported variables to every same-user process and
# to child processes. The volume step then formats/opens the device
# non-interactively (cryptsetup --key-file - fed from that file), so a passphrase
# prompt never appears mid-install when stdin is detached under the master
# installer. Only validates the file when LKS_PASSPHRASE_FILE is already set;
# errors when no terminal is available.
luks_prompt_passphrase() {
  if [ -n "${LKS_PASSPHRASE_FILE:-}" ]; then
    luks_validate_passphrase_file
    return
  fi
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    msg "ERROR: LUKS passphrase required; set LKS_PASSPHRASE_FILE to a mode-0600 file or run on a terminal"
    return 1
  fi
  local first second file
  while true; do
    printf 'Enter LUKS passphrase for the encrypted volume: ' >&2
    IFS= read -rs first; printf '\n' >&2
    printf 'Confirm LUKS passphrase: ' >&2
    IFS= read -rs second; printf '\n' >&2
    if [ -z "$first" ]; then
      printf 'Passphrase must not be empty.\n' >&2
    elif [ "$first" != "$second" ]; then
      printf 'Passphrases did not match; try again.\n' >&2
    else
      break
    fi
  done
  file="$(mktemp "${TMPDIR:-/tmp}/luks-passphrase.XXXXXX")" || return 1
  if ! ( umask 077; printf '%s' "$first" >"$file" ); then
    rm -f "$file"
    msg "ERROR: unable to write the LUKS passphrase file"
    return 1
  fi
  chmod 600 "$file"
  # Deliberately NOT exported: the Phase-2 child receives only this path (via the
  # 0600 config file) and reads the passphrase itself with luks_read_passphrase.
  LKS_PASSPHRASE_FILE="$file"
}

# luks_validate_passphrase_file - accept only a non-empty regular passphrase file
# that group and others cannot access. Errors go to stderr because callers pipe
# or capture stdout, where an error message could become the disk key.
# Parameters: none. Returns: zero when the file is usable, one otherwise.
luks_validate_passphrase_file() {
  printf 'parameters=none\n' >&2
  local file="${LKS_PASSPHRASE_FILE:-}" perms
  if [ -z "$file" ] || [ ! -f "$file" ] || [ ! -r "$file" ] || [ ! -s "$file" ]; then
    msg "ERROR: LKS_PASSPHRASE_FILE must name a non-empty readable file" >&2
    printf '1\n' >&2
    return 1
  fi
  perms="$(stat -c '%a' -- "$file" 2>/dev/null || true)"
  if ! [[ "$perms" =~ ^[0-7]{3,4}$ ]] || (( (8#$perms) & 8#077 )); then
    msg "ERROR: LKS_PASSPHRASE_FILE must not be accessible by group/other: $file" >&2
    printf '1\n' >&2
    return 1
  fi
  printf '0\n' >&2
}

# luks_read_passphrase - print the passphrase from the LKS_PASSPHRASE_FILE for
# piping into cryptsetup --key-file -. Prints nothing on stdout when the file is
# rejected; the passphrase is never exported.
# Parameters: none. Returns: zero and the passphrase on stdout, one otherwise.
luks_read_passphrase() {
  printf 'parameters=none\n' >&2
  luks_validate_passphrase_file || { printf '1\n' >&2; return 1; }
  cat -- "$LKS_PASSPHRASE_FILE" || { printf '1\n' >&2; return 1; }
  printf '0\n' >&2
}

# luks_shred_passphrase_file - remove the mode-0600 passphrase file once the
# volume step has consumed it, and clear the path variable. Parameters: none.
# Returns: zero always (best-effort cleanup).
luks_shred_passphrase_file() {
  local file="${LKS_PASSPHRASE_FILE:-}"
  if [ -n "$file" ] && [ -f "$file" ]; then
    shred -u -- "$file" 2>/dev/null || rm -f -- "$file"
  fi
  unset LKS_PASSPHRASE_FILE
  return 0
}

# luks_prompt_target_device - interactively choose and confirm the destructive
# LUKS target device, exporting the env the volume step expects. No-op when
# LKS_TARGET_DEVICE is already provided (the scriptable, automation path). The
# target is never inferred: the operator must type the device path and re-type it
# to confirm, satisfying the repository's explicit-target / exact-confirmation /
# opt-in-format safety boundary. Requires a terminal.
luks_prompt_target_device() {
  [ -n "${LKS_TARGET_DEVICE:-}" ] && return 0
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    msg "ERROR: LUKS target device required; set LKS_TARGET_DEVICE or run on a terminal"
    return 1
  fi
  printf 'Available block devices (the chosen target will be ERASED and encrypted):\n' >&2
  lsblk -dno NAME,SIZE,TYPE,MODEL 2>/dev/null | sed 's/^/  \/dev\//' >&2 || true
  local device canonical confirm
  while true; do
    printf 'LUKS target device path (e.g. /dev/vdb): ' >&2
    IFS= read -r device
    if [ -z "$device" ] || [ ! -b "$device" ]; then
      printf 'Not a block device: %s\n' "${device:-<empty>}" >&2
      continue
    fi
    canonical="$(readlink -f -- "$device")"
    printf 'This DESTROYS all data on %s. Re-type the device path to confirm: ' "$canonical" >&2
    IFS= read -r confirm
    if [ -n "$confirm" ] && [ "$(readlink -f -- "$confirm" 2>/dev/null)" = "$canonical" ]; then
      break
    fi
    printf 'Confirmation did not match; try again.\n' >&2
  done
  export LKS_TARGET_DEVICE="$device"
  export LKS_CONFIRM_DEVICE="$canonical"
  export LKS_ALLOW_FORMAT=YES
  export LKS_ALLOW_WIPE_SIGNATURES=YES
}

# notice_existing_env_var - print a clear notice when VAR already exists in the
#   current environment or in common system locations (shell rc files,
#   /etc/environment, the systemd user environment), so writing/exporting the
#   installer's LKS_* variables is transparent about any pre-existing value.
#   Args: $1 - variable name. Returns: 0 (always; notices are informational).
notice_existing_env_var() {
  local var="${1:-}" value="" where="" home="${TARGET_HOME:-${HOME:-}}" rc
  [ -n "$var" ] || return 0
  if [ -n "${!var+x}" ]; then
    value="${!var}"; where="current environment"
  else
    for rc in "$home/.bashrc" "$home/.profile" "$home/.zshrc" /etc/environment; do
      if [ -f "$rc" ] && grep -Eq "^[[:space:]]*(export[[:space:]]+)?${var}=" "$rc"; then
        value="$(grep -E "^[[:space:]]*(export[[:space:]]+)?${var}=" "$rc" | tail -n 1 | cut -d= -f2-)"
        where="$rc"; break
      fi
    done
    if [ -z "$where" ] && command -v systemctl >/dev/null 2>&1 \
       && systemctl --user show-environment 2>/dev/null | grep -q "^${var}="; then
      value="$(systemctl --user show-environment 2>/dev/null | grep "^${var}=" | cut -d= -f2-)"
      where="systemctl --user show-environment"
    fi
  fi
  if [ -n "$where" ]; then
    msg "Notice: ${var} already exists in ${where} (current value: ${value}) - the installer will overwrite/keep it"
  fi
  return 0
}

# luks_collect_config - prompt for the target device and passphrase up front and,
# when a destination file is given, write the resolved environment to it (mode
# 0600). The master installer runs this with a terminal before Phase 2 and then
# sources the file for the (stdin-detached) child run. The file carries
# LKS_PASSPHRASE_FILE — the PATH of the mode-0600 passphrase file, never the
# passphrase itself — so the Phase-2 child reads the passphrase from disk and
# feeds it to cryptsetup via stdin (--key-file -) without any process
# environment ever holding the secret.
luks_collect_config() {
  local outfile="${1:-}"
  luks_prompt_target_device || return 1
  luks_prompt_passphrase || return 1
  # The resolved LKS_* values below are exported into the outfile the Phase-2
  # child sources; say so when any of them already exists on this system.
  local var
  for var in LKS_TARGET_DEVICE LKS_CONFIRM_DEVICE LKS_ALLOW_FORMAT LKS_ALLOW_WIPE_SIGNATURES LKS_PASSPHRASE_FILE; do
    notice_existing_env_var "$var"
  done
  [ -z "$outfile" ] && return 0
  ( umask 077
    {
      printf 'export LKS_TARGET_DEVICE=%q\n' "$LKS_TARGET_DEVICE"
      printf 'export LKS_CONFIRM_DEVICE=%q\n' "$LKS_CONFIRM_DEVICE"
      printf 'export LKS_ALLOW_FORMAT=%q\n' "${LKS_ALLOW_FORMAT:-YES}"
      printf 'export LKS_ALLOW_WIPE_SIGNATURES=%q\n' "${LKS_ALLOW_WIPE_SIGNATURES:-YES}"
      printf 'export LKS_PASSPHRASE_FILE=%q\n' "$LKS_PASSPHRASE_FILE"
    } >"$outfile"
  )
}

# install_cryptsetup_tools - install the distro-supported LUKS and ext4 tools.
install_cryptsetup_tools() {
  msg "Installing LUKS tooling from Ubuntu repositories"
  apt_install cryptsetup cryptsetup-initramfs e2fsprogs util-linux
}

# detect_cryptsetup_tools - return success when required packages are installed.
detect_cryptsetup_tools() {
  local package_name
  for package_name in cryptsetup cryptsetup-initramfs e2fsprogs util-linux; do
    [ "$(dpkg-query -W -f='${Status}' "$package_name" 2>/dev/null || true)" = \
      "install ok installed" ] || return 1
  done
  return 0
}

# Validate runtime tools before inspecting a target.
# Parameters: none. Returns: zero if all required tools exist, one otherwise.
require_luks_commands() {
  printf 'parameters=none\n' >&2
  local command_name
  for command_name in cryptsetup findmnt lsblk wipefs blkid mkfs.ext4 mount; do
    need_cmd "$command_name" || { printf '1\n' >&2; return 1; }
  done
  printf '0\n' >&2
}

# canonical_luks_device - print and validate the explicitly configured device.
canonical_luks_device() {
  local requested="${LKS_TARGET_DEVICE:-}"
  if [ -z "$requested" ]; then
    msg "ERROR: LKS_TARGET_DEVICE must name the disposable-VM test device"
    return 1
  fi

  local device
  device="$(readlink -f -- "$requested")"
  if ! test -b "$device"; then
    msg "ERROR: LUKS target is not a block device: $requested"
    return 1
  fi

  printf '%s\n' "$device"
}

# assert_safe_luks_target - reject mounted devices and the running root chain.
# Args: $1 canonical block-device path.
assert_safe_luks_target() {
  local device="$1"
  local root_source ancestor mountpoint

  if findmnt -rn -S "$device" | grep -q .; then
    msg "ERROR: Refusing mounted LUKS target: $device"
    return 1
  fi

  while IFS= read -r mountpoint; do
    if [ -n "$mountpoint" ]; then
      msg "ERROR: Refusing target with mounted descendants: $device"
      return 1
    fi
  done < <(lsblk -nrpo MOUNTPOINT "$device")

  root_source="$(findmnt -nro SOURCE /)"
  if [ -b "$root_source" ]; then
    while IFS= read -r ancestor; do
      if [ "$(readlink -f -- "$ancestor")" = "$device" ]; then
        msg "ERROR: Refusing device that backs the running root filesystem: $device"
        return 1
      fi
    done < <(lsblk -sno PATH "$root_source")
  fi
}

# validate_luks_options - validate mapping and mount values used in system files.
validate_luks_options() {
  local mapping_name="$1" mount_point="$2"
  if [[ ! "$mapping_name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,126}$ ]]; then
    msg "ERROR: LKS_MAPPING_NAME must contain only safe mapper-name characters"
    return 1
  fi
  if [[ "$mount_point" != /* || "$mount_point" == "/" || "$mount_point" =~ [[:space:]] ]]; then
    msg "ERROR: LKS_MOUNT_POINT must be an absolute non-root path without whitespace"
    return 1
  fi
}

# require_format_confirmation - enforce exact acknowledgements for a new LUKS volume.
# Parameters: $1 - canonical block device. Returns: zero on consent, one otherwise.
require_format_confirmation() {
  printf 'device=%s\n' "$1" >&2
  local device="$1" signatures
  if [ "${LKS_ALLOW_FORMAT:-}" != "YES" ]; then
    msg "ERROR: Set LKS_ALLOW_FORMAT=YES to acknowledge destructive formatting"
    printf '1\n' >&2
    return 1
  fi
  if [ "${LKS_CONFIRM_DEVICE:-}" != "$device" ]; then
    msg "ERROR: LKS_CONFIRM_DEVICE must exactly equal the canonical target: $device"
    printf '1\n' >&2
    return 1
  fi

  signatures="$(wipefs --no-act "$device")" || { printf '1\n' >&2; return 1; }
  if [ -n "$signatures" ] && [ "${LKS_ALLOW_WIPE_SIGNATURES:-}" != "YES" ]; then
    msg "ERROR: Existing signatures detected; set LKS_ALLOW_WIPE_SIGNATURES=YES after review"
    printf '1\n' >&2
    return 1
  fi
  printf '0\n' >&2
}

# require_target_confirmation - require the canonical device for every volume action.
# Args: $1 canonical block-device path.
require_target_confirmation() {
  local device="$1" confirmation="${LKS_CONFIRM_DEVICE:-}"
  if [ "$confirmation" != "$device" ]; then
    msg "ERROR: LKS_CONFIRM_DEVICE must exactly equal the canonical target: $device"
    return 1
  fi
}

# open_luks_mapping - open the target or verify an existing mapping.
# Parameters: $1 - canonical device; $2 - mapping name.
# Returns: zero for a usable mapping, one otherwise. Prints "opened" for a new mapping.
open_luks_mapping() {
  printf 'device=%s mapping_name=%s\n' "$1" "$2" >&2
  local device="$1" mapping_name="$2" mapped_device="/dev/mapper/$2"
  if [ -e "$mapped_device" ]; then
    local active_device
    active_device="$(cryptsetup status "$mapping_name" | awk '$1 == "device:" { print $2; exit }')"
    if [ "$(readlink -f -- "$active_device")" != "$device" ]; then
      msg "ERROR: Existing mapping $mapping_name points to another device"
      printf '1\n' >&2
      return 1
    fi
    printf '0\n' >&2
    return 0
  fi

  msg "Opening LUKS mapping $mapping_name with the pre-collected passphrase" >&2
  luks_read_passphrase | cryptsetup open --key-file - "$device" "$mapping_name" || { printf '1\n' >&2; return 1; }
  printf 'opened\n'
  printf '0\n' >&2
}

# replace_tagged_line - atomically replace one repository-owned config record.
# Args: $1 file, $2 unique tag, $3 complete replacement line.
replace_tagged_line() {
  local target_file="$1" tag="$2" replacement="$3" temporary
  temporary="$(mktemp "$(dirname "$target_file")/.linux-luks.XXXXXX")"

  if [ -f "$target_file" ]; then
    grep -Fv -- "$tag" "$target_file" >"$temporary" || true
  fi
  printf '%s\n' "$replacement" >>"$temporary"
  install -m 0644 "$temporary" "$target_file"
  rm -f "$temporary"
}

# persist_luks_mapping - add idempotent crypttab and fstab records.
# Args: $1 device, $2 mapping name, $3 mount point.
persist_luks_mapping() {
  local device="$1" mapping_name="$2" mount_point="$3" uuid tag
  uuid="$(cryptsetup luksUUID "$device")"
  tag="# linux_luks_configuration:$mapping_name"

  [ -e /etc/crypttab ] || install -m 0644 /dev/null /etc/crypttab
  [ -e /etc/crypttab.linux_luks_configuration.bak ] || \
    cp -a /etc/crypttab /etc/crypttab.linux_luks_configuration.bak
  [ -e /etc/fstab.linux_luks_configuration.bak ] || \
    cp -a /etc/fstab /etc/fstab.linux_luks_configuration.bak

  replace_tagged_line /etc/crypttab "$tag" \
    "$mapping_name UUID=$uuid none luks $tag"
  replace_tagged_line /etc/fstab "$tag" \
    "/dev/mapper/$mapping_name $mount_point ext4 defaults,nofail 0 2 $tag"
  msg "Recorded $mapping_name in /etc/crypttab and /etc/fstab"
}

# configure_encrypted_volume - component entry point: run the volume step, then
# shred the mode-0600 passphrase file so the secret never lingers on disk.
# Parameters: none. Returns: zero after mounting, one on rejection or failure.
configure_encrypted_volume() {
  printf 'parameters=none\n' >&2
  local rc=0
  luks_configure_volume_impl || rc=1
  luks_shred_passphrase_file
  return "$rc"
}

# luks_close_new_mapping - close a mapping after a failed step, only if this run opened it.
# Parameters: $1 - state printed by open_luks_mapping; $2 - mapping name.
# Returns: zero when closed or left open for its earlier owner, one when closing fails.
luks_close_new_mapping() {
  printf 'mapping_state=%s mapping_name=%s\n' "$1" "$2" >&2
  local mapping_state="$1" mapping_name="$2"
  if [ "$mapping_state" = "opened" ]; then
    cryptsetup close "$mapping_name" || { printf '1\n' >&2; return 1; }
  fi
  printf '0\n' >&2
}

# luks_configure_volume_impl - create or reuse one LUKS2/ext4 data volume.
# Parameters: none. Returns: zero after mounting, one on rejection or failure.
luks_configure_volume_impl() {
  if ! is_root; then
    msg "ERROR: Encrypted-volume configuration requires sudo"
    printf '1\n' >&2
    return 1
  fi

  require_luks_commands || { printf '1\n' >&2; return 1; }
  local device mapping_name mount_point mapping_state filesystem probe_status=0
  device="$(canonical_luks_device)" || { printf '1\n' >&2; return 1; }
  mapping_name="${LKS_MAPPING_NAME:-secure_data}"
  mount_point="${LKS_MOUNT_POINT:-/mnt/secure_data}"
  validate_luks_options "$mapping_name" "$mount_point" || { printf '1\n' >&2; return 1; }
  assert_safe_luks_target "$device" || { printf '1\n' >&2; return 1; }
  require_target_confirmation "$device" || { printf '1\n' >&2; return 1; }

  # The passphrase is collected up front (luks_prompt_passphrase) into the
  # mode-0600 LKS_PASSPHRASE_FILE so the format and open steps run
  # non-interactively. The file is read back with luks_read_passphrase and piped
  # to cryptsetup --key-file -; it is never exported into any process
  # environment. Under the master installer the Phase-2 child receives only the
  # file path and reads the passphrase itself; re-prompt here only as a fallback
  # when a terminal is available.
  luks_prompt_passphrase || { printf '1\n' >&2; return 1; }

  if ! cryptsetup isLuks "$device"; then
    require_format_confirmation "$device" || { printf '1\n' >&2; return 1; }
    msg "Formatting confirmed target as LUKS2: $device"
    luks_read_passphrase | cryptsetup luksFormat --type luks2 --batch-mode --key-file - "$device" || { printf '1\n' >&2; return 1; }
  else
    msg "Reusing existing LUKS container: $device"
  fi

  mapping_state="$(open_luks_mapping "$device" "$mapping_name")" || { printf '1\n' >&2; return 1; }
  filesystem="$(blkid -p -o value -s TYPE "/dev/mapper/$mapping_name")" || probe_status=$?
  if (( probe_status != 0 && probe_status != 2 )); then
    msg "ERROR: Unable to identify the filesystem in $mapping_name"
    luks_close_new_mapping "$mapping_state" "$mapping_name"
    printf '1\n' >&2
    return 1
  fi
  if [ -z "$filesystem" ]; then
    msg "Creating ext4 filesystem inside $mapping_name"
    if ! mkfs.ext4 -L "$mapping_name" "/dev/mapper/$mapping_name"; then
      luks_close_new_mapping "$mapping_state" "$mapping_name"
      printf '1\n' >&2
      return 1
    fi
  elif [ "$filesystem" != "ext4" ]; then
    msg "ERROR: Existing mapped filesystem is $filesystem, expected ext4"
    luks_close_new_mapping "$mapping_state" "$mapping_name"
    printf '1\n' >&2
    return 1
  fi

  persist_luks_mapping "$device" "$mapping_name" "$mount_point" || { printf '1\n' >&2; return 1; }
  install -d -m 0755 "$mount_point" || { printf '1\n' >&2; return 1; }
  if ! findmnt -rn "$mount_point" >/dev/null; then
    if ! mount "/dev/mapper/$mapping_name" "$mount_point"; then
      luks_close_new_mapping "$mapping_state" "$mapping_name"
      printf '1\n' >&2
      return 1
    fi
  fi
  msg "Encrypted volume is mounted at $mount_point"
  printf '0\n' >&2
}

# detect_encrypted_volume - detect only an explicitly named existing LUKS target.
detect_encrypted_volume() {
  local requested="${LKS_TARGET_DEVICE:-}"
  command -v cryptsetup >/dev/null 2>&1 && \
    [ -n "$requested" ] && [ -b "$requested" ] && cryptsetup isLuks "$requested"
}
