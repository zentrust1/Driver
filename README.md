# Panfrost + PanVK untuk Advan X1 (MT6789, Mali-G57 MC2)

Eksperimen mengganti kbase dengan driver kernel Panfrost. **Belum bisa dipasang ke HP.**

Isi lama repo ada di branch `backup/sebelum-reset-2026-12-17`.

## Tahapan
1. [x] Backport Valhall G57 ke panfrost kernel 5.10 (cek compile): lolos compile
2. [x] Glue MediaTek (listrik GPU lewat gpufreq, device tree tidak diubah): lolos build, belum diuji
3. [ ] Build Mesa Panfrost + PanVK
4. [ ] Tes boot (slot cadangan sudah terbukti bisa boot, data sudah dibackup)

## Catatan
- Patch diambil dari driver panfrost Linux 6.1, disederhanakan (workaround GPU r0p0 belum ikut).
- Kernel: `zentrust1/Gki-yozora`, branch `sublevel-276`.
- Jangan unggah library dari ROM ke repo publik ini.

**Jangan `insmod` dulu:** kbase masih memegang GPU dan belum ada driver userspace untuk panfrost.
