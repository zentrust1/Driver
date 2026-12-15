#!/bin/sh
#
# Compares a module's undefined symbols against a kernel Module.symvers and
# prints which imports are satisfied by vmlinux and which must come from
# companion modules.
#
# Read-only: it only reads the two inputs and writes to a temporary file.
#
# Usage:
#   scripts/check-symbols.sh Module.symvers mali_kbase_mt6789.ko
#
# Environment:
#   READELF    command to use instead of `readelf`
#   SYMS_FILE  reuse a previously captured `readelf -sW` dump instead of
#              running readelf (useful on a phone with no binutils)
#
# On a device without local binutils the script falls back to
# `su -c "readelf -sW <module>"`, which still only reads the file.

set -u

SYMVERS="${1:-}"
MODULE="${2:-}"

if [ -z "$SYMVERS" ] || { [ -z "$MODULE" ] && [ -z "${SYMS_FILE:-}" ]; }; then
	printf 'usage: %s Module.symvers <module.ko>\n' "$0" >&2
	printf '       SYMS_FILE=symbols.txt %s Module.symvers\n' "$0" >&2
	exit 2
fi

if [ ! -r "$SYMVERS" ]; then
	printf 'cannot read %s\n' "$SYMVERS" >&2
	exit 2
fi

TMPDIR_T="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "$TMPDIR_T/symcheck.XXXXXX" 2>/dev/null || mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM

RE="${READELF:-readelf}"

capture() {
	if [ -n "${SYMS_FILE:-}" ]; then
		cat "$SYMS_FILE"
		return
	fi
	if command -v "$RE" >/dev/null 2>&1; then
		"$RE" -sW "$MODULE"
		return
	fi
	if command -v su >/dev/null 2>&1; then
		su -c "$RE -sW '$MODULE'"
		return
	fi
	printf 'no %s available and no su fallback; set SYMS_FILE\n' "$RE" >&2
	exit 1
}

capture >"$WORK/syms" || exit 1

awk '$7=="UND" && $8!="" {print $8}' "$WORK/syms" | sort -u >"$WORK/und"
awk '{print $2}' "$SYMVERS" | sort -u >"$WORK/kernel"
comm -12 "$WORK/und" "$WORK/kernel" >"$WORK/ok"
comm -23 "$WORK/und" "$WORK/kernel" >"$WORK/missing"
awk '$8 ~ /^__crc_/ {c++} END {print c+0}' "$WORK/syms" >"$WORK/crc_exports"

und=$(wc -l <"$WORK/und" | tr -d ' ')
ok=$(wc -l <"$WORK/ok" | tr -d ' ')
missing=$(wc -l <"$WORK/missing" | tr -d ' ')
exports=$(cat "$WORK/crc_exports")

printf 'module:                 %s\n' "${MODULE:-$SYMS_FILE}"
printf 'symbol table:           %s\n' "$SYMVERS"
printf 'undefined symbols:      %s\n' "$und"
printf 'resolved from vmlinux:  %s\n' "$ok"
printf 'need companion modules: %s\n' "$missing"
printf 'exported CRCs:          %s\n' "$exports"

if [ "$missing" -gt 0 ]; then
	printf '\nimports not satisfied by vmlinux:\n'
	sed 's/^/  /' "$WORK/missing"
	printf '\nEvery name above must be provided by a companion module with a matching CRC.\n'
fi
