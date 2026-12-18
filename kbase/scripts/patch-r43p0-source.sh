#!/bin/sh
# Apply the minimal, documented source edits needed to build the vendor DDK on
# this 5.10.276 tree.
#
# The vendor tree is not modified in place on the device or in the repository.
# CI applies these edits to a throwaway clone, so every change is visible here,
# reviewable, and re-applied identically on each build. Each edit states why it
# exists; if a pattern stops matching, the build fails instead of silently
# building something different.
#
# Usage: patch-r43p0-source.sh <midgard source dir>

set -eu

SRC=${1:?usage: patch-r43p0-source.sh <midgard source dir>}

# 1. mali_kbase_dummy_job_wa.c defines a static function named in_range().
#    5.10.276 backported in_range() as a function-like macro in
#    include/linux/minmax.h, so the 4-argument definition is expanded as a
#    3-argument macro and the file stops compiling. Renaming the local helper is
#    the narrowest fix: it does not change behaviour and does not touch the
#    kernel's macro.
f="$SRC/mali_kbase_dummy_job_wa.c"
if grep -qE '(^|[^A-Za-z0-9_])in_range\(' "$f"; then
	sed -i 's/\bin_range(/dummy_job_wa_in_range(/g' "$f"
	echo "patched: renamed in_range() in mali_kbase_dummy_job_wa.c"
elif grep -q 'dummy_job_wa_in_range(' "$f"; then
	echo "already patched: mali_kbase_dummy_job_wa.c"
else
	echo "ERROR: no in_range() call found in $f; the DDK changed, review this patch" >&2
	exit 1
fi

echo "source patches applied to $SRC"

# 2. platform/mt6789 does not exist in the r43p0 snapshot, but
#    mtk_platform_common.c calls mtk_platform_pm_init()/mtk_platform_pm_term()
#    unconditionally, so the module would link with two undefined symbols.
#
#    Two modes, selected by the second argument:
#
#      stub (default) - install ci/mtk_platform_pm_stub.c, which only supplies
#        those two symbols for the ABI-verification build and says in the kernel
#        log that it is a placeholder. It does not manage GPU power.
#
#      mt6789 - install ci/mt6789/, the real platform file: GPU power through
#        gpufreq_power_control()/gpufreq_power_ctrl_enable(), plus the
#        kbase_get_platform_config() and pm_callbacks the DDK expects. This is
#        what the DDK's LD2.0 branch needs in order to name the module
#        mali_kbase_mt6789.
HERE=$(cd "$(dirname "$0")" && pwd)
MODE=${2:-stub}

if [ "$MODE" = "mt6789" ]; then
	PLATSRC="$HERE/../ci/mt6789"
	DEST="$SRC/platform/mt6789"
	FILES="Kbuild mali_kbase_config_mt6789.c mali_kbase_config_platform.h"

	for f in $FILES; do
		[ -f "$PLATSRC/$f" ] || {
			echo "ERROR: missing $PLATSRC/$f" >&2
			exit 1
		}
	done

	mkdir -p "$DEST"
	for f in $FILES; do
		cp "$PLATSRC/$f" "$DEST/$f"
	done

	for f in $FILES; do
		[ -f "$DEST/$f" ] || {
			echo "ERROR: $DEST/$f was not installed" >&2
			exit 1
		}
	done

	echo "patched: installed platform/mt6789 ($FILES)"
	echo "source patches applied to $SRC"
	exit 0
fi

STUB="$HERE/../ci/mtk_platform_pm_stub.c"
[ -f "$STUB" ] || { echo "ERROR: missing $STUB" >&2; exit 1; }

PMDIR="$SRC/platform/mtk_platform_common"
[ -d "$PMDIR" ] || { echo "ERROR: missing $PMDIR" >&2; exit 1; }

cp "$STUB" "$PMDIR/mtk_platform_pm_stub.c"

k="$PMDIR/Kbuild"
grep -q 'mtk_platform_pm_stub.o' "$k" || \
	printf 'mali_kbase-y += $(curr)/mtk_platform_pm_stub.o\n' >> "$k"
grep -q 'mtk_platform_pm_stub.o' "$k" || {
	echo "ERROR: could not register the stub in $k" >&2
	exit 1
}
echo "patched: added mtk_platform_pm_stub.c to platform/mtk_platform_common"

echo "source patches applied to $SRC"
