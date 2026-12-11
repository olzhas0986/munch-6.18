#!/bin/bash
# Put the Mesa build (gfx/build/mesa) into out/gfx/vendor for scripts/gfx-push.sh.
#   /vendor/lib64/egl          whole directory replaced (listed in out/gfx/dirs): the Adreno
#                              EGL/GLES libraries become Mesa freedreno under the same names
#                              (ro.hardware.egl=adreno), plus libgallium_dri.so they need
#   /vendor/lib64/hw/vulkan.adreno.so   Turnip
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
STRIP=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
M=$ACK/gfx/root/mesa
G=$ACK/out/gfx
rm -rf "$M"
meson install -C "$ACK/gfx/build/mesa" --destdir "$M" >/dev/null
rm -rf "$G/vendor/lib64/egl"; mkdir -p "$G/vendor/lib64/egl" "$G/vendor/lib64/hw"
for f in libEGL_adreno.so libGLESv1_CM_adreno.so libGLESv2_adreno.so libgallium_dri.so; do
	"$STRIP" -o "$G/vendor/lib64/egl/$f" "$M/vendor/lib64/$f"
done
"$STRIP" -o "$G/vendor/lib64/hw/vulkan.adreno.so" "$M/vendor/lib64/libvulkan_freedreno.so"
grep -qx lib64/egl "$G/dirs" 2>/dev/null || echo lib64/egl >> "$G/dirs"
(cd "$G" && find vendor/lib64 -type f -printf '%p %s\n')
