#!/system/bin/sh
# Installer Magisk / KernelSU / APatch.
# Mencari lokasi vulkan.mali.so bawaan, lalu menimpanya lewat overlay (file asli tidak diubah).

SKIPUNZIP=0

ui_print "- Mali PanVK Vulkan (CI build)"

if [ "$(getprop ro.product.cpu.abi)" != "arm64-v8a" ]; then
  abort "! Hanya untuk arm64-v8a"
fi

HW="$(getprop ro.hardware.vulkan)"
[ -z "$HW" ] && HW="mali"
NAME="vulkan.${HW}.so"
ui_print "- Target: $NAME (ro.hardware.vulkan=$HW)"

TARGET=""
for d in /vendor/lib64/hw /vendor/lib64 /system/vendor/lib64/hw /system/vendor/lib64; do
  if [ -f "$d/$NAME" ]; then
    TARGET="$d"
    break
  fi
done

if [ -z "$TARGET" ]; then
  ui_print "! $NAME bawaan tidak ditemukan, pakai /vendor/lib64/hw"
  TARGET="/vendor/lib64/hw"
fi
ui_print "- Menimpa di: $TARGET"

# /vendor di-overlay lewat /system/vendor pada Magisk/KernelSU
case "$TARGET" in
  /vendor/*) DEST="$MODPATH/system$TARGET" ;;
  *)         DEST="$MODPATH$TARGET" ;;
esac

mkdir -p "$DEST"
cp "$MODPATH/payload/vulkan.so" "$DEST/$NAME" || abort "! Gagal menyalin driver"
rm -rf "$MODPATH/payload"

set_perm_recursive "$MODPATH/system" 0 0 0755 0644 u:object_r:vendor_file:s0
ui_print "- Selesai. Reboot untuk memakai driver baru."
ui_print "- Kalau bootloop: nonaktifkan/hapus modul lewat recovery atau mode aman."
