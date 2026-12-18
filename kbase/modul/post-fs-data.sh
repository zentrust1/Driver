#!/system/bin/sh
MOD=${0%/*}
OUT=/data/local/tmp/kbase_boot
LOG=$OUT/modul.txt
KO=$MOD/ko/mali_kbase_mt6789.ko
NAMA=mali_kbase_mt6789

# PENGAMAN 1: nonaktifkan diri dulu. Reboot berikutnya pasti kembali normal.
touch $MOD/disable && sync
[ -f $MOD/disable ] || exit 0

mkdir -p $OUT
: > $LOG
catat() { echo "$(date +%T) $*" >> $LOG; sync; }

[ -f $KO ] || { catat "modul .ko tidak ada, batal"; exit 0; }

/system/bin/dmesg -w > $OUT/dmesg.txt 2>&1 &
logcat -b all -v threadtime > $OUT/logcat.txt 2>&1 &

# PENGAMAN 2: reboot otomatis setelah 4 menit (kecuali ada file jangan_reboot)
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

catat "kernel: $(uname -r)"
catat "modul yang terkait mali/gpu:"
lsmod | grep -i -E "mali|ged|gpufreq|gpu" >> $LOG
catat "kbase bawaan: $(cat /sys/module/$NAMA/version 2>&1)"

holder=$(ls -l /proc/[0-9]*/fd 2>/dev/null | grep -c /dev/mali0)
catat "proses yang membuka mali0: $holder"
[ "$holder" = 0 ] || { catat "mali0 sedang dipakai, batal (tidak ada perubahan)"; exit 0; }

# Siapa yang masih memakai modul bawaan?
dipakai=$(awk -v n=$NAMA '$1==n {print $3, $4}' /proc/modules)
catat "pemakai $NAMA: $dipakai"

# Bukti sebelum tukar
catat "frekuensi GPU bawaan:"; cat /proc/gpufreq/gpufreq_status >> $LOG 2>&1

# Lepas kbase bawaan
DEV=13000000.mali
drv=$(readlink -f /sys/bus/platform/devices/$DEV/driver)
if [ -e "$drv" ]; then
  echo $DEV > "$drv/unbind" 2>> $LOG
  sleep 1
fi
rmmod $NAMA >> $LOG 2>&1
if grep -q "^$NAMA " /proc/modules; then
  catat "rmmod gagal; kbase bawaan tetap terpasang. Mencoba mengikat ulang."
  [ -e "$drv" ] && echo $DEV > "$drv/bind" 2>> $LOG
  exit 0
fi
catat "kbase bawaan dilepas"

# Muat r43p0
insmod $KO >> $LOG 2>&1
catat "insmod: kode $?"
i=0
while [ ! -e /dev/mali0 ] && [ $i -lt 40 ]; do sleep 0.25; i=$((i+1)); done
if [ ! -e /dev/mali0 ]; then
  catat "r43p0 gagal membuat /dev/mali0; reboot ke normal"
  sync; reboot; exit 0
fi
catat "r43p0 aktif: $(cat /sys/module/$NAMA/version 2>&1)"
chmod 666 /dev/mali0

# Rekam kondisi GPU selama boot berjalan
(
  while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done
  sleep 10
  for t in 1 2 3 4 5 6; do
    catat "gpufreq t=$t:"; cat /proc/gpufreq/gpufreq_status >> $LOG 2>&1
    grep -i -E "mali|gpu" /proc/interrupts >> $LOG 2>&1
    sleep 10
  done
  timeout 20 dumpsys SurfaceFlinger > $OUT/sf_dump.txt 2>&1
  getprop > $OUT/getprop.txt 2>&1
  catat "SELESAI (aman ditarik); reboot untuk kembali normal"
) &
catat "selesai dipasang"
