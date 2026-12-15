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
| A1 | Working driver identified | Inspect the module actually loaded at boot, including boot image contents | Loaded module file hash recorded, and it is reproducible from a known path | identical hashes in `/vendor/lib/modules` and `/vendor_dlkm/lib/modules` | partial |
| A2 | Working driver vermagic known | `modinfo -F vermagic` on the live module | Exact vermagic string recorded, including flags and arch | `5.10.233-android12-9-00060-gbb5c47aa4fec SMP preempt mod_unload modversions aarch64` | pass |
| A3 | Kernel build identity known | `/proc/version`, toolchain string | Release, builder and compiler recorded and consistent | `5.10.276-Yozora-KernelSU-Next`, clang r416183b (§1) | pass |
| A4 | Release-prefix difference explained | Review of `same_magic` in `kernel/module.c` | A documented, source-backed reason; no hand-waving | under `CONFIG_MODVERSIONS`, the release prefix is ignored and only the flag string is compared | **pass, resolved** |
| A5 | Configuration baseline captured | Exact `.config` of the running kernel | File stored or hash recorded, with Mali and module-signing entries listed | — | open |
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
| B1 | Target symbol table obtained | `Module.symvers` / `vmlinux.symvers` from the exact kernel build | File present and its hash matches the running kernel build | — | open |
| B2 | Imports enumerated | `readelf -sW` on the candidate module | Every undefined symbol listed | 385 undefined, 82 MTK/GED/gpufreq/DMA-ish (baseline only) | partial |
| B3 | Imports resolvable | Intersect B2 with B1 | Zero unresolved imports | — | open |
| B4 | CRCs match | Compare each import's CRC against B1 | Zero CRC mismatches | — | open |
| B5 | Exports reviewed | List candidate exports | No export collides with the live `ged`/`gpufreq` stack | — | open |
| B6 | Module dependency order known | `modules.dep` on device | Candidate declares and honours the same order | 15 modules, see `device-baseline-live.md` §4 | partial |

## C. KBase UAPI compatibility

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| C1 | Device UAPI version recorded | Device JM ioctl header changelog max | Version recorded from the source that built the live module | audit says 11.31 for r32p1 | partial |
| C2 | Candidate UAPI version recorded | Same for the r43p0 import | Version recorded | 11.38 (`import-audit-r43p0-gki-branch.md` §1) | partial |
| C3 | PanVK backend expectation recorded | Pinned Mesa revision's KBase header/profile | Exact UAPI the userspace backend speaks | profile claims 11.0; unverified | open |
| C4 | ioctl numbers compared | Diff of `_IOC` definitions | No changed or removed ioctl used by C3 | — | open |
| C5 | Struct layout compared | `sizeof`/`offsetof` on both headers, same compiler and ABI flags | Sizes, alignment and padding identical for used structs | — | open |
| C6 | Enum and flag values compared | Numeric diff | No value drift for the used subset | — | open |
| C7 | mmap and dma-buf semantics compared | Source review of the paths C3 actually calls | Behaviour documented; differences justified | — | open |

Do not copy the newest UAPI header into the kernel to satisfy C4–C7. The UAPI
must match the userspace that will talk to it.

## D. Kernel API adaptation (5.10.276 target)

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| D1 | Build API surface scanned | Compile attempt, or static scan against the exact tree | Every API used exists in 5.10.276 | — | open |
| D2 | Post-5.10 APIs listed | Changelog and source scan | Each one has a shim with a written rationale | — | open |
| D3 | MM / DMA-BUF / IOMMU assumptions checked | Source review | No assumptions about page size, Ion, or IOMMU grouping that this device breaks | — | open |
| D4 | DT resources verified | Compare driver expectations with device DT | IRQs, clocks, regulators, power domains, resets all accounted for | — | open |
| D5 | Build wiring explicit | Repository diff | Import is reachable from a Kconfig-guarded Makefile chain, or an out-of-tree build is documented | currently **absent** | fail |

D5 is presently a hard failure: the r43p0 import is not referenced by any
Makefile and cannot be built at all.

## E. MTK platform integration

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| E1 | Platform glue source located | Identify the `drivers/misc/mediatek` subset matching this ROM | Source present with provenance recorded | — | open |
| E2 | Platform directory resolved | `platform/$(MTK_PLATFORM)` for `mt6789` | Directory exists and matches the device | **absent** | fail |
| E3 | DVFS path reviewed | `gpufreq` v1 vs v2, GED callbacks | One path chosen and documented | — | open |
| E4 | Power sequencing reviewed | Power on/off, runtime PM, idle states | Sequence matches the known-good driver | — | open |
| E5 | Thermal and devfreq reviewed | Thermal governor hooks, `devfreq` registration | No duplicate or missing registration | — | open |
| E6 | Feature toggles justified | `CONFIG_MALI_MTK_*` set | Each enabled option has a reason and an owner | — | open |

## F. Build-only validation

| # | Gate | Method | Pass criterion | Evidence | Status |
| --- | --- | --- | --- | --- | --- |
| F1 | Clean build | Build against exact 5.10.276 tree with exact `.config` | Builds with zero errors | — | open |
| F2 | Warnings triaged | Build log | No new warnings in ABI-relevant code | — | open |
| F3 | Module set matches expectations | Compare produced `.ko` names and dependencies | Same set, same dependency order as the live stack | — | open |
| F4 | No force flags | Review of build and load scripts | No `MODULE_FORCE_LOAD`, no CRC bypass anywhere | — | open |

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
| A. Baseline identity | A4 resolved; A5 (exact `.config`) still open |
| B. Symbols and CRCs | blocked on B1 (`Module.symvers`) |
| C. KBase UAPI | blocked on C3 |
| D. Kernel API | D5 fails |
| E. MTK platform | E2 fails |
| F. Build-only | not started |
| G. Runtime | not started |

The current honest verdict: the target is now unambiguous (5.10.276 with
vendor-compatible CRCs), but no gate beyond evidence collection has passed. The
two hard failures remain build wiring (D5) and the missing platform directory
(E2); both are fixable in the source tree without touching the device.
