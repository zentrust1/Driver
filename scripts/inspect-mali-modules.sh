#!/system/bin/sh
#
# Read-only inventory of the Mali KBase stack on an Advan X1 (MT6789H).
#
# Everything here only reads: module metadata, dependency lists, hashes,
# exported/imported symbols and the current dmesg. It never writes to
# /vendor, /vendor_dlkm or /system, never inserts or removes a module, and
# never changes GPU state.
#
# Usage:
#   adb shell sh inspect-mali-modules.sh            # from a PC
#   sh inspect-mali-modules.sh > mali-inventory.txt # locally, as root
#
# Output is plain text so it can be pasted into a profile file or attached to
# an issue. Review it for personal identifiers before publishing.

set -u

MOD_DIR="${MOD_DIR:-/vendor_dlkm/lib/modules}"
MODULES="${MODULES:-mali_kbase_mt6789.ko mali_mgm_mt6789.ko mali_prot_alloc_mt6789.ko}"

say() { printf '\n===== %s =====\n' "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }
as_root() {
	if [ "$(id -u)" = "0" ]; then "$@"
	elif have su; then su -c "$*"
	else return 1
	fi
}

say "environment"
uname -a

if have getprop; then
	printf 'build fingerprint: %s\n' "$(getprop ro.build.fingerprint 2>/dev/null)"
	printf 'build id:          %s\n' "$(getprop ro.build.id 2>/dev/null)"
	printf 'kernel release:    %s\n' "$(getprop ro.kernel.version 2>/dev/null)"
fi

say "kernel release and module signing"
printf 'release:   %s\n' "$(uname -r)"
if [ -r /proc/config.gz ]; then
	printf 'config:    /proc/config.gz present\n'
	as_root "zcat /proc/config.gz" 2>/dev/null |
		grep -E 'CONFIG_MODVERSIONS|CONFIG_MODULE_SIG|CONFIG_MODULE_FORCE_LOAD|CONFIG_MTK_GPU_SUPPORT|CONFIG_MALI' |
		sed 's/^/  /'
else
	printf 'config:    /proc/config.gz not readable (run as root for CONFIG_* details)\n'
fi

say "loaded modules"
as_root "lsmod" 2>/dev/null | grep -E 'mali|ged|gpufreq|Module' || printf 'lsmod unavailable\n'

for mod in $MODULES; do
	path="$MOD_DIR/$mod"
	say "module: $mod"

	if [ ! -f "$path" ]; then
		printf 'not found at %s\n' "$path"
		continue
	fi

	printf 'path:   %s\n' "$path"
	printf 'size:   %s bytes\n' "$(wc -c <"$path" 2>/dev/null | tr -d ' ')"
	if have sha256sum; then
		printf 'sha256: %s\n' "$(sha256sum "$path" | cut -d' ' -f1)"
	fi

	if have modinfo; then
		modinfo "$path" 2>/dev/null |
			grep -E '^(vermagic|srcversion|name|license|depends|retpoline|intree|sig_id|signer|sig_key|sig_hashalgo):' |
			sed 's/^/  /'
	fi

	if have readelf; then
		printf '  undef symbols for: '
		readelf -sW "$path" 2>/dev/null | awk '$7=="UND" && $8!="" {print $8}' | sort -u |
			grep -E 'mtk|ged|gpufreq|mali|iommu|dma_|ion|trusted|device_pm|devfreq' | wc -l
		printf '  defined exported symbols: '
		readelf -sW "$path" 2>/dev/null | awk '$7!="UND" && $5=="GLOBAL" {print $8}' | sort -u | wc -l
	fi
done

say "module dependency order (if depmod data is available)"
for f in /vendor/lib/modules/modules.dep /vendor_dlkm/lib/modules/modules.dep; do
	[ -f "$f" ] || continue
	printf '%s:\n' "$f"
	grep -E 'mali' "$f" | sed 's/^/  /'
done

say "device nodes"
ls -lZ /dev/mali0 2>/dev/null || printf '/dev/mali0 not visible\n'
if have getprop; then
	printf 'selinux: %s\n' "$(getprop ro.boot.selinux 2>/dev/null)"
fi

say "recent GPU related kernel log"
as_root "dmesg" 2>/dev/null | grep -iE 'mali|kbase|gpufreq|ged' | tail -n 40 ||
	printf 'dmesg unavailable (root required)\n'

say "done"
printf 'Read-only inventory complete. No module was loaded, unloaded or modified.\n'
