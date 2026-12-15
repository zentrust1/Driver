# Inspection and validation helpers

Read-only helpers referenced by the project milestones. Nothing here flashes,
loads, unloads, or rebuilds anything on a device.

## `inspect-mali-modules.sh`

Collects the measurement set required by `profiles/advan-x1/README.md` before
any test flash: kernel release, Mali module metadata (vermagic, srcversion,
license, depends, signature), file sizes and SHA-256 hashes, symbol counts,
`modules.dep` order, device-node permissions and SELinux label, and the recent
GPU-related `dmesg` tail.

```sh
adb push scripts/inspect-mali-modules.sh /data/local/tmp/
adb shell sh /data/local/tmp/inspect-mali-modules.sh > mali-inventory.txt
```

Some sections need root (`su`) and simply report themselves as unavailable
without it. Review the output before attaching it to an issue or commit: it can
contain a build fingerprint and serial-adjacent paths.

## `check-symbols.sh`

Compares a module's undefined symbols against a kernel `Module.symvers` and
splits them into "satisfied by vmlinux" and "must come from companion modules".
This is the mechanical version of the analysis in
`docs/mtk-interface-contract.md`.

```sh
scripts/check-symbols.sh artifacts/kernel-abi-5.10.276-32/Module.symvers mali_kbase_mt6789.ko
```

On a phone without binutils it falls back to `su -c "readelf -sW ..."`, which
still only reads the file. If you already captured a symbol dump, reuse it with
`SYMS_FILE=symbols.txt` to avoid touching the device at all.

## Rules

- Never run `insmod`, `rmmod` or `modprobe` on the active KBase stack.
- Never write into `/vendor` or `/vendor_dlkm` on a running device.
- Keep a known-good boot image and vendor_dlkm image before any test that
  replaces a module; see the safety constraints in the top-level `README.md`.
