#!/bin/sh
# Extract the imported-symbol CRC records from a kernel module's __versions
# section.
#
# Why this exists: with CONFIG_MODVERSIONS=y, modpost writes one
# `struct modversion_info { unsigned long crc; char name[MODULE_NAME_LEN]; }`
# entry per symbol the module imports, into the `__versions` section. Those CRCs
# are the ones the module expects from the running kernel or from the companion
# modules it links against. Read them and the expected ABI stops being a guess.
#
# On arm64, `unsigned long` is 8 bytes and
# `MODULE_NAME_LEN` is `64 - sizeof(unsigned long)` = 56, so every record is
# exactly 64 bytes: 8-byte little-endian CRC followed by a NUL-terminated name.
#
# Usage: extract-import-crcs.sh <module.ko>
# Output: "<crc-hex>\t<symbol>" per line, sorted as stored in the module.
#
# Read-only: the module is only read.

set -eu

KO=${1:?usage: extract-import-crcs.sh <module.ko>}

row=$(readelf -SW "$KO" | awk '$2 == "__versions" { print $5, $6 }')
if [ -z "$row" ]; then
	echo "no __versions section in $KO (CONFIG_MODVERSIONS=n?)" >&2
	exit 1
fi

off=$((0x$(echo "$row" | cut -d' ' -f1)))
size=$((0x$(echo "$row" | cut -d' ' -f2)))

if [ "$size" -eq 0 ]; then
	echo "__versions section is empty in $KO" >&2
	exit 1
fi

if [ $((size % 64)) -ne 0 ]; then
	echo "__versions size $size is not a multiple of 64; record layout assumption is wrong" >&2
	exit 1
fi

od -An -v -tx1 -j "$off" -N "$size" "$KO" |
	tr -s ' \t\n' '\n' |
	awk '
	function hv(s,   i, c, v) {
		v = 0
		for (i = 1; i <= length(s); i++) {
			c = substr(s, i, 1)
			v = v * 16 + index("0123456789abcdef", c) - 1
		}
		return v
	}
	$1 == "" { next }
	{ n++; b[n] = $1 }
	END {
		for (i = 1; i + 63 <= n; i += 64) {
			crc = ""
			for (k = 8; k >= 1; k--)
				crc = crc b[i + k - 1]
			sub(/^0+/, "", crc)
			if (crc == "")
				crc = "0"
			name = ""
			for (k = 9; k <= 64; k++) {
				v = hv(b[i + k - 1])
				if (v == 0)
					break
				name = name sprintf("%c", v)
			}
			printf "%s\t%s\n", crc, name
		}
	}'
