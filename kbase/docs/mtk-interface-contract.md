# MTK interface contract for the KBase port

Derived from measured data, not from guessing. Date: 2026-12-16.

Sources:

- `artifacts/kernel-abi-5.10.276-32/Module.symvers` — 14,696 symbols exported by
  the running kernel build (`5.10.276-Yozora-KernelSU-Next`).
- `artifacts/kernel-abi-5.10.276-32/.config` — the matching configuration.
- `mali_kbase_mt6789.ko` as installed on the device (SHA-256
  `29aea6e6753efb6f…17aac0`), symbol table read with `readelf -sW`.

## 1. Summary of the import surface

| Category | Count |
| --- | --- |
| Undefined symbols in the live KBase module | 385 |
| Resolved from `Module.symvers` (vmlinux / GKI core) | 340 |
| Resolved only from MTK companion modules | 45 |
| KBase symbols present in `Module.symvers` | 0 |

The last row matters: KBase is an external module, so its own exports are not in
the kernel's symbol table. Companion modules (`mali_mgm`, `mali_prot_alloc`)
resolve their KBase imports against KBase's own `Module.symvers`, not this one.

The 340 from vmlinux are ordinary kernel APIs: DMA, IOMMU, PM, devfreq, fences,
debugfs, tracepoints, SCMI, and so on. They are the part a 5.10.276 API
adaptation must keep compiling; they are not device-specific.

The 45 below are the device-specific part. Any ported KBase must resolve
exactly these names, from the same helpers, with matching CRCs. If a symbol
disappears, the port is not equivalent to the working driver.

## 2. The 45 MTK symbols, grouped by provider

### GED (9)

```
ged_dvfs_cal_gpu_utilization_ex_fp
ged_dvfs_get_last_commit_idx
ged_dvfs_gpu_clock_switch_notify
ged_dvfs_gpu_freq_commit_fp
ged_dvfs_set_gpu_core_mask_fp
ged_log_buf_alloc
ged_log_buf_free
ged_log_buf_print2
is_gpu_ged_log_enable
```

### gpufreq (15)

```
gpufreq_bringup
gpufreq_check_bus_idle
gpufreq_commit
gpufreq_dump_infra_status
gpufreq_get_cur_freq
gpufreq_get_cur_oppidx
gpufreq_get_cur_volt
gpufreq_get_dynamic_power
gpufreq_get_leakage_power
gpufreq_get_shader_present
gpufreq_hardstop_dump_slog
gpufreq_power_control
gpufreq_power_ctrl_enable
gpufreq_set_limit
gpufreq_set_timestamp
```

### mtk GPU helpers, PMU, SWPM, fence (12)

```
mtk_get_gpu_loading
mtk_get_gpu_memory_usage_fp
mtk_get_gpu_pmu_deinit_fp
mtk_get_gpu_pmu_init_fp
mtk_get_gpu_pmu_swapnreset_fp
mtk_get_gpu_pmu_swapnreset_stop_fp
mtk_gpu_fence_debug_dump_fp
mtk_ltr_gpu_pmu_start_fp
mtk_ltr_gpu_pmu_stop_fp
mtk_notify_gpu_freq_change_fp
mtk_set_gpu_idle_fp
mtk_swpm_gpu_pm_start_fp
```

### QoS (1)

```
MTKGPUQoS_setup
```

### AEE / exception recording (3)

```
aee_rr_curr_gpu_dvfs_status
aee_rr_rec_gpu_dvfs_status
mt_irq_dump_status
```

### TinySys SCMI (2)

```
get_scmi_tinysys_info
scmi_tinysys_common_set
```

### SSPM reserved memory (3)

```
sspm_reserve_mem_get_phys
sspm_reserve_mem_get_size
sspm_reserve_mem_get_virt
```

## 3. Why this list is the real work item

`platform/mtk_platform_common` in the r43p0 import includes `<mtk_gpufreq.h>`
and `<ged_dvfs.h>` and calls into this same family. So the contract and the
source agree: the port cannot be "KBase alone". It is KBase plus a preserved
MTK surface of 45 entry points.

Practical consequences:

- A 5.10.276 API port that drops any of these is not a port, it is a different
  driver.
- `mtk_platform_common` cannot compile without the headers that declare these
  functions; the headers live in `drivers/misc/mediatek`, which the GKI tree
  does not have.
- Function-pointer style names (`*_fp`) indicate the MTK side registers
  callbacks rather than exporting stable functions. The registration path is
  part of the contract too, not just the symbol name.

## 4. Kernel configuration facts that constrain the port

From the captured `.config`:

| Option | Value | Meaning |
| --- | --- | --- |
| `CONFIG_MODVERSIONS` | `y` | CRCs are the ABI gate; release prefix is ignored |
| `CONFIG_MODULE_UNLOAD` | `y` | modules can be unloaded, so a bad test can be reverted without a reboot |
| `CONFIG_MODULE_FORCE_LOAD` | `y` | present, but using it would only hide a CRC failure; do not use |
| `CONFIG_MODULE_SIG` | not set | unsigned external modules load without signature checks |
| `CONFIG_MALI*` | absent | Mali is not built into this kernel; it is entirely modular |
| `CONFIG_MTK_GPU*` | absent | no MTK GPU platform code in the kernel tree either |
| `CONFIG_CFI_CLANG`, `CONFIG_SHADOW_CALL_STACK` | `y` | the candidate module must be built with a compatible clang and CFI/SCS enabled |

The last row is a common source of "builds fine, dies at load" reports on GKI
kernels.

## 5. Reproducing this analysis

```sh
scripts/check-symbols.sh artifacts/kernel-abi-5.10.276-32/Module.symvers mali_kbase_mt6789.ko
```

The script prints the three counts above and the list of imports that are not
satisfied by vmlinux. Run it again for every candidate build; it is the fastest
way to see whether a port still needs the same MTK surface.
