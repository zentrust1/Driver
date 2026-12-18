# Build iterations: what actually failed

Date: 2026-12-16

Each entry is a real CI run, the real log line that failed, and the fix that was
committed. Nothing here is predicted; if a cause is not visible in the log it is
not written down.

## Iteration 1 — "success" with no module

Run `49624654171`, conclusion `success`, artifact contained an **empty**
`ko-list.txt`.

The log had no `CC` line at all: `modpost` ran over an empty object list and
`make` exited 0. The reason is in the DDK's own `Makefile`:

```make
UNQUOTE_CONFIG_MTK_GPU_VERSION = $(subst ",,$(CONFIG_MTK_GPU_VERSION))
ifneq ($(UNQUOTE_CONFIG_MTK_GPU_VERSION),)
    obj-$(CONFIG_MALI_MIDGARD) += mali_kbase.o
else ifneq ($(wildcard $(KO_CODE_PATH)/platform/$(MTK_PLATFORM)),)
    obj-$(CONFIG_MALI_MIDGARD) += mali_kbase_$(MTK_PLATFORM).o
endif
```

`CONFIG_MTK_GPU_VERSION` was empty and `platform/mt6789` does not exist, so
neither branch ran and no `obj-*` was ever registered. Passing
`CONFIG_MALI_MIDGARD=m` alone is not enough: the file list is chosen by those two
conditions, not by the config alone.

Fixes committed:

- pass `CONFIG_MTK_GPU_VERSION` and `CONFIG_MTK_GPU_SUPPORT` so the LD1.0 branch
  is taken;
- the build step now fails when it produces no `.ko`, instead of reporting
  success. A green run with no artifact is worse than a red one.

## Iteration 2 — 107 objects compiled, then real errors

Run `49626816265`. The `obj-*` fix worked: 107 `CC`/`LD` lines. Errors, grouped
by cause:

| Count | Error | Cause | Fix |
| --- | --- | --- | --- |
| 97 | `'MAX'/'MIN' macro redefined` | 5.10.276 backports `MIN`, `MAX`, `MIN_T`, `MAX_T` into `include/linux/minmax.h`; the DDK defines them too, and `-Werror` turns the redefinition into a failure | `KCFLAGS="-Wno-error=macro-redefined"` |
| 3 files | `'mtk_gpufreq.h' file not found` | `mtk_platform_common.c`, `mali_kbase_gpuprops.c` and `mali_kbase_pm_driver.c` include it unconditionally, even with every MTK block disabled | clone the MTK glue headers on every build and use them as `DEVICE_MODULES_PATH` |
| 5 | `too many arguments provided to function-like macro invocation` (`mali_kbase_dummy_job_wa.c`) | the DDK defines a 4-argument function `in_range()`; 5.10.276 has a 3-argument `in_range()` **macro** | rename the local helper to `dummy_job_wa_in_range()` via `scripts/patch-r43p0-source.sh` |
| 4 | `use of undeclared identifier 'MODEL_LINUX_*_IRQ'` | `backend/gpu/Kbuild` adds the no-Mali model when `CONFIG_MALI_REAL_HW` is not `y` | pass `CONFIG_MALI_REAL_HW=y CONFIG_MALI_NO_MALI=n` |

Two of these are worth remembering:

- The `MIN`/`MAX` and `in_range` conflicts are **not** DDK bugs. They exist
  because this kernel has newer helpers backported into 5.10 than the vendor
  5.10.233 tree the DDK was written against. A 5.10.233 build would not show
  them, which is exactly why "it builds on the vendor tree" proves nothing here.
- `in_range` is a hard error, not a warning, so no flag can silence it. Renaming
  the helper is the only narrow fix that does not touch the kernel's macro.

## What is still deliberately off

The MTK platform blocks (`CONFIG_MALI_MTK_*`) stay disabled. They are the code
paths that call the 45 glue symbols, and their prototypes cannot be verified from
the glue binaries (no DWARF, no BTF). They get enabled one block at a time, after
the base build is green and the CRC assertion in CI passes.

## Iteration 3 — five errors, one cause

Run `49628812447`, 106 objects compiled, no module. Remaining errors:

```
mtk_platform_common.c:248:9:  implicit declaration of 'mt_gpufreq_target'
mtk_platform_common.c:248:36: undeclared identifier 'KIR_POLICY'
mtk_platform_common.c:230:13: implicit declaration of 'mt_gpufreq_bringup'
mali_kbase_gpuprops.c:160:12: implicit declaration of 'mt_gpufreq_get_shader_present'
mali_kbase_gpuprops.c:246:12: implicit declaration of 'mt_gpufreq_get_shader_present'
```

All five are the **v1** gpufreq API. The DDK picks the generation with one macro:

```c
#if defined(CONFIG_MTK_GPUFREQ_V2)
        bringup = gpufreq_bringup();
#else
        bringup = mt_gpufreq_bringup();
#endif
```

and the vendor header mirrors it:

```c
#if defined(CONFIG_MTK_GPUFREQ_V2)
#include <v2/include/gpufreq_v2.h>
#else
#include <v1/include/mtk_gpufreq_v1.h>
#endif
```

With the macro unset, the DDK compiled the v1 path while the device runs the v2
glue (`mtk_gpufreq_wrapper` + `mtk_gpufreq_mt6789`). Passing
`CONFIG_MTK_GPUFREQ_V2=y` fixes all five at once and makes the build agree with
what `docs/source-inventory.md` §2 inferred from module names.

This is also the first case where a build-time choice lines up with the live
symbol table: `gpufreq_bringup`, `gpufreq_commit`, `gpufreq_get_cur_freq`,
`gpufreq_get_cur_volt`, `gpufreq_dump_infra_status` and
`gpufreq_get_shader_present` are all exported by `mtk_gpufreq_wrapper`, not by a
v1 module. The v1 branch would have produced a module that compiles and then
fails to resolve at load.

## Iteration 4 — same five errors, because the config never reached the compiler

Run `49630462844`. 106 objects, `CONFIG_MTK_GPUFREQ_V2=y` passed on the `make`
command line, and the log contains **the same five errors**.

That is the lesson of this iteration, and it is worth stating precisely:

```sh
CONFIG_MTK_GPUFREQ_V2=y make ...      # a make variable, nothing more
```

A `CONFIG_*` passed on the `make` command line becomes a **make** variable. Make
conditionals see it:

```make
obj-$(CONFIG_MALI_MIDGARD) += mali_kbase.o          # works
ccflags-$(CONFIG_DEBUG_FS) += -DCONFIG_DEBUG_FS     # works
ifneq ($(CONFIG_MALI_REAL_HW),y)                    # works
```

C code does not. `#if defined(CONFIG_MTK_GPUFREQ_V2)` is resolved by the
preprocessor from `include/generated/autoconf.h`, which is generated from the
kernel `.config` — and this device's `.config` contains **no** `CONFIG_MTK_GPU*`
or `CONFIG_MALI*` option at all, because the MTK glue is built outside the
kernel tree. So the macro stayed undefined and the DDK compiled the v1 branch
again.

This also explains why the earlier fixes appeared to work and this one did not:
`CONFIG_MALI_MIDGARD`, `CONFIG_MALI_REAL_HW` and `CONFIG_MALI_PLATFORM_NAME` are
only ever read by make-level conditionals, so passing them on the command line
was sufficient. `CONFIG_MTK_GPUFREQ_V2` is read by the C preprocessor, so it is
not.

Vendor precedent: MTK's own `Kbuild-mtk-custom-env` does exactly this for the
macros it needs in C, e.g. `ccflags-y += -DCONFIG_MALI_MTK_COMMON` and
`ccflags-$(CONFIG_DEBUG_FS) += -DCONFIG_DEBUG_FS`. The value is now defined twice
in CI — once as a make variable, once as `-D` — which covers both readers.

Which generation is correct is not a guess: the stock module imports
`gpufreq_bringup`, `gpufreq_commit` and `gpufreq_get_shader_present`, which are
declared in `v2/include/gpufreq_v2.h` and absent from
`v2_legacy/include/gpufreq_v2_legacy.h`. Of the 15 `gpufreq_*` imports, 12 are
declared in the v2 header; the other three (`gpufreq_hardstop_dump_slog`,
`gpufreq_set_timestamp`, `gpufreq_check_bus_idle`) are not declared in any
public gpufreq header, so they are wrapper-internal and irrelevant to this
choice.

## Iteration 5 — gpufreq errors gone, two dead functions

Run `49631397372`, 106 objects. All five gpufreq errors disappeared, which
confirms the `-D` diagnosis from iteration 4. Two errors left:

```
mtk_platform_common.c:266:13: error: unused function 'mtk_common_procfs_init'
mtk_platform_common.c:291:13: error: unused function 'mtk_common_procfs_term'
```

The guards are mismatched in the vendor source:

```c
#if IS_ENABLED(CONFIG_PROC_FS)              /* definition */
static void mtk_common_procfs_init(struct kbase_device *kbdev) { ... }
...
#if IS_ENABLED(CONFIG_MALI_MTK_PROC_FS)     /* call site */
        mtk_common_procfs_init(kbdev);
#endif
```

`CONFIG_PROC_FS` is force-defined by MTK's `Kbuild-mtk-custom-env`, so the
functions are compiled; `CONFIG_MALI_MTK_PROC_FS` is off, so nothing calls them.

Before deciding what to do, the device was asked directly whether the stock
module enables that block. Its `PROC_ROOT` is `"mtk_mali"`, and:

```sh
ls -d /proc/mtk_mali        # does not exist
ls -d /proc/ged /proc/gpufreqv2   # both exist
```

So the stock r32p1 module **also** leaves `CONFIG_MALI_MTK_PROC_FS` off. Turning
it on would have added a `/proc` entry the stock driver does not create — a
behaviour change made to silence a warning. That is the wrong trade.

The real difference is `CONFIG_WERROR=y` in the device `.config`, which the
vendor's own build of this tree did not have. Dead code behind a disabled config
is normal; turning every dead function into a build failure is not.

Fix: `-Wno-error=unused-function`, keeping the warning visible in the log. No
`CONFIG_MALI_MTK_*` block was enabled, so the surface that calls the 45 glue
symbols is unchanged.

## Iteration 6 — compilation clean, two symbols missing at link

Run `49632090119`: 106 objects, **zero compiler errors**, 262 warnings (all the
suppressed classes). `modpost` then stopped the module with exactly two:

```
ERROR: modpost: "mtk_platform_pm_term" [mali_kbase.ko] undefined!
ERROR: modpost: "mtk_platform_pm_init" [mali_kbase.ko] undefined!
```

Both are declared in `platform/mtk_platform_common.h` and called unconditionally
from `mtk_common_device_init()` / `mtk_common_device_term()`:

```c
if (mtk_platform_pm_init(kbdev)) { ... }     /* mpc.c:420 */
mtk_platform_pm_term(kbdev);                 /* mpc.c:483 */
```

They are defined in `platform/mt6789/mali_kbase_config_mt6789.c`. That directory
does not exist in r43p0, and it exists in no other DDK of this vendor tree except
the Avalon ones (`mali-r49p1`, `mali-r54p1`, `a16w_jm`), which are a different
architecture and cannot be dropped into a Valhall build.

Two observations shaped the decision:

1. In the Avalon file, `mtk_platform_pm_init()` only registers runtime-PM
   callbacks when the device tree sets `sleep-mode-enable`, and reports
   `"No dts property setting, default disabled"` otherwise. The GPU node on this
   device is `/proc/device-tree/soc/mali@13000000`, and its properties are:
   `#cooling-cells compatible ged-supply interrupt-names interrupts name
   operating-points-v2 phandle reg` — no `sleep-mode-enable`. So the callback
   branch is not taken on this hardware regardless of implementation.
2. That does **not** make the driver functional. The missing file is also what
   powers the GPU through the glue (`gpufreq_power_control`,
   `gpufreq_power_ctrl_enable` are among the 45 imports). A placeholder can make
   the module link; it cannot make it drive the GPU.

Decision: `ci/mtk_platform_pm_stub.c` supplies the two symbols for the
ABI-verification build. It reads the same property and prints the same message,
and it prints an extra `dev_warn` on every init:

```
stub: MTK platform PM is a placeholder; GPU power is not managed by this module
```

so a build containing it can never be mistaken for a working driver. The patch
script copies the file into the throwaway clone and registers it in
`platform/mtk_platform_common/Kbuild`, failing hard if either step stops
matching.

This makes the next milestone honest: a module that links with the device's exact
CRCs and is explicitly **not installable**. Real GPU power management needs a
`platform/mt6789` implementation written against the r43p0 API and the 45-symbol
contract, which is a separate gate.

## Side effect worth knowing: the module name comes from the same Makefile branch

```make
ifneq ($(UNQUOTE_CONFIG_MTK_GPU_VERSION),)
    obj-$(CONFIG_MALI_MIDGARD) += mali_kbase.o                    # LD1.0
else ifneq ($(wildcard $(KO_CODE_PATH)/platform/$(MTK_PLATFORM)),)
    obj-$(CONFIG_MALI_MIDGARD) += mali_kbase_$(MTK_PLATFORM).o    # LD2.0
    mali_kbase_$(MTK_PLATFORM)-y += $(mali_kbase-y) $(mali_kbase-m)
endif
```

The current build passes `CONFIG_MTK_GPU_VERSION` to force LD1.0, so the object
is `mali_kbase.o` and the module name compiled into `__this_module` is
`mali_kbase`. The stock module on the device is `mali_kbase_mt6789`.

That matters for installation, not for ABI verification: loading a module named
`mali_kbase` next to the stock `mali_kbase_mt6789` would create a second
registration of the same driver rather than replacing it. Renaming the file is
not enough, because the name is embedded at compile time from `KBUILD_MODNAME`.

The fix is the same work as the missing platform: once `platform/mt6789/` exists,
the `wildcard` succeeds, LD2.0 is taken, and the object becomes
`mali_kbase_mt6789.o` — the same name as the stock module. So implementing the
platform directory solves the power-management gap and the module-name gap in
one step, instead of being worked around with a rename later.

## Iteration 7 — the stub was registered as a source file, not an object

Run `49634322383`. LTO linked, then `modpost` died with a path that does not
exist:

```
.../platform/mtk_platform_common/.mtk_platform_pm_stub.c.cmd: No such file or directory
make[2]: *** [../scripts/Makefile.modpost:168: .../Module.symvers] Error 1
```

The log contains no `CC` line for the stub at all, so the first thing to check is
the registration. It said:

```make
mali_kbase-y += $(curr)/mtk_platform_pm_stub.c     # wrong
```

Kbuild object lists take objects. Every line in the vendor's own Kbuild, and
every other line in `mali_kbase-y`, ends in `.o`:

```make
mali_kbase-y += $(curr)/mtk_platform_common.o
```

A `.c` entry is not an object, so kbuild tried to treat it as a build target
whose name ends in `.c`; `if_changed` then derived the command file for that
target (`.<name>.c.cmd`), and modpost stopped before producing `Module.symvers`.
The registration must be `mtk_platform_pm_stub.o`, and the object is then built
from the `.c` in the same directory by the ordinary rule.

The patch script now writes the `.o` form. It still fails hard when the entry
cannot be added, and the build fails hard when no `.ko` is produced, so this
class of mistake cannot pass silently.

## Iteration 8 — a module, and its ABI measured against the stock one

Run `49635295573`, conclusion `success`.

```
mali_kbase.ko   37,040,864 bytes   (unstripped)
vermagic:       5.10.276-Yozora-KernelSU-Next+ SMP preempt mod_unload modversions aarch64
name:           mali_kbase
depends:        mtk_gpufreq_wrapper
353 __versions records (352 imports + module_layout)
```

### What was compared, and how

| Comparison | Result |
| --- | --- |
| Imports resolved | 352 of 352: 349 from `vmlinux`, 3 from `mtk_gpufreq_wrapper` |
| Symbols shared with the stock module | 307 |
| Of those, CRCs identical | **307 of 307, zero mismatches** |
| Glue imports made by this build | 3 — `gpufreq_bringup` `fb01b4e5`, `gpufreq_commit` `83a878ce`, `gpufreq_get_shader_present` `82667f4d` — all equal to the stock module's own records |
| `module_layout` CRC | `7c24b32d` on both |
| vermagic flags after the release string | Identical to the stock module's `SMP preempt mod_unload modversions aarch64` |

The vermagic prefix differs (`5.10.233-android12-9-00060-gbb5c47aa4fec` on the
stock module, `5.10.276-Yozora-KernelSU-Next+` here) and that is not a defect:
with `CONFIG_MODVERSIONS=y`, `same_magic()` skips everything before the first
space and compares only the flags. The flags match, and the CRC of
`module_layout` — the struct that would break silently if they did not — is the
same value.

### Why this is still not installable

Two rows in `docs/abi-checklist.md` fail, and both have the same cause:

- **F3**: the module is named `mali_kbase`, not `mali_kbase_mt6789`, and it
  depends on one glue module instead of eight. Loading it would register a second
  driver, not replace the stock one.
- **D4**: the build uses the ARM `devicetree` platform, which takes the GPU clock
  and regulators from DT. This device's GPU node has neither.

The import lists say it most plainly. The stock module imports
`gpufreq_power_control`, `ged_dvfs_*`, `devfreq_*`, `dma_buf_*`, `aee_rr_*` and
no `clk_get_rate`; this build imports `clk_get_rate`, `regulator_enable`,
`pm_runtime_*` and three `gpufreq_*` calls that come from
`mtk_platform_common.c`. That difference is the missing `platform/mt6789`.





## Iteration 9 — the real platform was installed, and `curr` rewrote an earlier Kbuild

Run `49644571673`, inputs `enable_mtk_platform=true`,
`enable_mtk_dvfs=false`. The patch script installed `platform/mt6789`, the
Makefile printed

```
*GPU [mtk-Kbuild] CONFIG_MTK_GPU_VERSION =
*GPU [mtk-Kbuild] CONFIG_MALI_PLATFORM_NAME = "mt6789"
```

so LD2.0 was active and the target was `mali_kbase_mt6789.o` — the naming path
that the stock module uses. 103 objects compiled. Then the link target failed
without a single compiler error:

```
make[2]: *** No rule to make target '.../platform/mt6789/mtk_platform_common.o',
        needed by '.../mali_kbase_mt6789.o'.
```

The missing path is the surprise: `mtk_platform_common.o` belongs to
`platform/mtk_platform_common/`, not to `platform/mt6789/`.

`platform/mtk_platform_common/Kbuild` contains

```make
curr := platform/mtk_platform_common
mali_kbase-y += $(curr)/mtk_platform_common.o
```

`mali_kbase-y` is a recursively expanded variable, so `$(curr)` is expanded when
the variable is used, not when the line is read. The top-level Makefile includes
`platform/mtk_platform_common/Kbuild` at line 122 and
`platform/$(MALI_PLATFORM_DIR)/Kbuild` at line 143. The new file set
`curr := platform/$(MALI_PLATFORM_DIR)` in between, so the earlier entry expanded
as `platform/mt6789/mtk_platform_common.o`.

The fix is to not touch `curr` at all and write the object path literally. The
devicetree Kbuild already does this (`platform/$(MALI_PLATFORM_DIR)/...` without
`curr`), which is why the same variable never caused a problem before.

The object count makes the same point from another side: 106 before (three
devicetree objects plus the stub), 103 now (those four replaced by one platform
object).
