# Source inventory and provenance

Date: 2026-12-16

This document records where each source input comes from, what it provides, and
what it does not. Provenance is part of the evidence: a patch is only
reproducible if its inputs are pinned.

## 1. Vendor modules: Mali KBase

| Field | Value |
| --- | --- |
| Repository | `mt6789-transsion/android_vendor_mediatek_kernel_modules-6.12` |
| Branch | `lineage-23.2` (only branch, default) |
| HEAD at inspection | `d2b52a6c`, 2026-12-06 |
| Top-level content | `gpu/`, `connectivity/` — nothing else |
| Valhall releases present | `mali-r32p1`, `mali-r37p0`, `mali-r38p0`, `mali-r38p1`, `mali-r43p0` |

This repository is the source of the r43p0 tree, and it also contains the
device's r32p1 baseline that earlier audits listed as missing.

### r43p0 is imported faithfully

The `mali-r43p0` subtree in this repository and the copy imported on
`Gki-yozora:backport-mali-r43p0-drivers` are identical:

- same 545 entries in the recursive tree listing
- `.../midgard/platform/mtk_platform_common/mtk_platform_common.c` has the same
  blob id (`abb1af9c`) in both

So the import introduced no local edits and no silent modifications. Any
divergence later will be visible in a diff against this vendor commit.

### Platform directories differ between releases

| Release | Platform directories |
| --- | --- |
| r32p1 | `devicetree`, `mt6768`, `mt6781`, `mt6833`, `mt6853`, `mt6877`, `mt6893`, `mtk_mfg_counter`, `mtk_platform_common`, `vexpress*` |
| r43p0 | `devicetree`, `meson`, `mtk_platform_common`, `vexpress*` |

r43p0 has **no** device platform directory at all, not even `mt6781`. r32p1 at
least carries per-SoC variants. This confirms the earlier finding that
`platform/mt6789` does not exist and that `Kbuild-mtk-custom-env`'s
`-I$(KO_CODE_PATH)/platform/$(MTK_PLATFORM)` has nothing to point at for this
device.

## 2. Vendor modules: MTK GPU platform glue

| Field | Value |
| --- | --- |
| Repository | `mt6789-transsion/android_kernel_devices_modules-6.12` |
| HEAD at inspection | `8307c88d`, 2026-12-10 |
| Size | 12,942 entries in the recursive tree |
| `drivers/misc/mediatek` | present, ~6,921 files |
| GPU glue | `drivers/gpu/mediatek/`: `ged`, `gpufreq` (`v1`, `v2`, `v2_legacy`), `gpufreq_v1`, `gpueb`, `gpu_bm`, `gpu_iommu`, `gpu_pdma`, `hal`, `mt-plat` |

This is the source for the 45-symbol contract in
`docs/mtk-interface-contract.md`. `gpufreq/v2` even ships
`gpufreq_mt6789.c` and `gpufreq_history_mt6789.c`, so the SoC is supported by
this glue generation.

The selected DVFS generation is a build-time choice:

```
ifeq ($(CONFIG_MTK_GPUFREQ_V2),y)
  ifeq ($(CONFIG_MTK_GPU_LEGACY),y)
    obj-y += v2_legacy/
  else
    obj-y += v2/
  endif
else
  obj-y += v1/
endif
```

The live device loads `mtk_gpufreq_mt6789`, `mtk_gpufreq_wrapper` and `gpueb`.
Naming in this tree points to the plain `v2` variant:

- `gpufreq/v1` builds a single `mtk_gpufreq.o`, which does not match the live
  module names.
- `gpufreq/v2` builds `mtk_gpufreq_wrapper.o` plus per-SoC objects, matching
  `mtk_gpufreq_wrapper` + `mtk_gpufreq_mt6789`.
- `gpufreq/v2_legacy` builds `mtk_gpufreq_wrapper_legacy.o`, and the live device
  loads `mtk_gpufreq_wrapper` without the `legacy` suffix.

So the device is almost certainly on `gpufreq` v2. This is an inference from
module naming, not a build-log confirmation; record the real
`CONFIG_MTK_GPUFREQ_V2` / `CONFIG_MTK_GPU_LEGACY` values from the device build
to close it. The distinction still matters, because the 45-symbol contract
resolves against whichever variant is real.

## 3. The significant caveat: these are 6.12-era sources

Both repositories are named `-6.12`, and the device kernel tree under
`android_kernel_devices_modules-6.12` is a 6.12-generation vendor tree. The
project target is `5.10.276`.

Consequences:

- The glue is a **source baseline, not a drop-in**. `gpufreq` v2, GED, `gpueb`
  and friends assume 6.12 kernel APIs, 6.12 DT bindings and, in places,
  6.12-era MTK internal headers.
- A backport of `KBase` alone still leaves the glue port to do. The good news is
  that the glue is now readable, so the port is a source task rather than a
  reverse-engineering task.
- `MTK_TOP = $(srctree)/drivers/misc/mediatek/` resolves inside this tree but
  not inside `Gki-yozora`, which has no `drivers/misc/mediatek`. The build
  layout has to be decided deliberately: vendor-module style build against a
  vendor tree, or an in-tree port with a reduced glue layer.

## 4. Licensing and provenance hygiene

- Neither repository carries a top-level `LICENSE` or `COPYING` file, and the
  vendor repos carry no release notes describing their own provenance.
- Individual source files do carry SPDX headers, which is what the license
  inventory must be built from, per file.
- Before any patch is published, record: repository, branch, commit, subtree
  path, and the license of every file included. Do not assume a blanket license.

## 5. What this unblocks

| Previously missing | Now |
| --- | --- |
| r32p1 device baseline source | available (`mali-r32p1`, 502 entries) |
| MTK GPU glue source for the 45 symbols | available (`drivers/gpu/mediatek`, `drivers/misc/mediatek`) |
| Provenance of the r43p0 import | confirmed byte-identical to vendor commit |

## 6. What it does not unblock

- `platform/mt6789` still does not exist in r43p0. Either the glue supplies it,
  or `MTK_PLATFORM` was never `mt6789` in the real device build. This must be
  answered from the device's own build configuration, not guessed.
- The 5.10 API gap is now concrete and large: every glue file is written for a
  newer tree, so `D1`/`D2` in the ABI checklist apply to the glue as much as to
  KBase.
- `B4` (CRC equality for imports) still requires an actual build against
  `artifacts/kernel-abi-5.10.276-32/Module.symvers`.
