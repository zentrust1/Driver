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
