#!/system/bin/sh
MOD=${0%/*}
OUT=/data/local/tmp/mesa_boot
DEV=13000000.mali
LOG=$OUT/modul.txt

# PENGAMAN 1: nonaktifkan diri dulu. Reboot berikutnya pasti kembali normal.
touch $MOD/disable && sync
[ -f $MOD/disable ] || exit 0

mkdir -p $OUT
: > $LOG
catat() { echo "$(date +%T) $*" >> $LOG; sync; }

command -v resetprop >/dev/null || { catat "resetprop tidak ada, batal"; exit 0; }
holder=$(ls -l /proc/[0-9]*/fd 2>/dev/null | grep -c /dev/mali0)
catat "proses yang membuka mali0: $holder"
[ "$holder" = 0 ] || { catat "mali0 sedang dipakai, batal"; exit 0; }

/system/bin/dmesg -w > $OUT/dmesg.txt 2>&1 &
logcat -b all -v threadtime > $OUT/logcat.txt 2>&1 &

# PENGAMAN 2: reboot otomatis setelah 4 menit
(
  i=0
  while [ $i -lt 48 ]; do sleep 5; sync; i=$((i+1)); done
  catat "boot_completed=$(getprop sys.boot_completed)"
  [ -f $OUT/jangan_reboot ] && exit 0
  catat "reboot otomatis"
  sync; reboot
  sleep 30; echo b > /proc/sysrq-trigger
) &
rm -f $OUT/jangan_reboot

# Ambil bukti tanpa perlu melihat layar (v0.6)
(
  i=0
  while [ "$(getprop sys.boot_completed)" != 1 ] && [ $i -lt 60 ]; do sleep 2; i=$((i+1)); done
  sleep 8
  gpu_irq() { grep -i -E "mali|gpu|panfrost|job|mmu" /proc/interrupts 2>/dev/null; }
  catat "IRQ GPU sebelum:"; gpu_irq >> $LOG
  timeout 20 dumpsys display 2>&1 | grep -i -E "mState=|Display Power|mScreenState|screenState" | head -5 >> $LOG
  timeout 20 dumpsys SurfaceFlinger > $OUT/sf_dump_awal.txt 2>&1
  catat "dumpsys SurfaceFlinger awal selesai"
  for t in 5 15 30; do
    sleep $t
    # layar menyala dulu (timeout layar ROM hanya 10 detik)
    timeout 10 input keyevent KEYCODE_WAKEUP >/dev/null 2>&1
    sleep 2
    timeout 20 screencap -p $OUT/layar_$t.png >> $LOG 2>&1
    catat "screencap $t detik: kode $? ukuran $(wc -c < $OUT/layar_$t.png 2>/dev/null)"
    timeout 10 dumpsys display 2>&1 | grep -i -E "mState=|mScreenState" | head -2 >> $LOG
  done
  catat "IRQ GPU sesudah:"; gpu_irq >> $LOG
  timeout 30 cmd gpu vkjson > $OUT/vkjson.txt 2>&1
  catat "vkjson: kode $? $(grep -m1 deviceName $OUT/vkjson.txt)"
  timeout 20 dumpsys SurfaceFlinger > $OUT/sf_dump.txt 2>&1
  # Cari pengaturan kompresi AFBC/FBDC di gralloc & HWC vendor
  getprop > $OUT/getprop.txt 2>&1
  find /vendor -type f \( -name "*gralloc*" -o -name "*mapper*" -o -name "*allocator*" -o -name "*composer*" -o -name "*hwcomposer*" \) > $OUT/file_gralloc_hwc.txt 2>&1
  : > $OUT/strings_fbdc.txt
  while read f; do
    echo "### $f" >> $OUT/strings_fbdc.txt
    grep -a -o -E "[A-Za-z0-9_.-]*([Ff][Bb][Dd][Cc]|[Aa][Ff][Bb][Cc]|compress)[A-Za-z0-9_.-]*" "$f" 2>/dev/null | sort -u | head -80 >> $OUT/strings_fbdc.txt
  done < $OUT/file_gralloc_hwc.txt
  catat "data gralloc/hwc terkumpul"
  catat "SELESAI SEMUA (aman ditarik)"
  # Selesai: HP reboot sendiri ke normal
  [ -f $OUT/jangan_reboot ] && { catat "jangan_reboot ada, tidak reboot"; exit 0; }
  catat "reboot otomatis sekarang"
  sleep 3
  sync; reboot
) &

# Siapkan folder egl tiruan (asli + Mesa) sebelum menyentuh GPU
for pair in lib64:lib64 lib:lib; do
  d=${pair%:*}
  R=$MOD/rt/$d
  rm -rf $R; mkdir -p $R
  cp -a /vendor/$d/egl/. $R/ || { catat "gagal menyalin /vendor/$d/egl"; exit 0; }
  cp $MOD/$d/*.so $R/ || { catat "gagal menyalin Mesa $d"; exit 0; }
  chmod 755 $R; chmod 644 $R/*.so
  chown -R root:shell $R
  chcon -R u:object_r:same_process_hal_file:s0 $R || { catat "chcon gagal"; exit 0; }
done

# Pastikan aturan SELinux modul terpasang (hilang saat reboot)
ksud sepolicy apply $MOD/sepolicy.rule >> $LOG 2>&1
catat "sepolicy: kode $?"

catat "lepas kbase"
echo $DEV > "$(readlink -f /sys/bus/platform/devices/$DEV/driver)/unbind"
sleep 1
insmod $MOD/ko/gpu-sched.ko >> $LOG 2>&1
insmod $MOD/ko/panfrost.ko >> $LOG 2>&1
i=0
while [ ! -e /dev/dri/renderD128 ] && [ $i -lt 20 ]; do sleep 0.2; i=$((i+1)); done
if [ ! -e /dev/dri/renderD128 ]; then
  catat "panfrost gagal, reboot ke normal"; sync; reboot; exit 0
fi

# Aplikasi hanya diizinkan membuka node GPU berlabel gpu_device
chcon u:object_r:device:s0 /dev/dri
chcon u:object_r:gpu_device:s0 /dev/dri/renderD128
chmod 666 /dev/dri/renderD128

mount --bind $MOD/rt/lib64 /vendor/lib64/egl || { catat "mount lib64 gagal"; reboot; exit 0; }
mount --bind $MOD/rt/lib /vendor/lib/egl || { catat "mount lib gagal"; reboot; exit 0; }

# Vulkan (v1.2): timpa file driver Vulkan vendor dengan PanVK, lewat bind mount.
# Gagal di sini tidak membatalkan tes OpenGL.
nama=$(getprop ro.hardware.vulkan)
for d in lib64 lib; do
  V=$MOD/rt/vk/$d
  rm -rf $V; mkdir -p $V
  cp $MOD/vk/$d/libvulkan_panfrost.so $V/ && chmod 644 $V/*.so && chown root:root $V/*.so \
    && chcon u:object_r:same_process_hal_file:s0 $V/*.so || { catat "vulkan $d: gagal menyiapkan"; continue; }
  dipasang=0
  for f in /vendor/$d/hw/vulkan.$nama.so /vendor/$d/hw/*/vulkan.$nama.so; do
    [ -e "$f" ] || continue
    asli=$(readlink -f "$f")
    catat "vulkan $d: $f -> $asli"
    if mount --bind $V/libvulkan_panfrost.so "$asli"; then dipasang=1; else catat "vulkan $d: mount gagal"; fi
  done
  [ $dipasang = 1 ] || { catat "vulkan $d: file vulkan.$nama.so tidak terpasang"; ls -l /vendor/$d/hw/ 2>&1 | grep -i vulkan >> $LOG; }
done

# Hanya di memori, hilang saat reboot
resetprop -n ro.hardware.egl mesa
resetprop -n ro.hwui.use_vulkan false
resetprop -n debug.hwui.renderer skiagl
resetprop -n debug.renderengine.backend skiaglthreaded
# Matikan kompresi AFBC untuk buffer layar. Hasil membongkar allocator MediaTek:
# AFBC hanya dipertahankan bila debug.mediatek.disp_decompress == 1.
# (properti ro.vendor.arm.gralloc.no_afbc_* tidak dipakai oleh allocator ini)
resetprop -n debug.mediatek.disp_decompress 0
resetprop -n vendor.debug.hwc.disp_support_decompress 0
catat "selesai dipasang: egl=$(getprop ro.hardware.egl)"
