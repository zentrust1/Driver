# Initial source audit: r32p1 vs r43p0 vs PanVK

Audit date: 2026-12-15

Sources inspected:
- MTK vendor modules, branch `lineage-23.2`, under `gpu/gpu_mali/mali_valhall/mali-r32p1`
- Same repository/branch under `gpu/gpu_mali/mali_valhall/mali-r43p0`
- `zenithblue-oss/panvk-kbase-android`, main branch, README, `sources.lock`, and `profiles/g57-v9-jm.json`

This is a source-level reconnaissance report, not a successful build or a claim of ABI compatibility.

## 1. GPU architecture direction

The PanVK reference profile identifies Mali-G57 as Panfrost architecture v9 with the Job Manager (JM) frontend. That matches the known Advan X1 GPU family (Mali-G57 MC2 / Valhall v9 JM), so the relevant PanVK route is the G57-v9-JM path, not a CSF-only path.

The reference profile is for Lenovo TB336FU / MT6835, not Advan X1 / MT6789H. Its GPU ID and test results must not be copied as Advan X1 facts. We still need the actual GPU ID and property dump from the Advan device.

## 2. r32p1 and r43p0 are not interchangeable

The inspected source trees have different KBase generations and MTK integration layers.

Observed build metadata:
- r32p1 Makefile release name defaults to `r32p1-01eac0`.
- r43p0 Makefile release name defaults to `r43p0-00dev1`.
- Both build through MTK-specific Kbuild glue, but the glue has changed.

The r43p0 Kbuild glue adds/uses newer platform interfaces and options, including:
- `CONFIG_MALI_MTK_LOG_BUFFER`
- `CONFIG_MALI_MTK_SYSFS`, `PROC_FS`, `DEBUG_FS`
- `CONFIG_MALI_MTK_MEMTRACK`
- `CONFIG_MALI_MTK_DEVFREQ_GOVERNOR` and thermal support
- diagnosis, pending-submission, adaptive-power, IRQ/CM7 trace and other platform hooks
- additional include paths for MTK GPU BM, gpufreq, trusted memory, and related subsystems

The r32p1 glue instead uses older names and source units such as `mtk_gpu_dvfs.c`, `mtk_gpu_devfreq_governor.c`, `mtk_mfg_counter.c`, and the older memory-tracking/debug interfaces.

This means a source transplant needs an explicit compatibility layer and a selected feature/configuration set. Blindly copying the r43p0 tree over r32p1 risks missing symbols, duplicate callbacks, broken PM sequencing, or unresolved MTK dependencies.

## 3. MTK platform selection is the largest unresolved device-specific issue

The r32p1 Makefile contains an out-of-tree `MTK_PLATFORM_VERSION=mt6789` configuration stanza. However, the inspected r32p1 platform directory listing did not contain a dedicated `platform/mt6789/` implementation; it did contain platform directories such as mt6781, mt6833, mt6853, mt6877 and mt6893.

The inspected r43p0 tree has a substantially newer generic `platform/mtk_platform_common/` implementation, but no dedicated `platform/mt6789/` directory was present in that tree listing either. Its visible OOT Makefile preset is for mt6985, not mt6789.

Do not assume the mt6781 configuration source is safe for MT6789H. The target's actual platform glue may be supplied from another device/kernel tree or build variables. We need the exact Advan X1 kernel source/build tree and its MTK GPU platform files before selecting the r43p0 platform implementation.

## 4. MTK hooks that must be preserved

The r32p1 platform common source calls into or wires callbacks for:
- `mtk_gpufreq.h` / gpufreq v1 or v2 paths
- GED DVFS callbacks and frequency commit callbacks
- optional SSPM/SWPM power accounting
- optional ION client creation under legacy IOMMU configuration
- optional memory tracking and debug callbacks
- device power active/idle state

The r43p0 common source still depends on MTK gpufreq and GED, but expands the debug, thermal/devfreq, logging, diagnosis and feature integration. These are not merely cosmetic: DVFS, power-on/off, runtime PM, and thermal behavior affect GPU safety and stability.

## 5. KBase JM UAPI version observations

The r32p1 JM ioctl header's change log runs through UAPI 11.31 in the inspected source.
The r43p0 JM ioctl header's change log extends through UAPI 11.38.

The PanVK Android reference's `g57-v9-jm.json` profile labels its KBase UAPI as 11.0, and its shared KBase userspace header is a separate compatibility implementation. The profile is a known working reference for a different G57 device, not proof that Advan's current r32p1 kernel ABI or a future r43p0 backport matches it.

Before choosing the exact PanVK patch/profile, compare the ioctl numbers, struct sizes/alignments, enum/flag values, mmap semantics, dma-buf import/sync behavior, and the specific ioctls actually used by the pinned Mesa revision. Do not just copy the newest UAPI header into the kernel.

## 6. Kernel 5.10.276 compatibility remains unproven

The MTK r43p0 source is from a vendor modules repository named for a 6.12 line. That does not prove the source cannot be adapted to 5.10, but it means newer kernel APIs and dependencies must be audited. No 5.10.276 build tree, .config, Module.symvers, generated headers, or exact device vendor kernel source has been supplied in this repository yet.

Required checks:
1. Build API scan against the exact 5.10.276 source and generated headers.
2. Compare all external symbol imports/exports and CRCs with the target Module.symvers.
3. Verify module dependencies and the three observed Mali modules (KBase, MGM, protected allocator).
4. Check memory-management, DMA-BUF, IOMMU, Ion/heaps, sync-file/fence and page-size assumptions.
5. Confirm device-tree resources, IRQs, clocks, regulators, power domains and reset sequencing.
6. Confirm KBase UAPI against the PanVK userspace backend.
7. Build-only first; no module replacement or flashing until all checks pass.

## 7. Current conclusion

- Correct PanVK architecture target: Mali-G57 / v9 / JM.
- Correct starting point for device integration: preserve the known-good MTK r32p1 device platform behavior as the reference baseline.
- Candidate KBase core: r43p0, but only after adapting its Linux 5.10 APIs and restoring/porting the exact MT6789H MTK platform integration.
- Not yet safe: a drop-in r43p0 module, an r32p1-to-r43p0 overlay, or a flashable ZIP.

## 8. Next inputs needed to turn this audit into a real patch

The project needs the exact kernel tree used for the Advan X1 5.10.276 build (or its GitHub URL), its matching `.config` and `Module.symvers`, plus the device's current Mali module metadata and module dependency list. Without those, any 5.10 compatibility patch would be guesswork.

## 9. Update 2026-12-16: inputs located

All four inputs named in section 8 have been located, and the earlier
"no `platform/mt6789`" observation is now explained rather than merely
repeated:

- Kernel build artifacts: `artifacts/kernel-abi-5.10.276-32/`
  (`Module.symvers`, `.config`, `kernel.release`).
- Device module metadata and dependency list: `docs/device-baseline-live.md`.
- r32p1 device baseline source: `mt6789-transsion/android_vendor_mediatek_kernel_modules-6.12`,
  branch `lineage-23.2`, subtree `gpu/gpu_mali/mali_valhall/mali-r32p1`.
- MTK GPU glue source: `mt6789-transsion/android_kernel_devices_modules-6.12`,
  `drivers/gpu/mediatek/` (`ged`, `gpufreq` v1/v2/v2_legacy, `gpueb`, `hal`,
  `mt-plat`) plus `drivers/misc/mediatek/`.

The r43p0 subtree in that vendor repository is byte-identical to the import on
`Gki-yozora:backport-mali-r43p0-drivers`, so the source is faithfully captured.

Caveat added by this finding: both vendor repositories are 6.12-era sources
while the target kernel is 5.10.276. The glue is therefore a readable baseline,
not a drop-in tree. See `docs/source-inventory.md` for the full inventory and
provenance record.
