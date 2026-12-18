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

### The loaded module is the file above

`/sys/module/mali_kbase_mt6789/` exposes the live module's own metadata, which
settles whether the running driver is the file on disk:

| Sysfs field | Value |
| --- | --- |
| `version` | `r32p1-01eac0 (UK version 11.38)` |
| `srcversion` | `8FB770E3667126EC13CE12E` |
| `scmversion` | `gbb5c47aa4fec` |
| `coresize` | `1,069,056` bytes |
| `initsize` | `0` |

The live `srcversion` is identical to the file's `srcversion`, and
`scmversion` matches the vermagic suffix. So the module that is actually running
is the file recorded above — not a ramdisk copy and not a different build.

Two facts follow, both of which correct earlier assumptions:

1. The installed release is **r32p1-01eac0**, not r38p1 and not r43p0.
2. Its kernel/userspace interface version is **UK 11.38**, not 11.31. The vendor
   r32p1 tree in the modules repository tops out at 11.31, so the driver on this
   device is not a vanilla vendor r32p1: it has been patched forward to 11.38.
   Any UAPI comparison must use the device's own 11.38 surface, not the
   repository's 11.31.

All three modules carry the same vermagic:

```
5.10.233-android12-9-00060-gbb5c47aa4fec SMP preempt mod_unload modversions aarch64
```

### The stack is mixed: kernel driver r32p1, userspace driver r38p1

The device reports two different Mali releases because two different layers are
being described, and both observations are correct:

| Layer | Release | Evidence |
| --- | --- | --- |
| Kernel KBase (`/dev/mali0`) | `r32p1-01eac0`, UK 11.38 | `/sys/module/mali_kbase_mt6789/version` |
| Userspace GLES/Vulkan, 64-bit | `r38p1` | `v1.r38p1` strings in `/vendor/lib64/egl/mt6789/libGLES_mali.so` (42 MB) |
| Userspace GLES, 32-bit | `r32p1` | `r32p1` strings in `/vendor/lib/egl/mt6789/libGLES_mali.so` |
| Stock Vulkan API level | 1.3.219 | DevCheck Hardware tab; it also reports `OpenGL ES 3.2 v1.r38p1` |

This explains the otherwise surprising UK version: the r38p1 userspace needs
KBase userspace interface 11.38, while the vendor r32p1 source in the modules
repository only reaches 11.31. The kernel driver on this device has therefore
been patched forward to 11.38 so the newer userspace works. A device report of
"r38p1" is a userspace version, not a kernel driver version.

Consequences for the port:

- The compatibility surface that matters is **UAPI 11.38**, because that is what
  the r38p1 userspace actually calls.
- Replacing KBase affects both the 64-bit (r38p1) and 32-bit (r32p1) userspace
  stacks, since both talk to `/dev/mali0`.
- r43p0's JM header tops out at UAPI 11.38 as well, so the candidate kernel
  driver and the installed userspace agree on the interface version. That is a
  good sign, not proof; the per-ioctl and per-struct comparison still has to be
  done.

### How Vulkan is delivered on this device (measured)

This matters because it decides what "system-wide PanVK" can even mean here.

| Component | Path | Size | Evidence |
| --- | --- | --- | --- |
| Vulkan loader | `/system/lib64/libvulkan.so` | 274,912 | no `icd.d` or `VK_ICD_FILENAMES` strings; contains a literal `mali` fallback |
| Vulkan HAL shim | `/vendor/lib64/hw/vulkan.mali.so` → `mt6789/vulkan.mali.so` | 10,368 | `SONAME vulkan.mali.so`, exports `mali_vk_vendor_stub`, `NEEDED libGLES_mali.so` |
| Real Vulkan implementation | `/vendor/lib64/egl/mt6789/libGLES_mali.so` | 42,397,352 | contains `v1.r38p1` |
| ICD JSON directory | `/vendor/etc/vulkan/icd.d/` | — | does not exist |

Declared capability, from `/vendor/etc/permissions/`:

- `android.hardware.vulkan.version` = `4206592` = `VK_MAKE_VERSION(1,3,0)`
- `android.hardware.vulkan.level` = `1`
- `android.software.vulkan.deqp.level` = `132449025` (`0x07E50301`, 2021-03-01)

So the stock Vulkan driver is reached through the **legacy HAL module path**
(`hw/vulkan.mali.so`, exporting `HMI`), not through ICD JSON. A system-wide
Vulkan replacement therefore has to replace or wrap that HAL module; dropping an
ICD JSON file would be ignored by this loader.

GPU configuration as reported by DevCheck: Valhall, 256 kB L2, 256-bit bus,
64 FP32 ALUs — consistent with a Mali-G57 MC2 class part.

## 3. Vermagic: resolved, the release prefix is not the gate

The device reports kernel release `5.10.276-Yozora-KernelSU-Next`, while every
Mali module on disk declares vermagic `5.10.233-android12-9-...`. At first this
looked like a contradiction. It is not, and the earlier draft of this document
was wrong to call it one.

In this tree, `kernel/module.c` (`same_magic`, lines 1372-1381, `sublevel-276`)
reads:

```c
/* First part is kernel version, which we ignore if module has crcs. */
static inline int same_magic(const char *amagic, const char *bmagic,
			     bool has_crcs)
{
	if (has_crcs) {
		amagic += strcspn(amagic, " ");
		bmagic += strcspn(bmagic, " ");
	}
	return strcmp(amagic, bmagic) == 0;
}
```

With `CONFIG_MODVERSIONS=y` and a module that carries CRCs, the release prefix
is skipped and only the remainder is compared:

```
module: 5.10.233-android12-9-00060-gbb5c47aa4fec | SMP preempt mod_unload modversions aarch64
kernel: 5.10.276-Yozora-KernelSU-Next           | SMP preempt mod_unload modversions aarch64
                                                 ^ identical from here on
```

So loading a 5.10.233 vendor module into this 5.10.276 kernel is expected
behaviour, not a spoof and not a bypass, provided the flag string matches
exactly and every symbol CRC matches.

The consequences matter more than the explanation:

- The CRC check, not the version string, is the real ABI gate. A vermagic
  "match" proves nothing on its own, and a version mismatch is not the failure
  mode to watch.
- Because these three modules are loaded and in use on the running kernel,
  their CRCs already match this exact kernel build. That is strong evidence the
  running 5.10.276 kernel was built to stay vendor-module compatible, which is
  consistent with `Gki-yozora` commit `34fab5f8` reverting the regmap
  `use_raw_spinlock` change.
- Therefore the backport target is **5.10.276 with vendor-compatible CRCs**, and
  a ported r43p0 must resolve its imports against that build's `Module.symvers`,
  not against a stock 5.10.233 tree.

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

- Target kernel is **5.10.276**, and the binding constraint is that a candidate
  KBase must match the symbol CRCs of the kernel that is actually running. The
  vermagic release prefix (`5.10.233`) on vendor modules is a red herring under
  `CONFIG_MODVERSIONS`; do not optimize for it and do not "fix" it.
- The 15-module dependency set is not optional decoration. A candidate KBase
  must keep its imports resolvable against exactly those modules, in that
  dependency order, with matching CRCs.
- `mtk_platform_common` in the r43p0 tree expects `drivers/misc/mediatek`
  headers for `ged` and `gpufreq`; the live device confirms both are real,
  loadable modules, not stubs.
- Any change to exported symbol CRCs invalidates the working module set. That is
  why `34fab5f8` (regmap ABI revert) exists and why it must stay.

## 6. Artifacts collected, and what is still missing

Collected on 2026-12-16 and stored in `artifacts/kernel-abi-5.10.276-32/`:

- `Module.symvers` — 14,696 symbols with CRCs
- `.config` — exact build configuration
- `include/config/kernel.release` — `5.10.276-Yozora-KernelSU-Next`, identical to
  the running kernel

Still missing:

1. The vendor `mt6789` GPU platform glue source (`drivers/misc/mediatek` subset:
   `gpufreq`, GED) matching this exact ROM. Without it, 45 of the 385 KBase
   imports have no declaration and no build.
2. Optionally the boot log line showing `mali_kbase_mt6789` load, to confirm the
   loaded instance is the file recorded in §2 rather than a ramdisk copy.

With the symbol table in hand, a candidate build can now be checked
mechanically. Nothing here is a flashable or loadable driver.
