# Live device baseline (read-only observation)

Observation date: 2026-12-16

Method: read-only inspection of a running Advan X1 / MT6789H device: `uname`,
`getprop`, `lsmod`, `modinfo`, `sha256sum`, `readelf`, `ls -lZ`, `dmesg`. No
module was loaded, unloaded or modified; nothing was written to `/vendor`,
`/vendor_dlkm` or `/system`; no image was flashed. The helper that produced this
data is `scripts/inspect-mali-modules.sh`.

This document records what the platform measurably is. It does not claim any
patch works.

## 1. Running kernel

| Field | Value |
| --- | --- |
| Release string | `5.10.276-Yozora-KernelSU-Next` |
| Build id | `#1 SMP PREEMPT Mon Dec 14 04:05:55 UTC 2026` |
| Builder | `runner@runnervm6a5jo` |
| Compiler | Android clang 12.0.5, based on r416183b, LLD 12.0.5 |

The compiler string matches the toolchain selection recorded in `Gki-yozora`
commit `e84c7261` ("Pakai clang AOSP r416183b ... agar CFI/SCS bisa aktif").
So the running kernel is plausibly the project's own 5.10.276 build, not the
vendor stock kernel.

## 2. Mali module files

The three Mali modules are byte-identical between `/vendor/lib/modules` and
`/vendor_dlkm/lib/modules` (same size, same SHA-256), so there is no second
stale copy hiding in the other directory.

| Module | Size (bytes) | SHA-256 | srcversion |
| --- | --- | --- | --- |
| `mali_kbase_mt6789.ko` | 1,687,024 | `29aea6e6753efb6fa24ea7a2ecaa964c717bfc672a7ba19c273acca98717aac0` | `8FB770E3667126EC13CE12E` |
| `mali_mgm_mt6789.ko` | 29,376 | `e0081825230e344d` (first 16 hex only) | not collected |
| `mali_prot_alloc_mt6789.ko` | 24,416 | `b1075d3f370bc4e3857864a2228ca37f9de6c1b68d390d815539bc09c08773eb` | `5822E81010FCF44D693B6FC` |

All three carry the same vermagic:

```
5.10.233-android12-9-00060-gbb5c47aa4fec SMP preempt mod_unload modversions aarch64
```

## 3. Open question: vermagic does not match the running kernel

The device reports kernel release `5.10.276-Yozora-KernelSU-Next`, but every
Mali module on disk declares vermagic `5.10.233-android12-9-...`. With
`CONFIG_MODVERSIONS=y` and normal vermagic enforcement, a 5.10.233 module
should not load into a 5.10.276 kernel, yet `lsmod` lists `mali_kbase_mt6789`
as loaded and in use.

Candidate explanations, none yet proven:

1. The loaded instance comes from neither module directory (for example a
   ramdisk copy inside the boot/vendor_boot image).
2. The kernel build carries a modified vermagic or a relaxed check.
3. The reported release string is altered at runtime while the compiled-in
   release used for vermagic is the 5.10.233 vendor value.
4. The module set predates the current kernel and the boot path force-loads it.

Resolving this is a prerequisite for any ABI claim, because it determines which
kernel release the working driver was actually built against. It cannot be
settled from filesystem metadata alone; it needs the boot image contents and a
boot log.

## 4. Measured dependency surface

`mali_kbase_mt6789.ko` declares:

```
depends: irq-dbg,ged,mtk_gpufreq_wrapper,sspm_v3,mtk_gpu_qos,mtk_gpu_hal,mrdump,tinysys-scmi
```

Symbol counts from `readelf -sW`:

- 385 undefined symbols in total
- 82 of them match `mtk|ged|gpufreq|mali|iommu|dma_|ion|trusted|devfreq`

`modules.dep` expands the load-time requirement to 15 companion modules:

```
ged, mtk_gpu_qos, mtk_gpufreq_wrapper, mtk_pbm, mtk_mdpm,
mtk_dynamic_loading_throttling, mtk_low_battery_throttling, gpueb,
mtk-ssc, mtk_tinysys_ipi, mtk_rpmsg_mbox, mtk-mbox, mtk_gpu_hal,
mtk_qos, sspm_v3
```

This is the concrete list of MTK platform surfaces that any r43p0 port must
either keep compatible or deliberately replace. It also confirms why the
imported r43p0 tree cannot compile on a bare GKI tree: `ged`, `mtk_gpufreq`,
`mtk_gpu_hal`, `sspm_v3` and friends are not part of `Gki-yozora`.

Other live facts:

- `/dev/mali0`: `crw-rw-rw-`, owner `system`, group `graphics`,
  SELinux label `u:object_r:gpu_device:s0`, major/minor `10:103`.
- `mtk_gpufreq_mt6789`, `ged`, `mtk_gpu_qos`, `mtk_gpu_hal`, `mtk_gpufreq_wrapper`,
  `gpueb`, `sspm_v3`, `tinysys_scmi` are all resident, so the platform stack is
  live and shared with other subsystems (thermal, camera, display).

## 5. Consequence for the porting plan

- The port must target the **actual vermagic of the working driver**, which is
  currently `5.10.233-android12-9-00060-gbb5c47aa4fec`, not the marketing
  release string `5.10.276`. That distinction has to be resolved before the
  first build, or the CRC comparison will be performed against the wrong
  baseline.
- The 15-module dependency set is not optional decoration. A candidate KBase
  must keep its imports resolvable against exactly those modules, in that
  dependency order, with matching symbol CRCs.
- `mtk_platform_common` in the r43p0 tree expects `drivers/misc/mediatek`
  headers for `ged` and `gpufreq`; the live device confirms both are real,
  loadable modules, not stubs.

## 6. What still has to be collected before a test build

1. Boot image and `vendor_boot` contents, to locate the module that is actually
   loaded and its real build metadata.
2. A boot-time kernel log showing the Mali module load and any vermagic or CRC
   message.
3. The device's `Module.symvers` from the kernel build that produced
   `5.10.276-Yozora-KernelSU-Next`, so CRCs can be compared instead of guessed.
4. The vendor `mt6789` GPU platform glue source (`drivers/misc/mediatek` subset:
   `gpufreq`, GED) matching this exact ROM.

Until 1–4 exist, the honest status is unchanged: nothing here is a flashable or
loadable driver.
