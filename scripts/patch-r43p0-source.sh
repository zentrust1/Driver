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
#    unconditionally, so the module would link with two undefined symbols. The
#    placeholder in ci/mtk_platform_pm_stub.c supplies those two symbols for the
#    ABI-verification build and says in the kernel log that it is a placeholder.
#    It does not manage GPU power; that needs a real mt6789 platform file.
HERE=$(cd "$(dirname "$0")" && pwd)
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
