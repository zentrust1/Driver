#!/usr/bin/env bash
# Bungkus hasil build jadi modul Magisk / KernelSU (flash lewat manager di HP).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
WORK="$ROOT/work"
STAGE="$WORK/module-stage"

[ -f "$DIST/vulkan/libvulkan_panfrost.so" ] || { echo "dist/vulkan/libvulkan_panfrost.so tidak ada"; exit 1; }
# shellcheck disable=SC1091
[ -f "$WORK/build.env" ] && source "$WORK/build.env"
: "${MESA_VERSION:=unknown}"
: "${SRC_SHA:=unknown}"

VERSION="${MESA_VERSION}-${SRC_SHA}"
VERSION_CODE="${GITHUB_RUN_NUMBER:-1}"

rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$ROOT/module/." "$STAGE/"
mkdir -p "$STAGE/payload"
cp "$DIST/vulkan/libvulkan_panfrost.so" "$STAGE/payload/vulkan.so"

# Pemeriksaan sebelum dipasang sebagai vulkan.<hw>.so sistem (hanya peringatan, tidak menggagalkan build).
SO="$DIST/vulkan/libvulkan_panfrost.so"
if readelf --dyn-syms "$SO" 2>/dev/null | grep -q HAL_MODULE_INFO_SYM; then
  echo "Cek: HAL_MODULE_INFO_SYM ada (bisa dimuat sebagai HAL Vulkan Android)"
else
  echo "::warning::libvulkan_panfrost.so tidak mengekspor HAL_MODULE_INFO_SYM. Android tidak bisa memuatnya sebagai vulkan.<hw>.so; pakai lewat launcher/emulator (ICD) saja."
fi
echo "Cek: library yang dibutuhkan (NEEDED):"
readelf -d "$SO" 2>/dev/null | grep NEEDED || true

sed -i "s/^version=.*/version=${VERSION}/; s/^versionCode=.*/versionCode=${VERSION_CODE}/" "$STAGE/module.prop"

OUT="$DIST/MaliDriver_Vulkan_${VERSION}.zip"
( cd "$STAGE" && zip -qr9 "$OUT" . )
echo "Modul: $OUT"
ls -lh "$DIST"
