# Ganti kbase ke Panfrost (Mali-G57, MT6789)

Panduan ini menjelaskan apa yang harus diubah supaya GPU Mali dijalankan oleh driver DRM **Panfrost** milik Linux, bukan driver vendor **kbase** (`mali_kbase_mt6789`).

> **Peringatan jujur:** ini bukan sekadar ganti kernel. Di Android ROM vendor, mengganti kbase berarti mengganti seluruh jalur grafis. Untuk Advan X1 (MT6789, satu HP, tanpa PC) peluang berhasil kecil dan risiko bootloop besar. Baca bagian "Kenapa sulit" sebelum mencoba.

## Apa yang berubah

| | kbase (sekarang) | Panfrost |
| --- | --- | --- |
| Kernel | modul vendor `mali_kbase` | `CONFIG_DRM_PANFROST` (DRM mainline) |
| Node device | `/dev/mali0` | `/dev/dri/renderD128` |
| Userspace Vulkan | PanVK fork kbase (FristOneRR) | PanVK upstream (dukungan Valhall v9 tergantung versi Mesa) |
| Userspace OpenGL | tidak ada native (hanya Zink) | Mesa Panfrost gallium: OpenGL ES native |
| Buffer grafis | gralloc vendor Arm | butuh gralloc/minigbm berbasis DRM |

## Langkah di kernel

1. Di defconfig kernel (repo kernel GKI-mu), matikan kbase dan nyalakan DRM Panfrost:
   ```
   # CONFIG_MALI_MIDGARD is not set        (nama opsi kbase bisa berbeda, cari "MALI" di menuconfig)
   CONFIG_DRM=y
   CONFIG_DRM_PANFROST=y
   CONFIG_DRM_GEM_SHMEM_HELPER=y
   CONFIG_DRM_SCHED=y
   CONFIG_PM_DEVFREQ=y
   ```
   Di GKI, driver GPU harus berupa modul vendor atau `=y` lewat kernel sendiri. Pastikan `CONFIG_DRM_*` tidak bertabrakan dengan ABI GKI yang dipakai.
2. Tambah/ubah node GPU di **device tree (dtbo)**. Panfrost butuh deskripsi yang tidak dipakai kbase:
   - `compatible` Mali-G57 yang dikenal Panfrost (acuan terdekat: MT8192, `mediatek,mt8192-mali`, G57 MC5)
   - clock GPU (`mfg`), power domain (MFG0..MFG*), dan regulator (`mali-supply`, `sram-supply`)
   - interrupt `job`, `mmu`, `gpu`
   MT6789 belum punya node ini di mainline, jadi nilai clock/power domain/regulator harus diambil dari dtbo vendor HP-mu.
3. Build kernel (kamu sudah punya workflow `build-kernel.yml` di repo kernel), flash `boot`/`vendor_boot`/`dtbo` **ke slot B** dulu (HP-mu A/B). Slot A tetap utuh sebagai cadangan.
4. Setelah boot, periksa: `ls /dev/dri` harus menampilkan `renderD128`, dan `dmesg | grep -i panfrost` tidak menampilkan error.

## Langkah di userspace

1. Build Mesa upstream dengan `-Dgallium-drivers=panfrost -Dvulkan-drivers=panfrost` (tanpa patch kbase). Workflow repo ini memakai sumber fork kbase; ganti input `mesa_repo` ke `mesa/mesa` (atau mirror-nya) dan hapus opsi kbase.
2. Pasang `libEGL_mesa`/`libGLES_mesa` dan Vulkan ICD ke `/vendor/lib64/egl` dan `/vendor/lib64/hw`, atur `ro.hardware.egl=mesa`.
3. Ganti gralloc/hwcomposer ke versi berbasis DRM (mis. minigbm + drm_hwcomposer) yang paham buffer Panfrost.

## Kenapa sulit

- **Gralloc dan HWC.** ROM-mu memakai gralloc dan composer vendor yang berbicara dengan kbase. Tanpa penggantinya layar bisa hitam atau SurfaceFlinger crash.
- **Power dan clock MediaTek.** Driver GPU MTK vendor mengurus MFG power, DVFS, dan thermal sendiri. Panfrost tidak tahu semua itu di MT6789.
- **Dukungan Mesa.** Dukungan Valhall v9 (Job Manager) di Panfrost/PanVK upstream terbatas dan berubah antar versi. Cek notes rilis Mesa sebelum berharap Vulkan jalan.
- **Tanpa PC.** Kalau slot B gagal boot dan HP tidak bisa masuk fastboot/recovery, pemulihan sulit dari HP saja.

## Rencana aman kalau tetap mau coba

1. Cadangkan `boot`, `vendor_boot`, `dtbo`, `vendor` ke penyimpanan eksternal.
2. Pastikan bisa pindah slot (A/B) dari recovery tanpa PC.
3. Uji di slot B, jangan sentuh slot A.
4. Mulai dari tujuan kecil: `/dev/dri/renderD128` muncul dan tidak ada panic. Lanjut ke Mesa hanya kalau tahap ini lolos.

## Alternatif yang lebih realistis

Tetap di kbase, pakai PanVK untuk Vulkan, dan jalankan OpenGL lewat Zink atau ANGLE per aplikasi.
