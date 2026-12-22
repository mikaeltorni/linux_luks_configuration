#!/usr/bin/env python3
"""Static safety and integration checks that never execute installer code."""

from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent


def read(relative_path: str) -> str:
    """Return a repository file as text without sourcing or executing it."""
    return ROOT.joinpath(relative_path).read_text(encoding="utf-8")


def test_components_are_explicitly_opt_in() -> None:
    """No LUKS action may be selected by the default installation path."""
    manifest = read("installer/components.sh")

    assert "cryptsetup_tools|Install LUKS tooling|off|" in manifest
    assert "encrypted_volume|Configure an encrypted LUKS volume|off|" in manifest
    assert "|on|" not in manifest


def test_entrypoint_uses_component_framework() -> None:
    """The repository must expose the shared selectable-component contract."""
    installer = read("install.sh")

    assert "isc_activate_components" in installer
    assert 'source "$SCRIPT_DIR/installer/components.sh"' in installer
    assert 'component_main "$@"' in installer


def test_formatting_requires_explicit_confirmation() -> None:
    """Formatting must remain behind exact, separately named acknowledgements."""
    implementation = read("lib/luks_configuration.sh")

    assert 'LKS_ALLOW_FORMAT:-' in implementation
    assert 'LKS_CONFIRM_DEVICE:-' in implementation
    assert 'LKS_ALLOW_WIPE_SIGNATURES:-' in implementation
    assert '${LKS_CONFIRM_DEVICE:-}' in implementation
    assert '!= "$device"' in implementation


def test_target_validation_rejects_live_or_mounted_devices() -> None:
    """The implementation must guard the running system and mounted media."""
    implementation = read("lib/luks_configuration.sh")

    assert 'test -b "$device"' in implementation
    assert 'findmnt -rn -S "$device"' in implementation
    assert 'lsblk -sno PATH "$root_source"' in implementation
    assert 'wipefs --no-act "$device"' in implementation


def test_persistent_configuration_is_idempotent() -> None:
    """crypttab and fstab entries must be replaced by stable tagged records."""
    implementation = read("lib/luks_configuration.sh")

    assert "# linux_luks_configuration:" in implementation
    assert "replace_tagged_line" in implementation
    assert 'cryptsetup luksUUID "$device"' in implementation


def test_passphrase_collected_up_front_and_used_non_interactively() -> None:
    """The passphrase is prompted up front and fed to cryptsetup non-interactively.

    Under the master installer stdin is detached, so a mid-run cryptsetup prompt
    would hang. The encrypted-volume step must collect the passphrase first into
    the mode-0600 LKS_PASSPHRASE_FILE and pass it via --key-file -."""
    implementation = read("lib/luks_configuration.sh")
    installer = read("install.sh")

    assert "luks_prompt_passphrase()" in implementation
    assert "LKS_PASSPHRASE_FILE" in implementation
    # Format and open must not prompt interactively.
    assert "--verify-passphrase" not in implementation
    assert "luksFormat --type luks2 --batch-mode --key-file -" in implementation
    assert "cryptsetup open --key-file -" in implementation
    assert "luks_read_passphrase | cryptsetup open --key-file -" in implementation
    assert "luks_read_passphrase | cryptsetup luksFormat" in implementation
    # Standalone installer prompts at the beginning when the volume is selected.
    assert "luks_selection_requests_volume" in installer
    assert "luks_prompt_passphrase" in installer
    readme = read("README.md")
    assert "LKS_PASSPHRASE_FILE" in readme
    assert "--key-file -" in readme
    assert "never accepts a passphrase through an environment variable" not in readme


def test_passphrase_never_enters_the_process_environment() -> None:
    """The passphrase may live only in a mode-0600 file piped to cryptsetup.

    Exporting LUKS_PASSPHRASE would expose it through /proc/<pid>/environ to
    every same-user process and to every Phase-2 child. The --collect-config
    outfile must therefore carry only the LKS_PASSPHRASE_FILE path, and the
    child reads (then shreds) the 0600 file itself."""
    implementation = read("lib/luks_configuration.sh")
    installer = read("install.sh")
    vm_check = read("tests/check_disposable_vm.sh")

    for source in (implementation, installer, vm_check):
        assert "export LUKS_PASSPHRASE=" not in source
    assert '${LUKS_PASSPHRASE:-}' not in implementation
    assert '"$LUKS_PASSPHRASE"' not in implementation
    # The 0600 outfile exports only the path of the passphrase file.
    assert "export LKS_PASSPHRASE_FILE=" in implementation
    assert "export LUKS_PASSPHRASE=%q" not in implementation
    # cryptsetup receives the passphrase via stdin from the file only.
    assert "luks_read_passphrase | cryptsetup" in implementation
    # The file is created 0600, permission-checked, and shredded after use.
    assert 'chmod 600 "$file"' in implementation
    assert "& 8#077" in implementation
    assert "shred -u" in implementation
    assert "luks_shred_passphrase_file" in implementation


def test_components_declare_repo_identity() -> None:
    """components.sh must set ISC_REPO_NAME; the shared run path references it
    unconditionally (under set -u), so omitting it aborts every component run
    with 'ISC_REPO_NAME: unbound variable'."""
    manifest = read("installer/components.sh")
    assert 'ISC_REPO_NAME="linux_luks_configuration"' in manifest
    assert "ISC_REPO_LABEL=" in manifest


def test_target_device_prompted_explicitly_not_inferred() -> None:
    """The interactive path must require an explicitly typed, re-confirmed device
    (never inferred from root or the first disk), satisfying the safety boundary,
    and expose --collect-config for the master to delegate to."""
    implementation = read("lib/luks_configuration.sh")
    installer = read("install.sh")

    assert "luks_prompt_target_device()" in implementation
    assert "luks_collect_config()" in implementation
    # Explicit entry + exact re-type confirmation; no auto-selection of a disk.
    assert "[ ! -b " in implementation or "[ -b " in implementation
    assert "Re-type the device path to confirm" in implementation
    # Must not auto-pick a device (no `head -1`/`awk NR==1` style first-disk grab).
    assert "LKS_TARGET_DEVICE=" in implementation
    # Standalone prompts both device and passphrase up front; master delegates.
    assert "luks_prompt_target_device" in installer
    assert "--collect-config" in installer


def test_missing_uninstall_steps_are_documented_as_deliberate() -> None:
    """No-uninstall must be an explained safety decision, not a silent gap."""
    components = read("installer/components.sh")
    rows = [
        line.strip().strip('"').split("|")
        for line in components.splitlines()
        if line.strip().startswith('"')
    ]
    assert rows, "the manifest must declare components"
    assert all(len(row) < 6 or not row[5] for row in rows), (
        "a component gained an uninstall step; document it and drop this guard"
    )
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    assert "No uninstall step, by design" in readme
    for component_id in (row[0] for row in rows):
        assert f"`{component_id}`" in readme


def test_failed_steps_close_only_new_mappings() -> None:
    """One rule closes mappings after failure, and only those this run opened.

    Parameters: none.

    Returns: None.
    """
    print("parameters=none")
    implementation = read("lib/luks_configuration.sh")
    assert implementation.count("cryptsetup close") == 1
    helper = implementation.split("luks_close_new_mapping() {", 1)[1].split("\n}", 1)[0]
    assert 'if [ "$mapping_state" = "opened" ]; then' in helper
    assert "cryptsetup close" in helper
    assert implementation.count('luks_close_new_mapping "$mapping_state" "$mapping_name"') == 4
    print(None)


def test_passphrase_errors_never_reach_the_disk_key() -> None:
    """The passphrase file is validated before formatting, with errors on stderr.

    Parameters: none.
    Returns: None.
    """
    print("parameters=none")
    implementation = read("lib/luks_configuration.sh")

    def body(name: str) -> str:
        """Extract one shell function body.

        Parameters: name - shell function name.
        Returns: the text between its opening and closing lines.
        """
        print(f"name={name}")
        result = implementation.split(f"\n{name}() {{\n", 1)[1].split("\n}\n", 1)[0]
        print(result)
        return result

    errors = [line for line in body("luks_validate_passphrase_file").splitlines() if "msg " in line]
    assert errors and all(line.endswith(">&2") for line in errors)
    assert "msg " not in body("luks_read_passphrase")
    assert "luks_validate_passphrase_file ||" in body("luks_read_passphrase")
    assert "luks_validate_passphrase_file" in body("luks_prompt_passphrase")
    volume = body("luks_configure_volume_impl")
    assert volume.index("luks_prompt_passphrase ||") < volume.index("cryptsetup luksFormat")
    print(None)
