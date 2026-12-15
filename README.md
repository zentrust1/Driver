# Advan X1 Mali KBase / PanVK Research

> Experimental research repository. Nothing here is a flashable kernel, module, or Android driver yet.

## Target

- Device: Advan X1 (6781)
- SoC: MediaTek MT6789H / Helio G100
- GPU: Mali-G57 MC2 (Valhall v9, Job Manager)
- Kernel target: GKI 5.10.276
- Current device KBase baseline: vendor MTK/ARM r32p1

## Project goal

Investigate a safe backport/adaptation path for Mali KBase r43p0 on the 5.10.276 kernel, then evaluate Mesa PanVK's KBase backend and Android WSI on this device.

## Architecture under investigation

Android Vulkan application
→ Android Vulkan loader / Android WSI
→ Mesa PanVK
→ Panfrost KBase kernel-mode backend (KBase UAPI/ioctl)
→ adapted MTK Mali KBase
→ MTK GPU platform integration
→ Mali-G57 MC2

## Important constraints

- r43p0 is not a drop-in replacement for the device's r32p1 driver.
- Kernel API compatibility, CONFIG_MODVERSIONS symbol CRCs, exported symbols, module dependencies, ioctl/UAPI layout, DMA-BUF behavior, and Android gralloc/WSI must be audited.
- MTK platform integration (clocks, power, gpufreq/GED, voltage, QoS, memory and thermal hooks) must be preserved or deliberately ported.
- Do not unload the active KBase module on a running Android system.
- Do not flash experimental modules until build and ABI checks pass and a recovery path is available.

## Milestones

1. Inventory r32p1 device baseline and r43p0 source.
2. Compare KBase UAPI, kernel interfaces, and MTK platform hooks.
3. Write a 5.10.276 compatibility/porting plan.
4. Build-only validation; no flashing.
5. Static module, symbol CRC, dependency, and ABI checks.
6. Controlled boot and GPU validation with recovery available.
7. PanVK Android loader, dma-buf import, swapchain, and application tests.

## Repository layout

- `docs/`: architecture, ABI notes, source and import audits, porting decisions, test plans.
- `kernel-backport/`: future KBase adaptation patches.
- `mesa/`: PanVK integration notes and build configuration.
- `profiles/advan-x1/`: device-specific baseline and platform notes.
- `scripts/`: read-only inspection and validation helpers, starting with the Mali module inventory.

## Status

Research and audit only. The r43p0 source is now stored on the
`Gki-yozora:backport-mali-r43p0-drivers` branch, but it is not wired into the
kernel build, has no MT6789 platform glue, and has never been compiled or
tested. See `docs/import-audit-r43p0-gki-branch.md` for the verified findings
and the ordered next steps.

Two further documents carry the current evidence base:

- `docs/device-baseline-live.md` — read-only measurements of the running
  device: kernel build identity, Mali module hashes and vermagic, the 15-module
  dependency chain, symbol counts, device-node labels.
- `docs/abi-checklist.md` — every ABI/UAPI gate with its method, pass criterion
  and current status.
- `docs/mtk-interface-contract.md` — the 45 MTK symbols a ported KBase must keep,
  derived from the live module and the captured symbol table.
- `docs/source-inventory.md` — where every source input comes from, pinned by
  repository, branch and commit, including the vendor 6.12 caveat.
- `docs/panvk-system-wide.md` — what "system-wide PanVK" requires on this ROM:
  the Vulkan HAL shim that must be replaced, the overlay path already proven on
  the device, and why the KBase `.ko` cannot use the same mechanism.
- `docs/kbase-glue-bridge.md` — how r43p0 is built over the stock MTK glue:
  the 45 symbols with their owner modules, the CRC bridge extracted from the
  stock module's `__versions`, the header shim, and the 5.10 API layer.
- `artifacts/kernel-abi-5.10.276-32/` — the kernel's own `Module.symvers` and
  `.config`, so symbol checks are reproducible instead of guessed.

Known point of confusion, now resolved: the Mali modules on disk declare
vermagic `5.10.233-android12-9-...` while the running kernel reports
`5.10.276-Yozora-KernelSU-Next`. Under `CONFIG_MODVERSIONS` the release prefix
is ignored and only the flag string is compared, so this is expected and not a
bypass. The real gate is symbol CRC compatibility against the running kernel
build. See `docs/device-baseline-live.md` §3.

No kernel source in this repository has been modified and no driver has been
built, loaded, or flashed.

## Build (GitHub Actions)

`.github/workflows/build-mali-r43p0.yml` builds the Valhall r43p0 KBase module
against the captured 5.10.276 configuration and symbol table. It builds only:
it does not load, flash, or touch a device.

Inputs: `mali_release` (`mali-r43p0` by default), `kernel_ref`
(`sublevel-276`), and `enable_mtk_platform` (off by default, because the MTK
platform blocks need 6.12-era glue headers).

The MTK platform blocks are deliberately disabled in the first iteration so the
build can reach an actual compile instead of stopping on missing headers. Each
run uploads the full build log even when it fails, which is the point: the log
is the work item.
