#!/bin/sh
# Compare the prototypes the headers declare against what the device really exports.
#
# Why: a "CRC matches" result from modpost is circular. For the 45 MTK glue symbols
# modpost copies the CRC FROM the device's Module.symvers (glue.symvers), so it can
# only say the name exists. A CRC is a hash of the declaration (return type, argument
# types, struct layouts reachable from them). If we compute the CRC from the 6.12-era
# header declaration ourselves with the kernel's own genksyms and it equals the CRC
# the stock 5.10 glue module exports, the prototype is identical, struct layouts
# included. If it differs, the header differs from the binary the device runs.
#
# Method: one tiny out-of-tree module per symbol that includes the declaring header
# and does EXPORT_SYMBOL(symbol); kbuild runs genksyms and modpost writes the CRC.
#
# Usage: check-glue-prototypes.sh <kernel-src> <kernel-out> <glue-owners.tsv> <workdir> <header-root>... 
# Result lines: MATCH / DIFF / NODECL / NOCOMPILE <symbol> ...
set -u
KSRC=$(cd "$1" && pwd); KOUT=$(cd "$2" && pwd); OWNERS=$(cd "$(dirname "$3")" && pwd)/$(basename "$3"); WORK=$4; shift 4
mkdir -p "$WORK"; WORK=$(cd "$WORK" && pwd); rm -rf "$WORK/p"; mkdir "$WORK/p"
cd "$WORK/p"
: > Kbuild; : > map.tsv
n=0
grep -v '^#' "$OWNERS" | while IFS="$(printf '\t')" read -r sym crc owner; do
	[ -n "$sym" ] || continue
	hdr=""
	for root in "$@"; do
		hdr=$(grep -rlE --include='*.h' "(^|[^A-Za-z0-9_])$sym[[:space:]]*(\\(|\\)[[:space:]]*\\()|\\(\\*[[:space:]]*$sym[[:space:]]*\\)" "$root" 2>/dev/null | grep -v -E '/v1/|/mt6[0-9]{3}/' | sort | head -1)
		[ -n "$hdr" ] && break
	done
	if [ -z "$hdr" ]; then echo "NODECL	$sym	$owner" >> result.tsv; continue; fi
	n=$((n+1)); m="probe_$n"
	printf '#include <linux/module.h>\n#include "%s"\nEXPORT_SYMBOL(%s);\nMODULE_LICENSE("GPL");\n' "$hdr" "$sym" > "$m.c"
	echo "obj-m += $m.o" >> Kbuild
	printf '%s\t%s\t%s\t%s\t%s\n' "$m" "$sym" "$crc" "$owner" "$hdr" >> map.tsv
done
# include dirs: every directory that holds a declaring header, plus its parents' include/ dirs
INC=""
for d in $(cut -f5 map.tsv | xargs -n1 dirname | sort -u); do INC="$INC -I$d -I$d/.. -I$d/../include"; done
for root in "$@"; do INC="$INC -I$root/include"; done
for root in "$@"; do for d in $(find "$root" -type d -name include 2>/dev/null | head -80); do INC="$INC -I$d"; done; done
echo "ccflags-y += $INC" >> Kbuild
try=0
while [ $try -lt 8 ]; do
	try=$((try+1))
	make -C "$KSRC" -k ARCH=arm64 LLVM=1 LLVM_IAS=1 O="$KOUT" M="$WORK/p" \
		KBUILD_MODPOST_WARN=1 KCFLAGS="-Wno-error" modules > build.log 2>&1
	[ -f Module.symvers ] && break
	# one broken probe stops modpost for all: drop it, record it, retry
	bad=$(grep -oE 'probe_[0-9]+\.o\] Error' build.log | sed 's/\.o.*//' | sort -u)
	[ -n "$bad" ] || break
	for b in $bad; do
		awk -F'\t' -v m="$b" '$1==m{print "NOCOMPILE\t" $2 "\t" $4 "\t" $5}' map.tsv >> result.tsv
		grep -v -w "$b" map.tsv > map.new; mv map.new map.tsv
		sed -i "/obj-m += $b.o/d" Kbuild
		echo "-- probe $b gagal kompilasi:"; grep -E "error:" build.log | head -3 | sed -E "s#$WORK/p/##"
	done
done
echo "== galat kompilasi probe =="; grep -E "error:|\*\*\*|No such file|undefined" build.log | sed -E "s#$WORK/p/##" | sort | uniq -c | sort -rn | head -40
ls Module.symvers 2>&1; wc -l Module.symvers map.tsv 2>&1
awk -F'\t' '
	FILENAME ~ /Module.symvers/ { c=$1; sub(/^0x0*/,"",c); got[$2]=c; next }
	{ m=$1; s=$2; want=$3; sub(/^0x0*/,"",want);
	  if (!(s in got)) print "NOCOMPILE\t" s "\t" $4 "\t" $5;
	  else if (got[s]==want) print "MATCH\t" s "\t" got[s];
	  else print "DIFF\t" s "\theader=" got[s] "\tdevice=" want "\t" $4 "\t" $5 }
' Module.symvers map.tsv >> result.tsv 2>/dev/null
sort result.tsv | tee "$WORK/glue-proto-result.tsv"
echo "---"; cut -f1 "$WORK/glue-proto-result.tsv" | sort | uniq -c
