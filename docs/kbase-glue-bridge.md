# KBase r43p0 over the stock MTK glue

Date: 2026-12-16

Decision recorded here: **the MTK glue stays binary.** `ged`, `mtk_gpufreq_mt6789`,
`mtk_gpufreq_wrapper`, `mtk_gpu_hal`, `sspm_v3`, `tinysys_scmi`, `mrdump`,
`mtk_gpu_qos` and `irq_dbg` are already loaded and working. Nothing about them is
ported from 6.12 down to 5.10.

What the KBase port provides instead is three narrow things:

1. a **header shim** that only declares the glue functions KBase calls,
2. a **CRC bridge** so `modpost` links against the right symbol versions,
3. an **API compatibility layer** that adapts r43p0's 6.12-era kernel API usage
   to this 5.10.276 tree.

Each of the three now rests on measured data rather than assumption.

## 1. The glue surface is exactly 45 symbols, and all of them exist

Every symbol the stock module imports is listed in its own `__versions` section.
Cross-checking that list against the device's `Module.symvers` splits it cleanly:

| Group | Count | Meaning |
| --- | --- | --- |
| Resolved by the kernel itself | 341 | CRCs match `artifacts/kernel-abi-5.10.276-32/Module.symvers` exactly |
| Resolved by MTK companion modules | 45 | absent from `Module.symvers`, present in `/proc/kallsyms` |
| **Total `__versions` records** | **386** | the 385 `UND` symbols in `.symtab` plus `module_layout` |

The owners of the 45, read from `/proc/kallsyms` (never guessed):

| Module | Symbols |
| --- | --- |
| `mtk_gpufreq_wrapper` | 15 |
| `mtk_gpu_hal` | 12 |
| `ged` | 9 |
| `sspm_v3` | 3 |
| `tinysys_scmi` | 2 |
| `mrdump` | 2 |
| `mtk_gpu_qos` | 1 |
| `irq_dbg` | 1 |

Not one of them is missing. So "keep the glue, only declare it" is not a hope: the
symbols KBase needs are all exported by modules that are currently loaded.

Machine-readable: `artifacts/kernel-abi-5.10.276-32/glue-owners.tsv`
(`symbol`, `crc`, `owning module`).

## 2. The CRC bridge is exact, not estimated

With `CONFIG_MODVERSIONS=y`, `modpost` writes one
`struct modversion_info { unsigned long crc; char name[56]; }` per imported
symbol into the module's `__versions` section. The stock
`mali_kbase_mt6789.ko` has that section: `0x6080` bytes, exactly 386 records.

That gives the expected CRC of every import, including the 45 glue ones. The
values were validated the only way that matters:

```
imports total          : 386
match with symvers     : 341
mismatch               : 0
not in symvers         : 45
```

341 out of 341 that *can* be checked match the device's captured `Module.symvers`
with zero mismatches, including `module_layout`. That confirms the extraction
method and confirms that the captured `Module.symvers` is from the same kernel
build that produced the working module. The remaining 45 CRCs therefore are the
CRCs the loaded glue modules really export — the stock module loads on this
kernel, so its expectations are satisfied by definition.

The build turns this into a normal `Module.symvers` fragment:

```
sh scripts/make-glue-symvers.sh \
  artifacts/kernel-abi-5.10.276-32/Module.symvers \
  artifacts/kernel-abi-5.10.276-32/glue-owners.tsv \
  glue.symvers
cat glue.symvers >> out/Module.symvers
```

`modpost` then resolves the 45 names and writes the correct CRCs into the new
module, which is the same thing that happened when the stock module was built.

Two invariants:

- `CONFIG_MODULE_FORCE_LOAD` is never used. It exists in the device config and
  using it would turn a CRC mismatch into an unloadable-driver incident.
- The CI job re-extracts `__versions` from the produced `.ko` and compares all 45
  CRCs against `glue-owners.tsv`. If a single one differs, the job fails. That is
  gate B4 made executable instead of argued.

## 3. What "update header" means concretely

Not "copy the 6.12 MTK headers in". That would drag in struct definitions and
config plumbing for a driver generation this ROM does not run, and the first
include error would hide the real ones.

The shim declares only what the 45 symbols need, grouped by owner:

| Header | Declares | Source of signatures |
| --- | --- | --- |
| `mtk_shim/ged_dvfs.h` | `ged_dvfs_*`, `ged_log_buf_*`, `is_gpu_ged_log_enable` | r43p0 call sites, cross-checked with r32p1 |
| `mtk_shim/gpufreq.h` | the 15 `gpufreq_*` entry points | r43p0 call sites, cross-checked with r32p1 |
| `mtk_shim/gpu_hal.h` | the 12 `mtk_*_fp` PMU / LTR / SWPM / fence helpers | r43p0 call sites |
| `mtk_shim/sspm.h`, `mtk_shim/scmi.h` | reserve-memory and tinysys accessors | r43p0 call sites |
| `mtk_shim/aee.h` | `aee_rr_*`, `mt_irq_dump_status` | r43p0 call sites |
| `mtk_shim/qos.h` | `MTKGPUQoS_setup` | r43p0 call sites |

The rule for signatures: a prototype is taken from the source that actually calls
the symbol, and a disagreement between r43p0 and r32p1 is treated as an open
question, not averaged away. The reason is in section 5.

## 4. The 6.12 → 5.10 API layer is separate from the glue

r43p0 comes from a 6.12-era vendor tree, so its own code uses APIs this kernel
does not have. The already-observed blockers from the earlier CI run are:

- `kmap_local_page` / `kunmap_local` (5.11+; use `kmap_atomic`/`kunmap_atomic`)
- `mm_get_unmapped_area` signature (5.15+)

They are handled in a compatibility header inside KBase, guarded by
`LINUX_VERSION_CODE`, never by patching the kernel. Two hard constraints on the
build itself, both read from the device's `.config`:

- `CONFIG_CFI_CLANG=y` and `CONFIG_SHADOW_CALL_STACK=y`. CFI type hashes and the
  reserved `x18` register layout have to match the kernel build, so the module
  must be compiled with the same compiler: Android clang **r416183b** (the same
  string appears in `/proc/version`).
- `CONFIG_MODULE_SIG` is not set, so no signing step is required or expected.

The workflow enforces both: it fails loudly if `olddefconfig` drops
`CFI_CLANG`/`SHADOW_CALL_STACK`, or if `MODULE_SIG` appears.

## 5. The honest remaining risk: signatures, not symbols

Symbol presence and CRCs are now solved. Function *prototypes* are not derivable
from the binary: the glue modules were checked and carry no DWARF and no BTF, so
there is no debug information to read argument types from.

That leaves one real failure mode: a glue function whose signature changed
between the generation the device runs and the generation r43p0 was written for.
Such a mismatch compiles fine and corrupts at runtime.

Mitigations, in order:

1. Keep the MTK platform blocks off in the first build
   (`MALI_PLATFORM_NAME=devicetree`). The 45 symbols are only reachable from those
   blocks, so a plain build does not depend on any of this.
2. Enable one block at a time (`log buffer`, then `devfreq`, then `thermal`), and
   enable it only after its shim prototypes are justified from call sites.
3. Prefer the r32p1 call sites as the reference for a symbol that exists in both
   releases, because the installed glue was built for the r32p1 userspace
   generation.
4. Treat any glue API that passes a struct by pointer as a separate decision, not
   a header edit. Layouts cannot be verified from source alone on this device.

## 6. Status after this step

| Gate | Before | Now |
| --- | --- | --- |
| B3 (MTK symbols identified) | partial | **pass** — 45 symbols, each with owner module and CRC |
| B4 (import CRC match) | needs a build | **method closed**; CI asserts it on every build |
| E1 (glue source located) | partial | pass, and no longer needed for the build |
| D1/D2 (5.10 API adaptation) | open | open, with a named compat layer and a real blocker list |

## 7. Reproducing the measurements

```
# on the device, read-only
sh scripts/extract-import-crcs.sh /vendor_dlkm/lib/modules/mali_kbase_mt6789.ko
su -c 'grep -F -f glue45.txt /proc/kallsyms'

# in the repository
sh scripts/make-glue-symvers.sh \
  artifacts/kernel-abi-5.10.276-32/Module.symvers \
  artifacts/kernel-abi-5.10.276-32/glue-owners.tsv /tmp/glue.symvers
```
