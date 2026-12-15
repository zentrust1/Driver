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
