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

## Rules

- Never run `insmod`, `rmmod` or `modprobe` on the active KBase stack.
- Never write into `/vendor` or `/vendor_dlkm` on a running device.
- Keep a known-good boot image and vendor_dlkm image before any test that
  replaces a module; see the safety constraints in the top-level `README.md`.
