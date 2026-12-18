# Import audit: r43p0 source in Gki-yozora `backport-mali-r43p0-drivers`

Audit date: 2026-12-16

Scope: repository state only. This document records what is present in the
imported source tree and whether it can build. No compile was run, nothing was
flashed, and no device was touched.

## 1. What now exists

| Item | Value |
| --- | --- |
| Repository | `zentrust1/Gki-yozora` |
| Branch | `backport-mali-r43p0-drivers` |
| Import commit | `e1113e8b` — "Backport Mali r43p0 drivers" (2026-12-15 06:57 UTC) |
| Parent commit | `34fab5f8` — regmap 5.10.276 ABI fix, same as `sublevel-276` HEAD |
| Diff size | 181,808 insertions, 0 deletions, single commit |
| Imported root | `gpu/gpu_mali/mali_valhall/mali-r43p0/` |
| Entries imported | 545 (files and directories) |
| Driver release name | `r43p0-00dev1` (`midgard/Kbuild.bak`) |
| KBase JM UAPI changelog max | 11.38 |

The branch is therefore "`sublevel-276` + one source dump". It adds no kernel
API adaptation, no Kconfig change, and no build wiring.

### Components present

- `drivers/gpu/arm/midgard/` — KBase core (JM and CSF backends, MMU, TL, hwcnt,
  ipa, arbiter, debug, tests, thirdparty, `include/uapi`)
- `drivers/base/arm/memory_group_manager/` — MGM
- `drivers/base/arm/protected_memory_allocator/` — protected allocator
- `drivers/base/arm/dma_buf_test_exporter/` — test exporter
- `drivers/hwtracing/coresight/mali/` — CM7/coresight trace sources
- `drivers/gpu/arm/midgard/platform/` — `devicetree`, `meson`, `vexpress`,
  `vexpress_1xv7_a57`, `vexpress_6xvirtex7_10mhz`, `mtk_platform_common`

## 2. The import is not wired into the build

Evidence, all from the branch itself:

- Repository root `Makefile`: no reference to `gpu_mali`.
- `drivers/Makefile`: only `obj-y += gpu/`.
- `drivers/gpu/Makefile`: `host1x/`, `drm/`, `vga/`, `ipu-v3/`, `trace/` only.
- No `Makefile` or `Kbuild` exists at `gpu/gpu_mali/`, at
  `gpu/gpu_mali/mali_valhall/`, or at the `mali-r43p0/` root.
- The imported path sits outside `drivers/`, so no existing Kbuild chain can
  reach it.

Consequence: this branch does not compile the r43p0 source at all. The import is
storage, not integration.

`gh run list --branch backport-mali-r43p0-drivers` returns no runs, so CI has
never attempted a build of this branch either. Absence of a failing build is not
evidence of a working build.

## 3. MTK platform requirements cannot be satisfied by this tree

`platform/mtk_platform_common/Kbuild` includes `Kbuild-mtk-custom-env`, which
hard-codes:

- `MTK_TOP = $(srctree)/drivers/misc/mediatek/`
- `ccflags-y += -I$(KO_CODE_PATH)/platform/$(MTK_PLATFORM)`
- `CONFIG_MALI_MIDGARD := $(CONFIG_MTK_GPU_SUPPORT)`

`mtk_platform_common.c` then includes, unconditionally:

- `<mtk_gpufreq.h>`
- `<ged_dvfs.h>`, `<ged_base.h>`, `<ged_type.h>`

and conditionally `<mt-plat/aee.h>` (AEE), `<bus_tracer_v1.h>` (CM7 trace),
plus MTK GPU BM and trusted-memory headers.

The branch does not contain any of these:

- `drivers/misc/mediatek/` — **absent** (`grep` over the full recursive tree
  returns zero paths). No `mtk_gpufreq`, no `ged`, no AEE.
- `platform/mt6789/` — **absent**. Only the generic `mtk_platform_common`
  exists, and it expects a per-platform directory selected by `MTK_PLATFORM`.

This confirms and sharpens section 3 of
`source-audit-r32p1-r43p0-panvk.md`: the missing `platform/mt6789` is now a
blocking, verified fact rather than a suspicion.

Cross-check on the live device: `mali_kbase_mt6789.ko` declares dependencies on
`ged`, `mtk_gpufreq_wrapper`, `mtk_gpu_qos`, `mtk_gpu_hal`, `sspm_v3`,
`mtk_pbm`, `gpueb`, `mtk-ssc`, `mtk_tinysys_ipi`, `mtk_rpmsg_mbox`, `mtk-mbox`,
`mtk_mdpm`, `mtk_dynamic_loading_throttling`, `mtk_low_battery_throttling` and
`irq-dbg`, and has 82 undefined symbols in the MTK/GED/gpufreq/DMA family. None
of those sources or headers exist in this branch. See `device-baseline-live.md`
§4 for the full measurement.

## 4. Hygiene findings

Vendor build files were committed in a scrubbed state, which is evidence the
tree was never built as committed:

- `drivers/gpu/arm/midgard/Kbuild.bak` and `Makefile_bak`
- `drivers/base/arm/memory_group_manager/Kbuild.bak`
- `drivers/base/arm/protected_memory_allocator/Kbuild.bak`

License/provenance is not recorded next to the import: the branch has no
`NOTICE`, no upstream tag, and no note stating which vendor modules repository,
branch, or downstream device tree the source came from. That must be captured
before any patch is published, both for license compliance and so the diff can
be reproduced.

## 5. Effect on project milestones

| Milestone | Status |
| --- | --- |
| 1. Inventory r32p1 baseline and r43p0 source | r43p0 source **present**; r32p1 baseline still **absent** from any inspected repository |
| 2. Compare UAPI, kernel interfaces, MTK hooks | **blocked** — needs the MT6789 glue and the 5.10.276 build artifacts |
| 3. Write the 5.10.276 porting plan | **blocked** — would be guesswork without the platform side |
| 4. Build-only validation | **blocked** — nothing is wired; headers missing |
| 5–7 | unchanged, still gated on 1–4 |

## 6. Minimum next steps, in order

1. **Attach the device platform side.** The MT6789 device kernel tree, or at
   minimum its `drivers/misc/mediatek` GPU subset (`gpufreq`, GED) plus the
   platform glue directory that the vendor tree names `mt6789`. Without this,
   the r43p0 platform-common code cannot even preprocess.
2. **Record provenance.** Vendor modules repository URL, branch, commit, and
   license text alongside the import.
3. **Choose the configuration set.** Start from the device's actual Mali
   `CONFIG_*` values, not the driver defaults. The MTK feature toggles
   (`CONFIG_MALI_MTK_LOG_BUFFER`, `_SYSFS`, `_PROC_FS`, `_DEBUG_FS`,
   `_MEMTRACK`, `_DEVFREQ_GOVERNOR`, `_DEVFREQ_THERMAL`, `_PENDING_SUBMISSION_MODE`,
   `_ADAPTIVE_POWER_POLICY`, `_IRQ_TRACE`, `_CM7_TRACE`, `_DIAGNOSIS_MODE`,
   `_KE_DUMP_FWLOG`, `_PROTECTED_PATCH`) each add code that must be justified.
4. **Wire the build, then say which way.** Either an in-tree
   `obj-$(CONFIG_MTK_GPU_SUPPORT) += gpu_mali/` chain with a Kconfig entry, or an
   out-of-tree build invoked through `Kbuild-mtk-custom-env`. Document the
   decision; do not leave the tree in the current state.
5. **Clean the `.bak` files** so the build inputs are unambiguous.
6. **Build-only** against 5.10.276 with the matching `.config` and
   `Module.symvers`, then compare vermagic, imports, exports and CRCs.
7. Only after 1–6 pass: any discussion of loading a module.

## 7. Status statement

The r43p0 source is obtained, stored, and reviewable. It is not integrated, not
adapted, not built, and not tested. Nothing in this branch changes the safety
conclusion of the earlier audits: a drop-in r43p0 module remains unsafe and
unsupported by evidence.
