#!/bin/sh
# Build a Module.symvers fragment for the MTK companion modules from CRCs that
# were recorded by the device's own KBase module.
#
# Why this is not guesswork: `artifacts/kernel-abi-5.10.276-32/import-crcs.txt`
# is extracted from the `__versions` section of the stock (working)
# `mali_kbase_mt6789.ko`. For every one of the 341 symbols that also appear in
# the device's `Module.symvers`, the recorded CRC matches exactly. The 45 that do
# not appear there are the MTK glue symbols, so their recorded CRCs are the CRCs
# the loaded glue modules actually export.
#
# Appending this fragment to the kernel's `Module.symvers` lets modpost resolve
# those 45 names and write the correct expected CRCs into the new module, instead
# of failing with "undefined!" or, worse, being forced in with
# CONFIG_MODULE_FORCE_LOAD.
#
# Usage: make-glue-symvers.sh <Module.symvers> <glue-owners.tsv> [output]
#
# The output is a normal Module.symvers fragment: CRC, symbol, module, export
# type, namespace. Export type is recorded as EXPORT_SYMBOL because the real type
# is not visible in the module that imports the symbol; Mali KBase is GPL/MIT
# dual-licensed, so this cannot launder a GPL-only dependency.

set -eu

SYMVERS=${1:?usage: make-glue-symvers.sh <Module.symvers> <glue-owners.tsv> [output]}
OWNERS=${2:?usage: make-glue-symvers.sh <Module.symvers> <glue-owners.tsv> [output]}
OUT=${3:-glue.symvers}

[ -r "$SYMVERS" ] || { echo "cannot read $SYMVERS" >&2; exit 1; }
[ -r "$OWNERS" ] || { echo "cannot read $OWNERS" >&2; exit 1; }

TMPDIR=${TMPDIR:-${TMP:-/tmp}}

awk -F'\t' -v out="$OUT" '
	FNR == NR {
		if ($0 ~ /^#/ || NF < 2)
			next
		c = $1
		sub(/^0x/, "", c)
		sub(/^0+/, "", c)
		if (c == "")
			c = "0"
		have[$2] = c
		next
	}
	$0 ~ /^#/ || NF < 3 { next }
	{
		name = $1
		crc = $2
		mod = $3
		if (crc == "") {
			printf "ERROR: no CRC recorded for %s\n", name > "/dev/stderr"
			bad++
			next
		}
		if (name in have) {
			if (have[name] == crc) {
				same++
				next
			}
			printf "WARN: %s CRC differs between kernel (%s) and recorded module (%s); keeping the kernel value\n", name, have[name], crc > "/dev/stderr"
			drift++
			next
		}
		printf "0x%s\t%s\t%s\t%s\t\n", crc, name, mod, "EXPORT_SYMBOL"
		written++
	}
	END {
		if (bad)
			exit 1
		printf "%d glue symbol(s) written to %s; %d already provided by the kernel; %d drifted\n",
			written, out, same, drift > "/dev/stderr"
	}' "$SYMVERS" "$OWNERS" > "$OUT"
