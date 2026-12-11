#!/bin/bash
# Stage minigbm (gfx/build/gbm, see gfx/gbm/meson.build) into out/gfx/vendor:
#   lib64/hw/mapper.minigbm.so (stable-c mapper and gralloc0 module in one library) and
#   lib64/hw/gralloc.minigbm_msm.so -> mapper.minigbm.so (out/gfx/links, made on the phone),
#     merged into /vendor/lib64/hw by munchgfx (out/gfx/overlays)
#   bin/hw/vendor.qti.hardware.display.allocator-service  the AIDL allocator, over the QTI one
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
touch $G/overlays
grep -q '^lib64/hw ' $G/overlays || echo 'lib64/hw u:object_r:same_process_hal_file:s0' >> $G/overlays
ls -la $G/vendor/lib64/hw $G/vendor/bin/hw
