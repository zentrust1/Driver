# Panfrost untuk Advan X1 (MT6789, Mali-G57 MC2)

Eksperimen mengganti driver kernel kbase dengan Panfrost, ditambah Mesa (OpenGL ES).

**Masih percobaan, belum untuk pemakaian harian.**

Isi lama repo ada di branch `backup/sebelum-reset-2026-12-17`.

## Status
1. [x] Backport Valhall G57 ke panfrost kernel 5.10
2. [x] Glue MediaTek (listrik GPU lewat gpufreq, device tree tidak diubah): probe berhasil di HP
3. [x] Build Mesa Panfrost GLES 32 & 64-bit. Tes render dan buffer lolos di HP
4. [x] Tes boot dengan Android memakai Panfrost (modul 1.1): layar normal, SurfaceFlinger memakai Mesa
5. [x] Vulkan (PanVK v9) di atas panfrost: tes Termux lolos (isi buffer, compute, segitiga)
6. [ ] Uji performa game, lalu versi permanen
- Modul 1.2 memasang PanVK sebagai driver Vulkan Android: belum diuji di HP.

## Kbase r43p0 (`kbase/`)
Backport kbase r43p0 (UAPI 11.38, sama dengan bawaan) dengan platform MT6789 asli dan DVFS MTK. Lolos build dan cek CRC. Modul sekali jalan `modul-kbase-r43p0` menukar kbase bawaan saat boot. Belum diuji di HP.

## Modul tes (`modul/`)
Dirakit oleh workflow **Build Mesa Panfrost GLES**, artifact `modul-panfrost-tes`.
Berlaku untuk satu kali boot: menonaktifkan diri sendiri, lalu HP reboot ke normal.

Versi 1.1:
- mengumpulkan bukti otomatis (screenshot, IRQ GPU, dumpsys) ke `/data/local/tmp/mesa_boot`
- mematikan AFBC untuk buffer layar (`debug.mediatek.disp_decompress=0`)
- izin SELinux tambahan untuk `vendor_file` dan SurfaceFlinger

Untuk mencegah reboot otomatis: buat file `/data/local/tmp/mesa_boot/jangan_reboot` saat tes berjalan.

## Catatan
- Patch kernel diambil dari driver panfrost Linux 6.1, disederhanakan (workaround GPU r0p0 belum ikut).
- Kernel: `zentrust1/Gki-yozora`, branch `sublevel-276`.
- Jangan unggah library ROM, log, `getprop.txt`, atau screenshot HP ke repo publik ini.
