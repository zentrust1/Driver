#!/usr/bin/env bash
# Build Mesa PanVK (Vulkan, Mali via kbase) untuk Android arm64 + opsional Zink (OpenGL di atas Vulkan).
# Dipakai oleh .github/workflows/build-driver.yml, tapi bisa juga dijalankan manual di Linux x86_64.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/work"
DIST="$ROOT/dist"

: "${MESA_REPO:=FristOneRR-Admin/FristOneRR-Panvk-Source}"
: "${MESA_REF:=master}"
: "${MERGE_UPSTREAM:=false}"
: "${NDK_VERSION:=r27c}"
: "${API_LEVEL:=34}"
: "${WITH_ZINK:=true}"
: "${EXTRA_MESON_ARGS:=}"
: "${LLVM_CONFIG:=llvm-config-18}"

say() { echo "==> $*"; }
warn() { echo "::warning::$*"; }

rm -rf "$WORK" "$DIST"
mkdir -p "$WORK" "$DIST"
cd "$WORK"

# ---------------------------------------------------------------- NDK
say "Unduh Android NDK $NDK_VERSION"
curl -fsSL -o ndk.zip "https://dl.google.com/android/repository/android-ndk-${NDK_VERSION}-linux.zip"
unzip -q ndk.zip
rm ndk.zip
NDK="$(echo "$WORK"/android-ndk-*)"
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64"

# ---------------------------------------------------------------- Mesa source
say "Ambil sumber Mesa: $MESA_REPO @ $MESA_REF"
git init -q mesa
git -C mesa remote add origin "https://github.com/${MESA_REPO}.git"
git -C mesa fetch -q --depth=1 origin "$MESA_REF" || git -C mesa fetch -q origin
git -C mesa checkout -q FETCH_HEAD 2>/dev/null || git -C mesa checkout -q "$MESA_REF"
SRC_SHA="$(git -C mesa rev-parse HEAD)"

UPSTREAM_NOTE="tidak"
if [ "$MERGE_UPSTREAM" = "true" ]; then
  say "Coba merge Mesa upstream (main)"
  git -C mesa config user.email ci@example.invalid
  git -C mesa config user.name ci
  git -C mesa fetch -q --unshallow origin 2>/dev/null || true
  git -C mesa fetch -q https://gitlab.freedesktop.org/mesa/mesa.git main
  if git -C mesa merge --no-edit FETCH_HEAD >/dev/null 2>&1; then
    UPSTREAM_NOTE="ya, merge berhasil"
  else
    git -C mesa merge --abort 2>/dev/null || true
    git -C mesa reset -q --hard "$SRC_SHA"
    UPSTREAM_NOTE="ya, tapi konflik -> dibatalkan, build pakai sumber asli"
    warn "Merge upstream konflik, dibatalkan. Build memakai sumber tanpa merge."
  fi
fi
# Patch: sebagian fork menambahkan -llog (library Android) tanpa syarat, sehingga alat host
# (mesa_clc dll) gagal di-link di Linux. Jadikan bersyarat hanya untuk target Android.
python3 - "$WORK/mesa/meson.build" <<'PYEOF'
import re, sys
p = sys.argv[1]
s = open(p).read()
pat = re.compile(r"^([ \t]*)add_project_link_arguments\(\s*'-llog'.*?\)\s*$", re.S | re.M)
m = pat.search(s)
if m and "host_machine.system() == 'android'" not in s[max(0, m.start() - 120):m.start()]:
    blk = m.group(0)
    s = s[:m.start()] + "if host_machine.system() == 'android'\n" + blk + "\nendif" + s[m.end():]
    open(p, 'w').write(s)
    print("patch -llog diterapkan")
PYEOF

MESA_VERSION="$(cat mesa/VERSION 2>/dev/null || echo unknown)"

# ---------------------------------------------------------------- Python tools
say "Pasang meson dan dependensi Python"
python3 -m venv venv
# shellcheck disable=SC1091
source venv/bin/activate
pip install -q --upgrade pip
pip install -q "meson>=1.4" mako pyyaml ply packaging setuptools

# ---------------------------------------------------------------- SPIRV-Tools terbaru
# Mesa terbaru butuh SPIRV-Tools yang lebih baru dari paket Ubuntu 24.04.
say "Build SPIRV-Tools dari sumber"
SPV_PREFIX="$WORK/spirv-prefix"
git clone -q --depth=1 https://github.com/KhronosGroup/SPIRV-Headers.git spirv-headers
git clone -q --depth=1 https://github.com/KhronosGroup/SPIRV-Tools.git spirv-tools
cmake -S spirv-tools -B spirv-tools/build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$SPV_PREFIX" \
  -DSPIRV-Headers_SOURCE_DIR="$WORK/spirv-headers" \
  -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON -DCMAKE_POSITION_INDEPENDENT_CODE=ON >/dev/null
ninja -C spirv-tools/build install >/dev/null
cmake -S spirv-headers -B spirv-headers/build -G Ninja -DCMAKE_INSTALL_PREFIX="$SPV_PREFIX" >/dev/null
ninja -C spirv-headers/build install >/dev/null
export PKG_CONFIG_PATH="$SPV_PREFIX/lib/pkgconfig:$SPV_PREFIX/lib64/pkgconfig:${PKG_CONFIG_PATH:-}"
export CMAKE_PREFIX_PATH="$SPV_PREFIX:${CMAKE_PREFIX_PATH:-}"

# ---------------------------------------------------------------- Host tools (mesa_clc dll)
say "Build alat host (mesa_clc, precomp-compiler) dengan clang"
# Pengecekan SPIRV-Tools di Mesa memakai flag khusus clang; GCC membuatnya gagal.
export CC=clang-18 CXX=clang++-18
HOST_PREFIX="$WORK/host-prefix"
meson setup build-host mesa \
  --prefix="$HOST_PREFIX" \
  -Dbuildtype=release \
  -Dmesa-clc=enabled -Dinstall-mesa-clc=true \
  -Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true \
  -Dllvm=enabled \
  -Dgallium-drivers= -Dvulkan-drivers= -Dplatforms= \
  -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dgles1=disabled -Dgles2=disabled \
  -Dopengl=false -Dvalgrind=disabled -Dlibunwind=disabled
ninja -C build-host install
export PATH="$HOST_PREFIX/bin:$PATH"

# ---------------------------------------------------------------- Cross file
say "Tulis cross file Android arm64 (API $API_LEVEL)"
cat > android-cross.txt <<EOF
[binaries]
c = ['$TC/bin/aarch64-linux-android${API_LEVEL}-clang']
cpp = ['$TC/bin/aarch64-linux-android${API_LEVEL}-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '-static-libstdc++']
ar = '$TC/bin/llvm-ar'
strip = '$TC/bin/llvm-strip'
ld = '$TC/bin/ld.lld'
pkg-config = 'pkg-config'

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'

[built-in options]
c_args = ['-O2', '-fPIC']
cpp_args = ['-O2', '-fPIC']
c_link_args = ['-Wl,-z,max-page-size=16384']
cpp_link_args = ['-Wl,-z,max-page-size=16384']
EOF

# libdrm untuk Android dibangun dari subproject Mesa (hanya library inti, tanpa driver GPU lain)
LIBDRM_OPTS="-Dlibdrm:intel=disabled -Dlibdrm:radeon=disabled -Dlibdrm:amdgpu=disabled \
  -Dlibdrm:nouveau=disabled -Dlibdrm:vmwgfx=disabled -Dlibdrm:freedreno=disabled \
  -Dlibdrm:etnaviv=disabled -Dlibdrm:exynos=disabled -Dlibdrm:omap=disabled \
  -Dlibdrm:tegra=disabled -Dlibdrm:vc4=disabled -Dlibdrm:valgrind=disabled \
  -Dlibdrm:cairo-tests=disabled -Dlibdrm:man-pages=disabled -Dlibdrm:udev=false"

# ---------------------------------------------------------------- Vulkan (PanVK)
# Kalau sumber Mesa membawa daftar opsi sendiri (seperti repo FristOneRR), pakai itu.
VK_OPTS=""
for f in mesa/tools/fristonerr/build-options.txt mesa/.github/tools/fristonerr/build-options.txt; do
  if [ -f "$f" ]; then
    say "Pakai opsi build dari sumber: $f"
    VK_OPTS="$(grep -v '^[[:space:]]*#' "$f" | tr '\n' ' ')"
    break
  fi
done
if [ -z "$VK_OPTS" ]; then
  VK_OPTS="-Dvulkan-drivers=panfrost -Dgallium-drivers= -Dplatforms=android \
    -Dplatform-sdk-version=$API_LEVEL -Dandroid-stub=true -Dandroid-libbacktrace=disabled \
    -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dgles1=disabled -Dgles2=disabled -Dopengl=false \
    -Dllvm=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled \
    -Dbuild-tests=false -Dmesa-clc=system -Dprecomp-compiler=system"
fi

say "Build Vulkan (PanVK)"
# shellcheck disable=SC2086
meson setup build-vulkan mesa \
  --cross-file android-cross.txt \
  --prefix=/usr -Dbuildtype=release -Db_lto=false -Dstrip=true \
  --force-fallback-for=expat,zlib,libdrm $LIBDRM_OPTS \
  $VK_OPTS -Dallow-fallback-for=perfetto,expat,zlib,libdrm \
  -Dplatform-sdk-version="$API_LEVEL" $EXTRA_MESON_ARGS
ninja -C build-vulkan
DESTDIR="$WORK/install-vulkan" ninja -C build-vulkan install

mkdir -p "$DIST/vulkan"
VK_SO="$(find "$WORK/install-vulkan" "$WORK/build-vulkan/src" -name 'libvulkan_panfrost.so' -o -name 'vulkan.panfrost.so' -o -name 'vulkan.mali.so' 2>/dev/null | head -n1)"
if [ -z "$VK_SO" ]; then
  echo "::error::Tidak menemukan libvulkan_panfrost.so setelah build"
  exit 1
fi
cp "$VK_SO" "$DIST/vulkan/libvulkan_panfrost.so"
# ICD json kalau ada
find "$WORK/install-vulkan" -name '*panfrost*icd*.json' -exec cp {} "$DIST/vulkan/" \; 2>/dev/null || true

# ---------------------------------------------------------------- OpenGL via Zink (best effort)
ZINK_STATUS="dilewati"
if [ "$WITH_ZINK" = "true" ]; then
  say "Build OpenGL (Zink) - best effort"
  if (
    # shellcheck disable=SC2086
    meson setup build-zink mesa \
      --cross-file android-cross.txt \
      --prefix=/usr -Dbuildtype=release -Db_lto=false -Dstrip=true \
      --force-fallback-for=expat,zlib,libdrm $LIBDRM_OPTS \
      -Dvulkan-drivers= -Dgallium-drivers=zink -Dplatforms=android \
      -Dplatform-sdk-version="$API_LEVEL" -Dandroid-stub=true -Dandroid-libbacktrace=disabled \
      -Dglx=disabled -Degl=enabled -Dgbm=disabled -Dgles1=disabled -Dgles2=enabled -Dopengl=true \
      -Dllvm=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled \
      -Dbuild-tests=false -Dmesa-clc=system -Dprecomp-compiler=system \
      -Dallow-fallback-for=perfetto,expat,zlib,libdrm \
      $EXTRA_MESON_ARGS &&
    ninja -C build-zink &&
    DESTDIR="$WORK/install-zink" ninja -C build-zink install
  ); then
    mkdir -p "$DIST/opengl-zink"
    find "$WORK/install-zink" \( -name 'libEGL*.so*' -o -name 'libGLES*.so*' -o -name 'libGL.so*' -o -name 'libglapi.so*' \) \
      -exec cp -a {} "$DIST/opengl-zink/" \;
    ZINK_STATUS="berhasil"
  else
    ZINK_STATUS="GAGAL (Vulkan tetap jadi)"
    warn "Build Zink gagal. Hasil Vulkan tidak terpengaruh."
  fi
fi

# ---------------------------------------------------------------- Info build
cat > "$DIST/BUILD_INFO.txt" <<EOF
Mali driver build
Sumber Mesa   : $MESA_REPO @ $SRC_SHA ($MESA_REF)
Versi Mesa    : $MESA_VERSION
Merge upstream: $UPSTREAM_NOTE
NDK           : $NDK_VERSION, API $API_LEVEL
Vulkan        : libvulkan_panfrost.so
OpenGL (Zink) : $ZINK_STATUS
Waktu build   : $(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF
printf 'MESA_VERSION=%s\nSRC_SHA=%s\n' "$MESA_VERSION" "${SRC_SHA:0:10}" > "$WORK/build.env"

say "Selesai"
cat "$DIST/BUILD_INFO.txt"
