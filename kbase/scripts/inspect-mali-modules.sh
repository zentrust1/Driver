#!/system/bin/sh
#
# Read-only inventory of the Mali KBase stack on an Advan X1 (MT6789H).
#
# Everything here only reads: module metadata, dependency lists, hashes,
# symbols and the current dmesg. It never writes to /vendor, /vendor_dlkm or
# /system, never inserts or removes a module, and never changes GPU state.
#
# Usage:
#   adb shell sh inspect-mali-modules.sh            # from a PC
#   sh inspect-mali-modules.sh > mali-inventory.txt # locally
#
# Most files under /vendor_dlkm are root-only. Run with root (or adb root) for
# the metadata and hash sections; without root those sections report
# "root required" instead of failing.
#
# Environment overrides:
#   MODULE_DIRS  space separated candidate directories
#   MODULES      space separated module file names
#
# Output is plain text. Review it for personal identifiers before publishing.

set -u

MODULE_DIRS="${MODULE_DIRS:-/vendor_dlkm/lib/modules /vendor/lib/modules}"
MODULES="${MODULES:-mali_kbase_mt6789.ko mali_mgm_mt6789.ko mali_prot_alloc_mt6789.ko}"

ROOT=""
if [ "$(id -u)" != "0" ]; then
	if command -v su >/dev/null 2>&1 && su -c true >/dev/null 2>&1; then
		ROOT="su -c"
	fi
fi

is_root() { [ "$(id -u)" = "0" ]; }
say() { printf '\n===== %s =====\n' "$1"; }
# Looks for a tool in the local PATH or in the device shell reached through su.
have() {
	command -v "$1" >/dev/null 2>&1 && return 0
	as_root "command -v $1" >/dev/null 2>&1
}

as_root() {
	if is_root; then "$@"
	elif [ -n "$ROOT" ]; then $ROOT "$*"
	else return 1
	fi
}

# Prints file contents, escalating to root only when the shell cannot read it.
read_file() {
	if [ -r "$1" ]; then cat "$1"; else as_root "cat '$1'"; fi
}

exists() {
	[ -f "$1" ] && return 0
	as_root "test -f '$1'" >/dev/null 2>&1
}

say "environment"
uname -a
printf 'shell uid: %s\n' "$(id -u)"
if is_root; then printf 'elevation: already root\n'
elif [ -n "$ROOT" ]; then printf 'elevation: available via su\n'
else printf 'elevation: none, metadata sections will be limited\n'
fi

if have getprop; then
	printf 'build id:       %s\n' "$(getprop ro.build.id 2>/dev/null)"
	printf 'kernel release: %s\n' "$(getprop ro.kernel.version 2>/dev/null)"
	printf 'selinux:        %s\n' "$(getprop ro.boot.selinux 2>/dev/null)"
fi

say "kernel release and module configuration"
printf 'release: %s\n' "$(uname -r)"

cfg=""
for candidate in /proc/config.gz; do
	[ -e "$candidate" ] && cfg="$candidate"
done
if [ -n "$cfg" ]; then
	printf 'config source: %s\n' "$cfg"
	read_file "$cfg" 2>/dev/null | zcat 2>/dev/null |
		grep -E 'CONFIG_MODVERSIONS|CONFIG_MODULE_SIG|CONFIG_MODULE_FORCE_LOAD|CONFIG_MTK_GPU_SUPPORT|CONFIG_MALI' |
		sed 's/^/  /'
else
	printf 'kernel config not exposed on this build\n'
fi

say "loaded modules"
modlist=""
if have lsmod; then
	modlist="$(as_root "lsmod" 2>/dev/null)"
elif [ -r /proc/modules ]; then
	modlist="$(awk '{printf "%-24s %8s %s\n", $1, $2, $3}' /proc/modules)"
fi
if [ -n "$modlist" ]; then
	printf '%s\n' "$modlist" | grep -Ei 'Module|mali|ged|gpufreq' ||
		printf 'no mali related module listed\n'
else
	printf 'module list unavailable\n'
fi

for mod in $MODULES; do
	path=""
	for dir in $MODULE_DIRS; do
		if exists "$dir/$mod"; then path="$dir/$mod"; break; fi
	done

	say "module: $mod"

	if [ -z "$path" ]; then
		printf 'not found in:%s\n' "$MODULE_DIRS"
		continue
	fi

	printf 'path: %s\n' "$path"

	if ! read_file "$path" >/dev/null 2>&1; then
		printf 'root required to read this module; re-run with su for size, hash, modinfo and symbols\n'
		continue
	fi

	printf 'size:   %s bytes\n' "$(read_file "$path" | wc -c | tr -d ' ')"
	if have sha256sum; then
		printf 'sha256: %s\n' "$(read_file "$path" | sha256sum | cut -d' ' -f1)"
	fi

	if have modinfo; then
		as_root "modinfo '$path'" 2>/dev/null |
			grep -E '^(vermagic|srcversion|name|license|depends|retpoline|intree|sig_id|signer|sig_key|sig_hashalgo):' |
			sed 's/^/  /'
	fi

	if have readelf; then
		printf '  undefined symbols total:     %s\n' \
			"$(as_root "readelf -sW '$path'" 2>/dev/null | awk '$7=="UND" && $8!="" {c++} END{print c+0}')"
		printf '  undefined mtk/ged/mali/etc:  %s\n' \
			"$(as_root "readelf -sW '$path'" 2>/dev/null | awk '$7=="UND" && $8!="" {print $8}' | grep -Ec 'mtk|ged|gpufreq|mali|iommu|dma_|ion|trusted|devfreq')"
	fi
done

say "module dependency order"
dep=""
for dir in $MODULE_DIRS; do
	exists "$dir/modules.dep" && dep="$dir/modules.dep"
done
if [ -n "$dep" ] && read_file "$dep" >/dev/null 2>&1; then
	printf '%s:\n' "$dep"
	read_file "$dep" | grep -E 'mali' | sed 's/^/  /'
else
	printf 'modules.dep not readable\n'
fi

say "device nodes and permissions"
ls -lZ /dev/mali0 2>/dev/null || printf '/dev/mali0 not visible\n'

say "recent GPU related kernel log"
as_root "dmesg" 2>/dev/null | grep -iE 'mali|kbase|gpufreq|ged' | tail -n 40 ||
	printf 'dmesg unavailable (root required)\n'

say "done"
printf 'Read-only inventory complete. No module was loaded, unloaded or modified.\n'
