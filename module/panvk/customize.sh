#!/system/bin/sh
# KernelSU/Magisk installer for the PanVK Vulkan HAL overlay.
#
# Scope: one file, /vendor/lib64/hw/mt6789/vulkan.mali.so. Nothing in the kernel,
# no GLES library and no module list is touched. The HAL is opened lazily by the
# first process that calls vkCreateInstance, so a bad driver breaks Vulkan apps,
# not boot. Revert: disable or remove the module in the manager (or
# `touch /data/adb/modules/advan_panvk/disable` from a root shell) and reboot.
#
# This script refuses to install on anything it was not written for.

TARGET=/vendor/lib64/hw/mt6789/vulkan.mali.so
NEW="$MODPATH/system/vendor/lib64/hw/mt6789/vulkan.mali.so"

ui_print "- PanVK Vulkan HAL overlay"

# 1. Device and ABI
[ "$(getprop ro.board.platform)" = "mt6789" ] || abort "! ro.board.platform is not mt6789; refusing to install"
case "$(getprop ro.product.cpu.abi)" in arm64*) ;; *) abort "! not an arm64 device" ;; esac
[ "$(getprop ro.hardware.vulkan)" = "mali" ] || abort "! ro.hardware.vulkan is not 'mali'; this overlay targets vulkan.mali.so"
[ -e /dev/mali0 ] || abort "! /dev/mali0 not found; Mali kbase is not bound"

# 2. The file being replaced must exist as a regular file, and must be the shim
#    this module was designed around (small, not a full driver already).
[ -f "$TARGET" ] || abort "! $TARGET is not a regular file on this ROM; layout differs"
SZ=$(wc -c < "$TARGET")
ui_print "- stock vulkan.mali.so: $SZ bytes"
[ "$SZ" -lt 1000000 ] || ui_print "! stock HAL is large ($SZ bytes); another Vulkan driver may already be installed"

# 3. Integrity of the payload that is about to be mounted
[ -f "$NEW" ] || abort "! payload missing in module zip"
WANT=$(cut -d' ' -f1 "$MODPATH/panvk.sha256")
GOT=$(sha256sum "$NEW" | cut -d' ' -f1)
[ "$WANT" = "$GOT" ] || abort "! payload checksum mismatch ($GOT)"
ui_print "- payload sha256 ok: $GOT"

# 4. The loader needs HMI (HAL entry) in the payload.
if command -v readelf >/dev/null 2>&1; then
  readelf --dyn-syms "$NEW" 2>/dev/null | grep -qw HMI || abort "! payload does not export HMI"
fi

# 5. Same SELinux label the stock HAL carries, so the loader can map it.
set_perm "$NEW" 0 0 0644 u:object_r:same_process_hal_file:s0

ui_print "- installed (takes effect after reboot)"
ui_print "- check: dumpsys SurfaceFlinger or a Vulkan app should report 'panvk'"
ui_print "- revert: disable this module and reboot"
