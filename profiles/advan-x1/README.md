# Advan X1 device profile

## Known target
- Device/codename: Advan X1 / 6781
- SoC: MediaTek MT6789H (Helio G100)
- GPU: Mali-G57 MC2, Valhall v9, Job Manager
- RAM: 8 GB
- Kernel target for this project: GKI 5.10.276
- Current vendor KBase module: `/vendor_dlkm/lib/modules/mali_kbase_mt6789.ko`
- Known baseline driver family: MTK/ARM r32p1
- Related modules observed on device: `mali_mgm_mt6789.ko`, `mali_prot_alloc_mt6789.ko`

## ABI and platform cautions
- Device configuration uses CONFIG_MODVERSIONS=y.
- A vermagic release-string match is not sufficient. Compare exact build metadata, symbol CRCs, exports, imports, dependencies and relevant kernel configuration.
- MTK GPU control and platform integration may be split across KBase and companion modules.
- Record the exact ROM, boot image, vendor_dlkm image, kernel config and module hashes for every test baseline.

## Required measurements before any test flash
- Full module metadata and dependency list.
- `modinfo` output (or equivalent) for all Mali modules.
- Exported/imported symbol and CRC comparison.
- Device-node permissions and SELinux labels for Mali nodes.
- Relevant dmesg/logcat from a known-good boot.
- GPU frequency/voltage/thermal interface inventory.

Do not put personal identifiers, account tokens or private keys in this profile.
