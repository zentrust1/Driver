#!/usr/bin/env python3
"""Sesuaikan PanVK fork mesa-mobile agar jalan di driver kernel panfrost.
Pemakaian: patch.py <folder mesa>. Gagal keras kalau kode tidak cocok."""
import pathlib, shutil, sys

mesa = pathlib.Path(sys.argv[1])
vk = mesa / "src/panfrost/vulkan"
here = pathlib.Path(__file__).resolve().parent

def ganti(path, lama, baru):
    s = path.read_text()
    n = s.count(lama)
    if n != 1:
        sys.exit(f"{path}: cocok {n} kali, harus 1: {lama!r}")
    path.write_text(s.replace(lama, baru))

# 1. antrean GPU lewat PANFROST_SUBMIT
shutil.copy(here / "panvk_vX_gpu_queue.c", vk / "jm/panvk_vX_gpu_queue.c")

# 2. izinkan v9 pada jalur DRM
ganti(vk / "panvk_physical_device.c",
      "   case 6:\n   case 7:\n   case 11:\n   case 14:\n",
      "   case 9:\n      break;\n\n   case 6:\n   case 7:\n   case 11:\n   case 14:\n")

# 3. BO heap panfrost tidak bisa di-mmap
ganti(vk / "panvk_vX_device.c",
      "   uint32_t tiler_heap_flags = PAN_KMOD_BO_FLAG_ALLOC_ON_FAULT;\n",
      "   uint32_t tiler_heap_flags = PAN_KMOD_BO_FLAG_ALLOC_ON_FAULT;\n"
      "   if (!physical_device->kbase_node_path[0])\n"
      "      tiler_heap_flags |= PAN_KMOD_BO_FLAG_NO_MMAP;\n")
print("patch PanVK terpasang")
