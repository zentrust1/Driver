#!/system/bin/sh
# Tes Vulkan sementara: lepas kbase, muat panfrost, jalankan tes, reboot.
# Tidak menulis ke partisi sistem. Layar akan mati/diam selama tes.
# Jalankan: su -c 'sh /sdcard/Download/tes_vulkan.sh'

SRC=/sdcard/Download
DIR=/data/local/tmp/vulkan_tes
LOG=$DIR/hasil.txt
DEV=13000000.mali

if [ "$1" != "jalan" ]; then
  [ "$(id -u)" = 0 ] || { echo "Harus root (su)"; exit 1; }
  [ -f "$SRC/panvk-panfrost-tes.zip" ] || { echo "Tidak ada $SRC/panvk-panfrost-tes.zip"; exit 1; }
  [ -e /sys/bus/platform/devices/$DEV/driver ] || { echo "GPU $DEV tidak ditemukan"; exit 1; }
  rm -rf $DIR
  mkdir -p $DIR && cp "$0" $DIR/tes_vulkan.sh || exit 1
  unzip -o -q $SRC/panvk-panfrost-tes.zip -d $DIR || exit 1
  [ -f $DIR/panfrost.ko ] && [ -f $DIR/tes_vulkan ] || { echo "Isi zip tidak lengkap"; exit 1; }
  chmod 755 $DIR/tes_vulkan || exit 1
  echo "Tes mulai. HP akan reboot sendiri dalam 1-3 menit."
  echo "Kalau tidak, tahan tombol power sampai reboot."
  setsid nohup sh $DIR/tes_vulkan.sh jalan >/dev/null 2>&1 &
  echo "Setelah menyala lagi, salin hasilnya:"
  echo "su -c 'cp $DIR/hasil.txt $DIR/vulkan.txt /sdcard/Download/'"
  exit 0
fi

echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null
echo $$ > /acct/cgroup.procs 2>/dev/null

# Pengaman: paksa reboot setelah 150 detik apa pun yang terjadi
(sleep 150; sync; reboot; sleep 20; echo b > /proc/sysrq-trigger) &

catat() { echo "== $* ==" >> $LOG; sync; }
: > $LOG
catat "mulai $(date)"
dmesg -w >> $LOG 2>&1 &
sleep 3
catat "hentikan UI"
stop
sleep 10
catat "lepas kbase"
echo $DEV > "$(readlink -f /sys/bus/platform/devices/$DEV/driver)/unbind" 2>> $LOG
sleep 3
if [ -e /sys/bus/platform/devices/$DEV/driver ]; then
  catat "kbase gagal dilepas"
else
  insmod $DIR/gpu-sched.ko >> $LOG 2>&1
  insmod $DIR/panfrost.ko >> $LOG 2>&1
  sleep 8
  catat "tes vulkan"
  (cd $DIR && MESA_LOG_LEVEL=debug timeout 40 ./tes_vulkan) > $DIR/vulkan.txt 2>&1
  echo "kode keluar: $?" >> $DIR/vulkan.txt
  cat $DIR/vulkan.txt >> $LOG
  sync
fi
catat "selesai, reboot"
sleep 3
sync
reboot
