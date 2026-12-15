# Target kernel audit: Gki-yozora sublevel-276

Audit date: 2026-12-15

Target repository: https://github.com/zentrust1/Gki-yozora
Target branch: `sublevel-276`
Audited branch HEAD: `34fab5f8897895d1df41a305dbcd425de6997daf`

## 1. Kernel baseline confirmed

The branch Makefile identifies:
- VERSION = 5
- PATCHLEVEL = 10
- SUBLEVEL = 276

This is the correct Linux 5.10.276 base named for this project. The branch is an Android Common Kernel / GKI-style tree, not a complete MTK device kernel source tree.

## 2. Important source-layout finding

The branch root has the standard common-kernel layout and Android GKI build configuration. However, the following paths are absent from this branch:
- `drivers/gpu/arm/`
- `drivers/misc/mediatek/`

The `drivers/gpu` directory contains the DRM/common GPU framework directories but no ARM Mali KBase driver. Therefore, this branch supplies the target kernel API/header baseline, but not the MTK Mali KBase source or the MT6789H platform glue.

Implication: the r43p0 source must be integrated as an external/vendor module source against this kernel tree, while MTK platform integration must come from the matching MT6789 device/vendor module source. We must not invent missing MTK hooks from this GKI repository.

## 3. Critical regmap ABI change in the branch

The current branch HEAD commit `34fab5f8897895d1df41a305dbcd425de6997daf` is titled:

`Kembalikan perubahan regmap 5.10.276 (use_raw_spinlock) agar ABI modul vendor cocok`

Its diff removes the `use_raw_spinlock` member from `struct regmap_config` and removes the corresponding raw-spinlock implementation in regmap. The commit message states that the added field changed regmap symbol CRCs relative to MT6789 vendor modules and that force-loading modules with a mismatched struct layout caused `mtk_gpufreq` to crash.

This is a device ABI compatibility modification and must be preserved as part of the selected target baseline unless a later, verified change supersedes it. Do not revert it casually or use MODULE_FORCE_LOAD to bypass an ABI mismatch.

The Android MTK KMI symbol list includes regmap symbols and GPU memory trace symbols, but that list alone does not establish that a candidate KBase module is ABI-compatible.

## 4. GKI build configuration observations

The branch includes:
- `build.config.gki.aarch64`
- `android/abi_gki_aarch64_mtk`
- Android GKI KMI enforcement settings in the build configuration

No device-specific generated `.config`, `Module.symvers`, `vmlinux.symvers`, or `System.map` was identified as a checked-in build artifact in the inspected branch root. These must come from the exact successful build output used for the Advan X1 5.10.276 kernel.

## 5. Porting plan updated for this target

1. Treat this branch HEAD as the 5.10.276 common-kernel base.
2. Preserve its MTK regmap ABI adjustment.
3. Obtain the exact Advan X1 build output: final .config, Module.symvers / vmlinux.symvers, System.map, kernel release string, and compiler/toolchain details.
4. Use the MTK vendor modules source as the KBase/platform source input; identify the exact MT6789H platform glue and its dependency headers.
5. Adapt r43p0 against this precise kernel API and generated build artifacts.
6. Validate all symbol CRCs, module imports/exports, dependency order, UAPI/ioctl layouts, DMA-BUF and memory-management paths.
7. Build-only first. No module replacement or flashing until static ABI checks pass and a recovery image is ready.

## 6. Current status

Confirmed: exact target kernel source branch and 5.10.276 sublevel.
Confirmed: this is a common GKI tree and does not contain Mali KBase or MTK platform driver directories.
Confirmed: the branch has a specific regmap ABI compatibility commit important to MT6789 vendor modules.
Not yet available: exact successful device build artifacts and the matching MT6789H KBase platform glue.

Update 2026-12-16: the r43p0 source has been added to the separate branch
`backport-mali-r43p0-drivers` on top of this same sublevel-276 HEAD. The GKI
tree itself is unchanged and still contains no Mali or MTK platform directory;
the import is neither wired into the build nor backed by platform glue. See
`docs/import-audit-r43p0-gki-branch.md`.

This audit does not claim that r43p0 compiles or works on the device.
