# ABI and UAPI gate checklist

Purpose: a single place to record evidence for every ABI decision, so a module
is never loaded because "the version number looked close enough".

Rules for using this document:

- Every row needs an artifact, not an opinion. An artifact is a command output,
  a file hash, or a quoted line from a source file in a named repository and
  commit.
- A row with missing evidence blocks the next stage. Do not mark a gate as
  passed on partial data.
- Never satisfy a failing row with `MODULE_FORCE_LOAD`, `insmod --force` or a
  CRC bypass. A forced load is a failed gate, not a passed one.

## A. Baseline identity

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| A1 | Working driver identified | Live module metadata from `/sys/module/<name>/` compared with the file | Loaded module's `srcversion`/`scmversion` match the file on disk | live `srcversion` `8FB770E3…3CE12E` equals the file's; `scmversion` `gbb5c47aa4fec` matches vermagic; release string `r32p1-01eac0` | **pass** |
| A2 | Working driver vermagic known | `modinfo -F vermagic` on the live module | Exact vermagic string recorded, including flags and arch | `5.10.233-android12-9-00060-gbb5c47aa4fec SMP preempt mod_unload modversions aarch64` | pass |
| A3 | Kernel build identity known | `/proc/version`, toolchain string | Release, builder and compiler recorded and consistent | `5.10.276-Yozora-KernelSU-Next`, clang r416183b (§1) | pass |
| A4 | Release-prefix difference explained | Review of `same_magic` in `kernel/module.c` | A documented, source-backed reason; no hand-waving | under `CONFIG_MODVERSIONS`, the release prefix is ignored and only the flag string is compared | **pass, resolved** |
| A5 | Configuration baseline captured | Exact `.config` of the running kernel | File stored or hash recorded, with Mali and module-signing entries listed | `.config` SHA-256 `b744cf4c…76acc8f3`; `CONFIG_MODVERSIONS=y`, `CONFIG_MODULE_UNLOAD=y`, `CONFIG_MODULE_FORCE_LOAD=y`, `CONFIG_MODULE_SIG` not set, no `CONFIG_MALI*`, no `CONFIG_MTK_GPU*` | **pass** |
| A6 | Live module CRCs proven compatible | `Module.symvers` cross-check, or recorded inverse proof | Every CRC either verified, or the successful load of the unmodified module set accepted as evidence | modules load and are in use on the running kernel | partial |

A4 is resolved: the `5.10.233` vermagic of vendor modules is not a
contradiction and not a bypass. The practical consequence is that **CRC
compatibility is the only meaningful gate**; the version string is noise. An
earlier draft of this checklist treated A4 as a blocker, which was incorrect.

A6 matters because it is already satisfied in the negative direction: an
unchanged vendor stack loads cleanly, so the running kernel is
vendor-module-compatible. Any candidate module must preserve that.


## B. Symbol and CRC compatibility

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| B1 | Target symbol table obtained | `Module.symvers` / `vmlinux.symvers` from the exact kernel build | File present and its hash matches the running kernel build | `Module.symvers`, 14,696 symbols, SHA-256 `030fa31a…3358b0`, with `kernel.release` = `5.10.276-Yozora-KernelSU-Next` (identical to `/proc/version`) | **pass** |
| B2 | Imports enumerated | `readelf -sW` on the live module | Every undefined symbol listed | 385 undefined in `mali_kbase_mt6789.ko` | pass |
| B3 | Imports resolvable | Intersect B2 with B1, then confirm each remainder in `/proc/kallsyms` | Zero unresolvable imports, each with a named owner | 340 of the 385 undefined symbols resolve from this `Module.symvers` (`module_layout` makes 341 of the 386 `__versions` records); the 45 MTK ones all exist in `/proc/kallsyms` with owners: `mtk_gpufreq_wrapper` 15, `mtk_gpu_hal` 12, `ged` 9, `sspm_v3` 3, `tinysys_scmi` 2, `mrdump` 2, `mtk_gpu_qos` 1, `irq_dbg` 1 | **pass** |
| B4 | CRCs match | Read the candidate module's `__versions` and compare with B1 plus the glue fragment | Zero CRC mismatches | Imports *are* recorded in the module, in `__versions` (386 records, 0x6080 bytes). Extraction gives 341/341 match with B1 and 0 mismatches; the 45 glue CRCs are therefore the real exported CRCs. **A candidate module now exists:** CI run `49635295573` built `mali_kbase.ko` with 353 `__versions` records (352 imports + `module_layout`). 307 of its imports also appear in the stock module's records and **all 307 CRCs are identical**; the 3 glue imports it does make (`gpufreq_bringup`, `gpufreq_commit`, `gpufreq_get_shader_present`) match the stock CRCs exactly; `module_layout` is `7c24b32d` on both. The assertion was also tested in the negative direction: changing one CRC makes it fail | **pass** |
| B5 | Exports reviewed | List candidate exports | No export collides with the live `ged`/`gpufreq` stack | live module exports 132 symbols with CRCs; none appear in `Module.symvers` (expected for an external module) | partial |
| B6 | Module dependency order known | `modules.dep` on device | Candidate declares and honours the same order | 15 modules, see `device-baseline-live.md` §4 | partial |

B1 is now satisfied by an artifact held in `artifacts/kernel-abi-5.10.276-32/`.
B3 is why the 45-symbol list in `docs/mtk-interface-contract.md` exists: those
are the exact MTK surfaces a ported KBase must not lose.

B4 used to be described here as impossible without a build, on the assumption that
modules only store CRCs of symbols they export. That was wrong. `__versions`
holds one `modversion_info` record per **imported** symbol, so the expected CRCs
are readable from the stock module itself. See `docs/kbase-glue-bridge.md` §2 for
the extraction and the 341/341 validation. The build is still what proves the
candidate, but it no longer has to guess what to prove.

## C. KBase UAPI compatibility

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| C1 | Device UAPI version recorded | Live module `version` string from `/sys/module/<name>/version` | Version recorded from the driver that is actually running | `r32p1-01eac0 (UK version 11.38)` — the device driver is patched forward from the repository's 11.31 | **pass** |
| C2 | Candidate UAPI version recorded | Same for the r43p0 import | Version recorded | 11.38 (`import-audit-r43p0-gki-branch.md` §1) | partial |
| C3 | PanVK backend expectation recorded | Pinned Mesa revision's KBase header/profile | Exact UAPI the userspace backend speaks | upstream `panvk-kbase-v26.3.1` = Mesa 26.3.0-devel `795ca7ff3e`, profile `g57-v9-jm` (panArch 9, JM, `mali_kbase`), tested on G57 MC2 (Lenovo TB336FU) 41/41; profile declares UAPI floor 11.0 while the device is 11.38 | partial |
| C4 | ioctl numbers compared | Diff of `_IOC` definitions | No changed or removed ioctl used by C3 | — | open |
| C5 | Struct layout compared | `sizeof`/`offsetof` on both headers, same compiler and ABI flags | Sizes, alignment and padding identical for used structs | — | open |
| C6 | Enum and flag values compared | Numeric diff | No value drift for the used subset | — | open |
| C7 | mmap and dma-buf semantics compared | Source review of the paths C3 actually calls | Behaviour documented; differences justified | — | open |

Do not copy the newest UAPI header into the kernel to satisfy C4–C7. The UAPI
must match the userspace that will talk to it.

## D. Kernel API adaptation (5.10.276 target)

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| D1 | Build API surface scanned | Compile attempt, or static scan against the exact tree | Every API used exists in 5.10.276 | Compile attempted against the exact tree and `.config`: 106 objects, **zero errors** after the two fixes recorded in `docs/build-iterations.md` | **pass** |
| D2 | Post-5.10 APIs listed | Changelog and source scan | Each one has a shim with a written rationale | Exactly one source-level incompatibility was found and fixed: `in_range()` in `mali_kbase_dummy_job_wa.c` collides with the 3-argument `in_range()` macro that 5.10.276 backported, so the local helper was renamed. No API shim was needed for `kmap_local_page`, `mm_get_unmapped_area` or anything else in the paths this build compiles | **pass (for this configuration)** |
| D3 | MM / DMA-BUF / IOMMU assumptions checked | Source review | No assumptions about page size, Ion, or IOMMU grouping that this device breaks | — | open |
| D4 | DT resources verified | Compare driver expectations with device DT | IRQs, clocks, regulators, power domains, resets all accounted for | The GPU node `/proc/device-tree/soc/mali@13000000` carries `interrupts`, `interrupt-names`, `operating-points-v2`, `ged-supply` — **no `clocks`, no regulators**. The ARM `devicetree` platform this build falls back to gets the GPU clock and regulators from DT, so it cannot power the GPU on this device. This is why the current module is not installable | **fail** |
| D5 | Build wiring explicit | Repository diff | Import is reachable from a Kconfig-guarded Makefile chain, or an out-of-tree build is documented | Out-of-tree build is documented and automated: `.github/workflows/build-mali-r43p0.yml` plus `scripts/patch-r43p0-source.sh`, with the exact `.config`, the device `Module.symvers`, the glue fragment, and a hard failure when no `.ko` is produced | **pass** |

D5 is presently a hard failure: the r43p0 import is not referenced by any
Makefile and cannot be built at all.

## E. MTK platform integration

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| E1 | Platform glue source located | Identify the `drivers/misc/mediatek` subset matching this ROM | Source present with provenance recorded | located: `mt6789-transsion/android_kernel_devices_modules-6.12` @ `8307c88d`, `drivers/gpu/mediatek/{ged,gpufreq,gpueb,hal,mt-plat}` + `drivers/misc/mediatek`; 6.12-era, needs 5.10 adaptation | **partial** |
| E2 | Platform directory resolved | `platform/$(MTK_PLATFORM)` for `mt6789` | Directory exists and matches the device | r43p0 carries no per-SoC platform directory at all (r32p1 has mt6768/mt6781/… but not mt6789) | fail |
| E3 | DVFS path reviewed | `gpufreq` v1 vs v2, GED callbacks | One path chosen and documented | — | open |
| E4 | Power sequencing reviewed | Power on/off, runtime PM, idle states | Sequence matches the known-good driver | — | open |
| E5 | Thermal and devfreq reviewed | Thermal governor hooks, `devfreq` registration | No duplicate or missing registration | — | open |
| E6 | Feature toggles justified | `CONFIG_MALI_MTK_*` set | Each enabled option has a reason and an owner | — | open |

## F. Build-only validation

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| F1 | Clean build | Build against exact 5.10.276 tree with exact `.config` | Builds with zero errors | Run `49635295573`: 106 objects, 0 errors, `mali_kbase.ko` produced | **pass** |
| F2 | Warnings triaged | Build log | No new warnings in ABI-relevant code | 262 warnings, all in three known classes: `MIN`/`MAX` macro redefinition in DDK headers, dead functions behind disabled `CONFIG_MALI_MTK_*` blocks, and unused variables in the same blocks. None is in ABI-relevant code; three `-Wno-error=` flags are used and documented in `docs/build-iterations.md` | pass (triaged) |
| F3 | Module set matches expectations | Compare produced `.ko` names and dependencies | Same set, same dependency order as the live stack | Produced module is `mali_kbase` (name `mali_kbase`, `depends: mtk_gpufreq_wrapper`). The live one is `mali_kbase_mt6789` with eight glue dependencies. The difference is real and explained: LD1.0 naming plus every MTK block disabled | **fail** |
| F4 | No force flags | Review of build and load scripts | No `MODULE_FORCE_LOAD`, no CRC bypass anywhere | `CONFIG_MODULE_FORCE_LOAD=y` is present in the captured `.config` (the device has it), and the string appears in this repository only in documentation that forbids using it, in `scripts/inspect-mali-modules.sh` where it is merely reported, and in `.config` itself. No build or load step passes `insmod -f`, and no step patches CRCs | **pass** |

## G. Runtime gates (only after A–F pass)

| # | Gate | Method | Pass criterion |
| --- | --- | --- | --- |
| G1 | Recovery path ready | Known-good boot and vendor_dlkm images held outside the device flow | Restorable without network |
| G2 | Controlled boot | Test boot with recovery available | Boots; Mali initialises; no CRC or vermagic error |
| G3 | Suspend/resume, thermal, stress | Scripted GPU load with logging | No hangs, no thermal excursion, no fence timeouts |
| G4 | PanVK enumeration | Vulkan loader test | ICD loads and physical device enumerates |
| G5 | WSI and swapchain | Surface, swapchain acquire/present, resize, lifecycle | Works without crash or corruption |

## Status summary

| Section | State |
| --- | --- |
| A. Baseline identity | A1–A5 pass, A6 partial |
| B. Symbols and CRCs | B1–B4 pass; B5 partial; B6 partial |
| C. KBase UAPI | C1, C2 pass; C3 partial; C4–C7 open |
| D. Kernel API | D1, D2, D5 pass; D3 open; **D4 fails** |
| E. MTK platform | **E2 fails**; E1 partial; E3–E6 open |
| F. Build-only | F1, F2, F4 pass; **F3 fails** |
| G. Runtime | not started |

The build path is now closed: a module exists that compiles against the exact
5.10.276 tree and whose import ABI agrees with the stock module for every symbol
they share (307 of 307 CRCs identical, plus an identical `module_layout` CRC).
That is gate B, and it is measured, not asserted.

What the same build proves is that the remaining failures are not compiler or
API problems:

- **D4 and E2 are one problem.** The device has no `platform/mt6789`, so the
  build falls back to the ARM `devicetree` platform. That platform powers the GPU
  from DT clocks and regulators, and this device's GPU node has neither — GPU
  power comes from the gpufreq glue. The stock module's imports say the same
  thing from the other side: it imports `clk_get_rate` never, and
  `gpufreq_power_control`, `ged_dvfs_*`, `devfreq_*` often, while the current
  build imports `clk_get_rate`, `regulator_enable`, `pm_runtime_*` and none of
  the power glue.
- **F3 is the same problem again.** Without `platform/mt6789`, the DDK's Makefile
  takes the LD1.0 branch and names the module `mali_kbase`; with it, LD2.0 names
  it `mali_kbase_mt6789`, as the device expects.

So the next milestone is not another build fix. It is writing
`platform/mt6789` for r43p0 against the 45-symbol contract, which closes D4, E2
and F3 together.

