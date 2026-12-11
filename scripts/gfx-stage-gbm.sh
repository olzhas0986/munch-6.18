#!/bin/bash
# Stage minigbm (gfx/build/gbm, see gfx/gbm/meson.build) into out/gfx/vendor:
#   lib64/hw/mapper.minigbm.so (stable-c mapper and gralloc0 module in one library) and
#   lib64/hw/gralloc.minigbm_msm.so -> mapper.minigbm.so (out/gfx/links, made on the phone),
#     merged into /vendor/lib64/hw by munchgfx (out/gfx/overlays)
#   bin/hw/vendor.qti.hardware.display.allocator-service  the AIDL allocator, over the QTI one
# minigbm itself: AOSP external/minigbm with gfx/patches/minigbm applied. The 32-bit build
# (gfx/build/gbm32, cross/android35-armv7a.ini) needs libdrm built into gfx/sysroot32 with the
# same cross file, the link stubs of gfx/devlibs built for ARM into gfx/devlibs32/stub and
# /system/lib/libcutils.so of the phone in gfx/devlibs32.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
B=$ACK/gfx/build/gbm
G=$ACK/out/gfx
NDK=$ACK/ndk/android-ndk-r27c
[ -d $NDK ] || NDK=/opt/android-ndk
T=$NDK/toolchains/llvm/prebuilt/linux-x86_64
strip=$T/bin/llvm-strip
ninja -C $B >/dev/null
mkdir -p $G/vendor/lib64/hw $G/vendor/bin/hw
rm -f $G/vendor/lib64/hw/{libminigbm_gralloc,gralloc.minigbm_msm,libc++_shared}.so
$strip -o $G/vendor/lib64/hw/mapper.minigbm.so $B/mapper.minigbm.so
echo 'lib64/hw/gralloc.minigbm_msm.so mapper.minigbm.so' > $G/links
$strip -o $G/vendor/bin/hw/vendor.qti.hardware.display.allocator-service \
	$B/android.hardware.graphics.allocator-service.minigbm
# mediaserver is 32-bit (screen recording from the status bar): the mapper for it too
B32=$ACK/gfx/build/gbm32
ninja -C $B32 mapper.minigbm.so >/dev/null
mkdir -p $G/vendor/lib/hw
$strip -o $G/vendor/lib/hw/mapper.minigbm.so $B32/mapper.minigbm.so
echo 'lib/hw/gralloc.minigbm_msm.so mapper.minigbm.so' >> $G/links
touch $G/overlays
grep -q '^lib/hw ' $G/overlays || echo 'lib/hw u:object_r:same_process_hal_file:s0' >> $G/overlays
grep -q '^lib64/hw ' $G/overlays || echo 'lib64/hw u:object_r:same_process_hal_file:s0' >> $G/overlays
ls -la $G/vendor/lib64/hw $G/vendor/bin/hw
