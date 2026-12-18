# `platform/mt6789` for r43p0

The r43p0 snapshot in the vendor tree ships `platform/mtk_platform_common` but
not `platform/mt6789`. The common code calls two functions that only the
platform directory defines:

- `mtk_platform_pm_init()` / `mtk_platform_pm_term()`, from
  `mtk_common_device_init()` / `mtk_common_device_term()`
  (`platform/mtk_platform_common/mtk_platform_common.c:420` and `:483`);
- `kbase_get_platform_config()`, which `mali_kbase_platform_fake.c` calls when
  the kernel has no device tree support.

It also reads the power-management callbacks through
`POWER_MANAGEMENT_CALLBACKS` (`backend/gpu/mali_kbase_pm_backend.c:53`), a macro
that comes from `<mali_kbase_config_platform.h>` — the header the platform
directory provides.

Without this directory the ABI build used the ARM `devicetree` platform, which
derives GPU power from device tree clocks and regulators. This device's GPU node
has neither, and its power comes from the MediaTek gpufreq glue. The import list
of the stock module shows the same split:

| Stock `mali_kbase_mt6789.ko` imports | The `devicetree` build imports |
| --- | --- |
| `gpufreq_power_control`, `gpufreq_power_ctrl_enable`, `gpufreq_commit`, `gpufreq_bringup`, `ged_dvfs_*` | `clk_get_rate`, `regulator_enable`, `pm_runtime_*` |

## Files

| File | Role |
| --- | --- |
| `ci/mt6789/mali_kbase_config_mt6789.c` | Power callbacks, platform config, runtime-PM registration |
| `ci/mt6789/mali_kbase_config_platform.h` | `POWER_MANAGEMENT_CALLBACKS`, `PLATFORM_FUNCS`, `AUTO_SUSPEND_DELAY` |
| `ci/mt6789/Kbuild` | Registers the object as `platform/mt6789/mali_kbase_config_mt6789.o` |

`scripts/patch-r43p0-source.sh <src> mt6789` copies the three files into
`<src>/platform/mt6789/` in the throwaway CI clone. Without the second argument
the script still installs the ABI-only stub, so the two build modes stay
separate.

## Power flow

`power_on` / `power_off` are the real power switches. They are serialised by one
mutex, exactly like the vendor file.

| Callback | What it does |
| --- | --- |
| `power_on` | If gpufreq is in bring-up mode or has delegated power control, mark the GPU active and report a lost state. If already active, report state preserved. If a suspend is in progress, do nothing. Otherwise `gpufreq_power_control(GPU_PWR_ON)`, mark active, notify ged (only when the DVFS policy is compiled in), and commit the OPP that was last saved |
| `power_off` | Save the last committed OPP, notify ged, clear the active flag, then `gpufreq_power_control(GPU_PWR_OFF)` |
| `power_suspend` | Power off if active, then set the suspend flag |
| `power_resume` | Clear the suspend flag |

The two decisions that differ from a literal copy of the vendor file are stated
here on purpose:

1. **Power-on failure returns 1, not 0.** The vendor file returns 0 when
   `gpufreq_power_control(GPU_PWR_ON)` fails, which tells KBase that the GPU
   state was preserved even though the GPU never came up. Returning 1 makes the
   core treat the state as lost and re-initialise; the failure is also logged at
   error level. There is no error return in this callback, so this is the only
   signal available.
2. **`-1` from `mtk_common_ged_dvfs_get_last_commit_idx()` is ignored.** That
   helper returns `-1` when `CONFIG_MALI_MTK_DVFS_POLICY` is compiled out, and
   `mtk_common_gpufreq_commit(-1)` is a no-op. Keeping the previous value avoids
   silently losing the OPP when the DVFS policy is not built in.

## Runtime PM

The runtime-PM callbacks (`power_runtime_init/term/on/off`) are installed only
when the GPU node has `sleep-mode-enable`. The vendor file makes the same
choice. This device does not have that property:

```
# /proc/device-tree/soc/mali@13000000
#cooling-cells compatible ged-supply interrupt-names interrupts name
operating-points-v2 phandle reg
```

So on this device the direct path above is the only one used, and the kernel log
will contain `Sleep mode: No dts property setting, default disabled`.

## Symbols used, and where their CRCs come from

Every external call is a symbol the stock module also imports, so its CRC is
already in `artifacts/kernel-abi-5.10.276-32/glue-owners.tsv`:

| Symbol | Owner | CRC |
| --- | --- | --- |
| `gpufreq_power_control` | `mtk_gpufreq_wrapper` | `c615ea7e` |
| `gpufreq_power_ctrl_enable` | `mtk_gpufreq_wrapper` | `ea926b14` |
| `gpufreq_bringup` | `mtk_gpufreq_wrapper` | `fb01b4e5` |
| `gpufreq_commit` | `mtk_gpufreq_wrapper` | `83a878ce` |
| `ged_dvfs_gpu_clock_switch_notify` | `ged` | `6bf0c7dc` |
| `ged_dvfs_get_last_commit_idx` | `ged` | `f591cac9` |
| `gpufreq_get_cur_freq` / `gpufreq_set_limit` / `gpufreq_get_cur_oppidx` | `mtk_gpufreq_wrapper` | used only when the MTK DVFS policy is enabled |

The CRCs are not typed by hand anywhere in the build: they are generated from
the stock module's `__versions` section by `scripts/make-glue-symvers.sh`, and
the verification step fails if any imported glue symbol has a different CRC.

## Build selection: LD1.0 versus LD2.0

The DDK `Makefile` chooses between two module layouts:

```make
ifneq ($(UNQUOTE_CONFIG_MTK_GPU_VERSION),)
    obj-$(CONFIG_MALI_MIDGARD) += mali_kbase.o              # LD1.0
else ifneq ($(wildcard $(KO_CODE_PATH)/platform/$(MTK_PLATFORM)),)
    obj-$(CONFIG_MALI_MIDGARD) += mali_kbase_$(MTK_PLATFORM).o   # LD2.0
endif
```

`platform/mt6789` exists in this mode, but LD1.0 still wins whenever
`CONFIG_MTK_GPU_VERSION` is non-empty. The workflow therefore passes
`CONFIG_MTK_GPU_VERSION` **only** for the `devicetree` build. With
`enable_mtk_platform=true` the variable is empty, LD2.0 applies, and the module
is named `mali_kbase_mt6789` — the name the device's own module has.

`CONFIG_MTK_GPU_VERSION` has no other use in the source: `grep -rn` over the
r43p0 DDK finds it only in the `Makefile` branch above. The version string the
driver reports comes from `MALI_RELEASE_NAME`, which defaults to
`"r43p0-00dev1"` in the DDK's own `Makefile`.

## Deliberately not in this file

| Area | Why it is absent | Consequence |
| --- | --- | --- |
| MTK DVFS policy (`mtk_platform_dvfs.c`, devfreq governor) | Optional, and it is a large additional symbol surface. Enabled separately through the `enable_mtk_dvfs` workflow input | Without it the GPU runs at the committed OPP (0 after the first power-on) and `mtk_common_ged_dvfs_get_last_commit_idx()` returns -1 |
| SWPM / PMU (`mtk_get_gpu_pmu_*`, `mtk_ltr_gpu_pmu_*`) | Separate feature, guarded by `CONFIG_MTK_GPU_SWPM_SUPPORT` | No power/leakage accounting |
| AEE IPANIC footprints (`aee_rr_*`) | Separate feature, guarded by `CONFIG_MTK_AEE_IPANIC` | No GPU DVFS footprint in the AEE record |
| GPU QoS (`MTKGPUQoS_setup`) | Separate feature, called from `mtk_platform_common`, not from the platform file | Not set up by this module |
| ACP / DSU requests | Separate feature, guarded by `CONFIG_MALI_MTK_ACP_DSU_REQ` | Not issued |

Each of those is a separate decision with its own imports and its own CRC
consequences, and none of them is required for the GPU to power on and execute
work.

## Status

This file has not run on the device. It is built in CI against the exact 5.10.276
tree and `.config`, and its imports are checked against the device CRCs. Loading
it requires unloading the stock module first, because both bind the same device
tree node (`arm,mali-valhall`); that step is deliberately kept out of the build
repository until the UAPI comparison (gates C4–C7 in `docs/abi-checklist.md`) is
done.
