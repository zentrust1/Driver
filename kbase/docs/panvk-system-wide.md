# System-wide PanVK on the Advan X1: what it takes

Date: 2026-12-16

Goal being planned: replace the kernel GPU driver (KBase r32p1 → r43p0) **and**
make Mesa PanVK the Vulkan driver for every app on the device, the way the stock
driver is.

Both halves are possible, but they are separate layers with very different risk
profiles, and this document keeps them separate. Mixing them is how a port turns
into a bootloop.

## 1. The two layers

| Layer | Lives in | Loaded when | Failure blast radius |
| --- | --- | --- | --- |
| Kernel KBase | `/vendor_dlkm/lib/modules/mali_kbase_mt6789.ko` | early boot, by `init` | whole GPU: UI, GLES, Vulkan |
| Vulkan userspace | `/vendor/lib64/hw/vulkan.mali.so` (+ 32-bit) | lazily, when a process first calls `vkCreateInstance` | Vulkan apps only |

They can be changed independently. PanVK talks to KBase through `/dev/mali0`, so
a stock KBase is enough for PanVK; and a new KBase does not require PanVK.

## 2. Measured facts that decide the mechanism

From `docs/device-baseline-live.md` (all read-only):

- The Vulkan loader is `/system/lib64/libvulkan.so` (274,912 bytes). It contains
  neither `icd.d` nor `VK_ICD_FILENAMES` strings; it does contain a `mali`
  fallback.
- `/vendor/lib64/hw/vulkan.mali.so` is a **10,368-byte shim** with
  `SONAME vulkan.mali.so`, exporting `mali_vk_vendor_stub` and `NEEDED
  libGLES_mali.so`. The real Vulkan implementation is inside
  `/vendor/lib64/egl/mt6789/libGLES_mali.so` (42,397,352 bytes, `v1.r38p1`).
- `/vendor/etc/vulkan/icd.d/` does not exist.

Consequence: on this ROM, a Vulkan driver is installed by replacing the **HAL
module** `hw/vulkan.mali.so`, not by dropping an ICD JSON. Adding a JSON file
would simply be ignored.

This is why the Mesa package matters: `patches/app-loader/001-android-icd-exports.patch`
in `zenithblue-oss/panvk-kbase-android` makes `libvulkan_panfrost` export the ICD
entry points **in addition to** `HMI`, explicitly so the same `.so` can be
loaded by an ordinary app process (AdrenoTools-style) and by the platform HAL
loader.

## 3. Overlay on `/vendor/lib64` is already proven on this device

This is not a theory about what KernelSU can do; it is what the device is
running right now:

```
overlay on /vendor/lib64 type overlay (ro,...,lowerdir=/mnt/tB778.../mtkcam-level3/vendor/lib64:/vendor/lib64)
```

Installed modules include `mtkcam-level3`, which overlays `/vendor/lib64` exactly
the way a PanVK package would, and `hybrid_mount`. `CONFIG_OVERLAY_FS=y` and
`CONFIG_KSU=y` are set in the device's own `.config`.

So for the Vulkan layer, a KernelSU module containing:

```
system/vendor/lib64/hw/vulkan.mali.so          # aarch64 PanVK
system/vendor/lib/hw/vulkan.mali.so            # 32-bit, if a build exists
```

(or the `mt6789/` real file instead of the symlink) has a working delivery
mechanism on this device. No boot-time race: the file is opened lazily.

## 4. The kernel layer needs a different delivery mechanism

`/vendor_dlkm/lib/modules/mali_kbase_mt6789.ko` is loaded by `init` before
KernelSU's post-fs-data stage, so an overlay placed then is too late. A module
that only overlays the `.ko` will silently keep running the old driver.

The mechanism that does work is unload/reload after boot:

```
rmmod mali_kbase_mt6789
insmod /data/adb/modules/<pkg>/mali_kbase_mt6789.ko
```

`CONFIG_MODULE_UNLOAD=y` is set, so `rmmod` exists and no reboot is needed to
back out. But the window in between has no GPU driver bound, and a failed load
leaves the system without a display driver. That is the one genuinely dangerous
step in this project, and it is why the kernel layer stays out of the first
packages.

## 5. What the upstream PanVK release already provides

`zenithblue-oss/panvk-kbase-android`, release `panvk-kbase-v26.3.1`:

| Field | Value |
| --- | --- |
| Driver | Mesa 26.3.0-devel, `git-795ca7ff3e`, build 122i |
| Coverage | one universal `.so`, Mali arch v6 to v14 |
| Android asset | `libvulkan_panfrost-android-aarch64.so` (34,850,936 bytes) |
| Matching profile | `profiles/g57-v9-jm.json`: panArch 9, JM frontend, `kernelInterface: mali_kbase` |
| Profile's declared UAPI | `11.0` (a floor, not the device's exact value) |
| G57 MC2 evidence | README test table: v9 / Mali-G57 MC2 / Lenovo TB336FU / PanProbe 41/41 |

The device's GPU is reported by KBase itself as:

```
/sys/class/misc/mali0/device/gpuinfo -> Mali-G57 2 cores r0p1 0x9093
```

So the profile matches this GPU family (`0x9093`), and G57 MC2 is an already
tested configuration upstream, on an MT6835 sibling SoC.

Caveats that must not be glossed over:

- The device's KBase declares **UK 11.38** because it was patched forward from
  vendor r32p1 to serve the r38p1 userspace. Whether PanVK's kbase backend
  accepts a 11.38 JM interface is unverified. PanProbe is the cheap way to find
  out, and it changes nothing permanent.
- Only an aarch64 `.so` ships. 32-bit Vulkan apps would get no driver.
- The permission XMLs keep advertising Vulkan 1.3 with dEQP level 2021-03-01.
  PanVK is not certified against that claim. The claim stays on the device
  either way; it is a property file, not a measurement.

## 6. Order of work

| Step | Change | Reversible by | Gate |
| --- | --- | --- | --- |
| P1 | Run PanProbe on the stock driver, record baseline | nothing changed | G4 baseline |
| P2 | KSU module: PanVK HAL replacement only | delete module + reboot | G4, G5 |
| P3 | PanVK + r43p0 `.ko` built in CI, not installed | nothing changed | B4, D5, F |
| P4 | Install r43p0 `.ko` with `rmmod`/`insmod` | `rmmod` + `insmod` stock | G2, G3 |
| P5 | Both together | revert per layer | all |

P2 can happen before any kernel work finishes, because PanVK talks to the stock
KBase. P4 must not happen before the UAPI comparison (gates C4–C7) is done,
because the device's own 11.38 userspace is what it has to satisfy.

## 7. What this document does not claim

- It does not claim PanVK will run on this device. It records that the upstream
  release targets exactly this GPU class and that the install mechanism exists
  here.
- It does not claim r43p0 is UAPI-compatible with the device's patched 11.38
  userspace. That is what gates C4–C7 exist to determine.
- It does not claim the r43p0 module will load. B4 can only be answered by a
  build against `artifacts/kernel-abi-5.10.276-32/Module.symvers`.
