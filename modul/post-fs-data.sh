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

# Hanya di memori, hilang saat reboot
resetprop -n ro.hardware.egl mesa
resetprop -n ro.hwui.use_vulkan false
resetprop -n debug.hwui.renderer skiagl
resetprop -n debug.renderengine.backend skiaglthreaded
catat "selesai dipasang: egl=$(getprop ro.hardware.egl)"
