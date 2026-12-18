# Kernel ABI artifacts: 5.10.276-Yozora-KernelSU-Next

Build artifacts captured from the device's kernel build, supplied as
`kernel-abi-5.10.276-32.zip` on 2026-12-16.

| File | Contents |
| --- | --- |
| `Module.symvers` | 14,696 exported symbols with CRCs, from the kernel build |
| `.config` | exact kernel configuration used for that build |
| `include/config/kernel.release` | `5.10.276-Yozora-KernelSU-Next` |
| `import-crcs.txt` | 386 imported-symbol CRCs read from the stock module's `__versions` |
| `glue-owners.tsv` | the 45 MTK glue imports: symbol, CRC, owning loaded module |

Integrity: see `SHA256SUMS` (`.config`, `Module.symvers`, `kernel.release`).

`import-crcs.txt` and `glue-owners.tsv` are not kernel build output. They are
read-only extracts from the working `mali_kbase_mt6789.ko` on the device, made
with `scripts/extract-import-crcs.sh` and `/proc/kallsyms`. They are kept here
because they are the input to `scripts/make-glue-symvers.sh`, which is what makes
the 45 MTK imports resolvable with their real CRCs instead of guessed ones. See
`docs/kbase-glue-bridge.md`.

## Why these files are here

Without `Module.symvers`, any statement about symbol compatibility is a guess.
With it, the import surface of a module can be checked mechanically. The first
use is recorded in `docs/mtk-interface-contract.md`: the live
`mali_kbase_mt6789.ko` has 385 undefined symbols, of which 340 resolve from this
table and 45 must come from MTK companion modules.

## Verification performed on import

- `include/config/kernel.release` is exactly `5.10.276-Yozora-KernelSU-Next`,
  identical to the running kernel's `/proc/version`. This ties the symbol table
  to the live kernel rather than to a similar-looking build.
- `.config` records `CONFIG_MODVERSIONS=y` and no `CONFIG_MODULE_SIG`, which
  explains both why CRCs are authoritative and why unsigned external modules
  load at all.
- `.config` contains no `CONFIG_MALI*` and no `CONFIG_MTK_GPU*` entries, so
  Mali is confirmed to be entirely modular on this kernel.

## What these files do not prove

- They do not prove that a candidate r43p0 build will match. Only `modpost`
  against these files can show that.
- They do not replace the missing platform glue source. The 45 MTK symbols must
  still be provided by real companion modules or a reviewed replacement.
- `CONFIG_MODULE_FORCE_LOAD=y` being present is not permission to use it. A
  forced load converts an ABI failure into an unstable system.
