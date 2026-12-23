# Test the LUKS installer in a disposable VM

[Back to the Linux LUKS Configuration README](../README.md)

> **Data-loss warning:** creating an encrypted volume permanently erases the selected device. Work only on a disposable virtual machine disk, with independent, verified backups.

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


## Static checks

These checks read the source without running the installer:

```bash
python3 -m pytest tests/test_static_contract.py
```

Outside a disposable VM, run only static checks.
