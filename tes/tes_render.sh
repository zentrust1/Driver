#!/system/bin/sh
# Tes render sementara: lepas kbase, muat panfrost, gambar lewat Mesa, reboot.
# Tidak menulis ke partisi sistem. Layar akan mati/diam selama tes.
# Jalankan: su -c 'sh /sdcard/Download/tes_render.sh'

SRC=/sdcard/Download
DIR=/data/local/tmp/render_tes
# /sdcard ikut mati saat UI dihentikan, jadi log disimpan di /data
LOG=$DIR/hasil.txt
DEV=13000000.mali

if [ "$1" != "jalan" ]; then
  [ "$(id -u)" = 0 ] || { echo "Harus root (su)"; exit 1; }
  for f in panfrost-modul.zip mesa-panfrost-gles.zip; do
    [ -f "$SRC/$f" ] || { echo "Tidak ada $SRC/$f"; exit 1; }
  done
  [ -e /sys/bus/platform/devices/$DEV/driver ] || { echo "GPU $DEV tidak ditemukan"; exit 1; }
  rm -rf $DIR
  mkdir -p $DIR/mesa && cp "$0" $DIR/ || exit 1
  unzip -o -q $SRC/panfrost-modul.zip -d $DIR || exit 1
  unzip -o -q $SRC/mesa-panfrost-gles.zip -d $DIR/mesa || exit 1
  [ -f $DIR/panfrost.ko ] && [ -f $DIR/mesa/tes_render ] || { echo "Isi zip tidak lengkap"; exit 1; }
  chmod 755 $DIR/mesa/tes_render $DIR/mesa/tes_buffer || exit 1
  echo "Tes mulai. HP akan reboot sendiri dalam 1-3 menit."
  echo "Kalau tidak, tahan tombol power sampai reboot."
  setsid nohup sh $DIR/$(basename "$0") jalan >/dev/null 2>&1 &
  echo "Setelah menyala lagi, salin hasilnya:"
  echo "su -c 'cp $DIR/hasil.txt $DIR/render.txt /sdcard/Download/'"
  exit 0
fi

# Keluar dari cgroup Termux supaya tidak ikut mati saat UI dihentikan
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
catat "proses yang masih membuka mali0"
ls -l /proc/[0-9]*/fd 2>/dev/null | grep -c /dev/mali0 >> $LOG

catat "lepas kbase"
echo $DEV > "$(readlink -f /sys/bus/platform/devices/$DEV/driver)/unbind" 2>> $LOG
sleep 3
if [ -e /sys/bus/platform/devices/$DEV/driver ]; then
  catat "kbase gagal dilepas"
else
  catat "muat gpu-sched"
  insmod $DIR/gpu-sched.ko >> $LOG 2>&1
  catat "muat panfrost"
  insmod $DIR/panfrost.ko >> $LOG 2>&1
  sleep 8
  catat "hasil"
  ls -l /sys/bus/platform/devices/$DEV/driver /dev/dri >> $LOG 2>&1
  catat "tes render"
  (cd $DIR/mesa && LD_LIBRARY_PATH=$DIR/mesa EGL_LOG_LEVEL=debug timeout 30 ./tes_render) > $DIR/render.txt 2>&1
  echo "kode keluar: $?" >> $DIR/render.txt
  echo "===== tes buffer gralloc =====" >> $DIR/render.txt
  (cd $DIR/mesa && LD_LIBRARY_PATH=$DIR/mesa EGL_LOG_LEVEL=debug MESA_LOG_LEVEL=debug timeout 30 ./tes_buffer) >> $DIR/render.txt 2>&1
  echo "kode keluar: $?" >> $DIR/render.txt
  cat $DIR/render.txt >> $LOG
  sync
fi

catat "selesai, reboot"
sleep 3
sync
reboot
