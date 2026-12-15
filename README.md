# Mali Driver CI

Build driver **Vulkan (PanVK)** dan **OpenGL (Zink)** terbaru untuk GPU Mali di Android lewat GitHub Actions. Semua dikerjakan dari HP: tidak perlu PC.

Dibuat dengan Advan X1 (Mali-G57 MC2, kernel driver `mali_kbase`) sebagai target, tapi bisa dipakai untuk HP Mali lain yang didukung sumber Mesa-nya.

## Cara pakai (dari HP)

1. Buat repo GitHub baru, lalu upload seluruh isi folder ini (bisa lewat web GitHub atau Termux + git).
2. Buka tab **Actions** → **Build Mali driver** → **Run workflow**.
3. Isi opsi bila perlu (default sudah terisi), lalu jalankan. Build memakan waktu sekitar 30–90 menit.
4. Selesai → buka **Releases** dan unduh `MaliDriver_Vulkan_*.zip`.
5. Flash zip itu lewat Magisk / KernelSU / APatch, lalu reboot.

## Opsi workflow

| Opsi | Fungsi |
| --- | --- |
| `mesa_repo` | Sumber Mesa (`owner/repo`). Harus punya backend kbase, karena PanVK upstream hanya mendukung kernel driver `panfrost`/`panthor`, bukan `mali_kbase`. Default: `FristOneRR-Admin/FristOneRR-Panvk-Source`. |
| `mesa_ref` | Branch, tag, atau SHA commit. |
| `merge_upstream` | Mencoba merge Mesa upstream `main` dulu. Kalau konflik, dibatalkan otomatis dan build memakai sumber asli. |
| `ndk_version`, `api_level` | Versi NDK dan API level kompilasi. |
| `with_zink` | Build OpenGL lewat Zink. Tahap terpisah: kalau gagal, Vulkan tetap jadi. |
| `publish_release` | Upload hasil ke GitHub Release. |
| `extra_meson_args` | Opsi meson tambahan. |

Kalau sumber Mesa punya file `tools/fristonerr/build-options.txt`, opsi build Vulkan dibaca dari situ. Kalau tidak, dipakai opsi bawaan di `scripts/build.sh`.

## Hasil build

- `MaliDriver_Vulkan_<versi>.zip`: modul Magisk/KernelSU. Menimpa `vulkan.mali.so` bawaan lewat overlay (file asli di `/vendor` tidak diubah). Nonaktifkan modul untuk kembali ke driver asli.
- `vulkan/libvulkan_panfrost.so`: file mentah.
- `opengl-zink/`: library EGL/GLES hasil Zink (kalau berhasil).
- `BUILD_INFO.txt`: commit sumber, versi Mesa, dan status tiap tahap.

## Soal OpenGL

GPU Mali di HP ini memakai driver kernel `kbase`, sedangkan driver OpenGL Panfrost asli di Mesa butuh kernel driver `panfrost` (DRM). Jadi jalur OpenGL yang realistis adalah **Zink**: OpenGL/GLES diterjemahkan ke Vulkan PanVK. Library Zink **bukan** pengganti langsung `libGLES_mali.so` di sistem. Biasanya dipakai lewat aplikasi/launcher yang memuat renderer Mesa sendiri (contoh: Zalith Launcher dengan renderer Zink untuk Minecraft Java). Karena itu tahap Zink hanya menghasilkan file, tidak dipasang otomatis ke sistem.

## Batasan yang perlu diketahui

- Workflow ini **belum pernah dijalankan** saat ditulis. Opsi meson antar versi Mesa sering berubah, jadi run pertama mungkin gagal. Kalau gagal, unduh artifact `build-logs`, lihat pesan error meson/ninja, lalu sesuaikan `scripts/build.sh` atau isi `extra_meson_args`.
- Modul menyalin satu file `.so` sebagai `vulkan.<ro.hardware.vulkan>.so`. Kalau modul PanVK yang sekarang kamu pakai memakai struktur lain (misalnya wrapper atau file ICD tambahan), bandingkan isinya dulu dengan `module/customize.sh`.
- Driver buatan sendiri bisa bikin bootloop atau game crash. Siapkan cara menonaktifkan modul (recovery atau mode aman) sebelum flash.
- Hormati lisensi dan kredit proyek sumber (Mesa, fork kbase, dan lainnya).

## Dokumen lain

- [`docs/KBASE-KE-PANFROST.md`](docs/KBASE-KE-PANFROST.md): panduan (dan risikonya) mengganti kbase ke driver DRM Panfrost.

## Struktur

```
.github/workflows/build-driver.yml   workflow utama (jalan manual)
scripts/build.sh                     NDK + host tools + build Vulkan + Zink
scripts/package-module.sh            bungkus jadi modul Magisk/KernelSU
module/                              template modul (module.prop, customize.sh)
```
